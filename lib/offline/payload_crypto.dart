/// The envelope every offline record body is sealed in.
///
/// TWO FORMATS, and both are read:
///
///   * **v2** (written from 1.94): `v2:` + base64(nonce[12] | ciphertext | tag[16])
///     — AES-256-GCM from the `cryptography` package, under a subkey derived from
///     the installation's master key with HKDF-SHA256. Authenticated, so a
///     tampered or truncated row is refused rather than decrypted into nonsense.
///   * **v1** (everything written before): `nonce.ciphertext.mac`, three base64
///     parts — a SHA-256 counter-mode keystream with an HMAC-SHA256 tag, both
///     keyed with the master key itself. Homemade, which is why it was replaced;
///     it is kept READ-ONLY so that a phone updating with work still queued does
///     not lose it. Every write is v2, so v1 rows disappear as they are rewritten
///     (`OfflineStore` also re-seals queued operations the first time it reads
///     them, since those are never otherwise rewritten).
///
/// ONE MASTER KEY, SEPARATE WORKING KEYS. The 32 random bytes in secure storage
/// are never used directly as an AES key: HKDF derives one per purpose (the
/// `info` string), so adding a second use later — a MAC over the database file,
/// say — cannot end up sharing a key with this one. v1 used the master key for
/// both its MAC and its keystream, which is precisely what that rules out.
///
/// Pure: no storage, no platform channel. The key is handed in, so a test can
/// run every path, including reading a v1 blob produced by the old code.
library;

import 'dart:convert';
import 'dart:math' show Random, min;

import 'package:crypto/crypto.dart' as legacy;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

class PayloadCipher {
  PayloadCipher(List<int> masterKey)
      : _master = Uint8List.fromList(masterKey) {
    if (_master.length != 32) {
      throw ArgumentError('the offline master key must be 32 bytes');
    }
  }

  static const _v2 = 'v2:';
  static const _nonceLen = 12;
  static const _macLen = 16;

  /// Binds a ciphertext to this use. Not secret; it only means a blob sealed
  /// for some other purpose under the same subkey would fail to open here.
  static final _aad = utf8.encode('safenest.offline.record.v2');
  static final _info = utf8.encode('safenest/offline/aes-256-gcm/v2');

  final Uint8List _master;
  final _gcm = AesGcm.with256bits();
  SecretKey? _encKey;

  Future<SecretKey> _key() async => _encKey ??= await Hkdf(
        hmac: Hmac.sha256(),
        outputLength: 32,
      ).deriveKey(
        secretKey: SecretKey(_master),
        nonce: const <int>[],
        info: _info,
      );

  /// True for anything written by the old cipher.
  static bool isLegacy(String blob) => !blob.startsWith(_v2);

  /// Seal a record body as v2.
  Future<String> seal(Map<String, dynamic> data) async {
    final box = await _gcm.encrypt(
      utf8.encode(jsonEncode(data)),
      secretKey: await _key(),
      aad: _aad,
    );
    return '$_v2${base64Encode(box.concatenation())}';
  }

  /// Open either format. Null when the blob cannot be read — wrong key,
  /// tampered, truncated, or not JSON — so the caller decides what an
  /// unreadable row means instead of being handed an empty record that looks
  /// like a real one.
  Future<Map<String, dynamic>?> unseal(String blob) async {
    try {
      final List<int> plain;
      if (blob.startsWith(_v2)) {
        final raw = base64Decode(blob.substring(_v2.length));
        if (raw.length < _nonceLen + _macLen) return null;
        final box = SecretBox.fromConcatenation(raw,
            nonceLength: _nonceLen, macLength: _macLen, copy: false);
        plain = await _gcm.decrypt(box, secretKey: await _key(), aad: _aad);
      } else {
        final legacyPlain = _openV1(blob, _master);
        if (legacyPlain == null) return null;
        plain = legacyPlain;
      }
      final decoded = jsonDecode(utf8.decode(plain));
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } on SecretBoxAuthenticationError {
      return null;
    } on FormatException {
      return null;
    } catch (e) {
      debugPrint('[offline] a sealed row could not be opened: $e');
      return null;
    }
  }

  // ------------------------------------------------------------- v1, read-only

  static List<int>? _openV1(String blob, Uint8List key) {
    final parts = blob.split('.');
    if (parts.length != 3) return null;
    final nonce = base64Decode(parts[0]);
    final ct = base64Decode(parts[1]);
    final mac = base64Decode(parts[2]);
    final want = legacy.Hmac(legacy.sha256, key).convert([...nonce, ...ct]).bytes;
    if (!constantTimeEquals(want, mac)) return null;
    return _v1Stream(ct, key, nonce);
  }

  /// SHA-256 in counter mode: keystream block i is H(key || nonce || "i").
  /// Exactly the old construction, byte for byte — it has to be, to read what
  /// it wrote.
  static Uint8List _v1Stream(List<int> input, List<int> key, List<int> nonce) {
    final out = Uint8List(input.length);
    var block = 0;
    for (var off = 0; off < input.length; off += 32, block++) {
      final ks = legacy.sha256
          .convert([...key, ...nonce, ...utf8.encode(block.toString())])
          .bytes;
      final end = min(off + 32, input.length);
      for (var i = off; i < end; i++) {
        out[i] = input[i] ^ ks[i - off];
      }
    }
    return out;
  }

  /// What the OLD code wrote, so a test can prove an upgraded phone still
  /// reads its queue. Nothing in the app calls this.
  @visibleForTesting
  static String legacySeal(Map<String, dynamic> data, List<int> key) {
    final k = Uint8List.fromList(key);
    final plain = utf8.encode(jsonEncode(data));
    final rnd = Random.secure();
    final nonce = List<int>.generate(16, (_) => rnd.nextInt(256));
    final ct = _v1Stream(plain, k, nonce);
    final mac = legacy.Hmac(legacy.sha256, k).convert([...nonce, ...ct]).bytes;
    return '${base64Encode(nonce)}.${base64Encode(ct)}.${base64Encode(mac)}';
  }
}

/// Compare two byte strings without stopping at the first difference.
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}
