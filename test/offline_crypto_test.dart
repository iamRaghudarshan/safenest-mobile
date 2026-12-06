// The offline envelope: AES-256-GCM (v2) written, the old SHA-256-CTR + HMAC
// format (v1) still read — because a phone updating with work queued must not
// lose it — and v1 queue rows re-sealed as v2 the first time they are read.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:safenest/offline/payload_crypto.dart';
import 'package:safenest/offline/store.dart';

class _Mem extends FlutterSecureStorage {
  final data = <String, String>{};

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      data[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value != null) data[key] = value;
  }
}

final _key = List<int>.generate(32, (i) => i * 7 % 256);

void main() {
  group('PayloadCipher', () {
    test('round trip, and what is written is v2', () async {
      final c = PayloadCipher(_key);
      final blob = await c.seal({'note': 'chai', 'amount': 40, 'tags': ['a']});
      expect(blob, startsWith('v2:'));
      expect(PayloadCipher.isLegacy(blob), isFalse);
      expect(blob, isNot(contains('chai')));
      expect(await c.unseal(blob), {
        'note': 'chai',
        'amount': 40,
        'tags': ['a'],
      });
    });

    test('a fresh nonce every time: the same record never seals the same',
        () async {
      final c = PayloadCipher(_key);
      final a = await c.seal({'x': 1});
      final b = await c.seal({'x': 1});
      expect(a, isNot(b));
    });

    test('a tampered blob is refused, not decrypted into nonsense', () async {
      final c = PayloadCipher(_key);
      final blob = await c.seal({'note': 'rent'});
      final raw = base64Decode(blob.substring(3));
      raw[raw.length ~/ 2] ^= 0x01;
      expect(await c.unseal('v2:${base64Encode(raw)}'), isNull);
      expect(await c.unseal('v2:${base64Encode(raw.sublist(0, 10))}'), isNull);
      expect(await c.unseal('v2:not base64!'), isNull);
    });

    test('the wrong key opens nothing', () async {
      final blob = await PayloadCipher(_key).seal({'note': 'x'});
      final other = PayloadCipher(List<int>.filled(32, 9));
      expect(await other.unseal(blob), isNull);
    });

    test('the AES key is derived, not the master key itself', () async {
      // Sealed under HKDF(master); decrypting with the raw master as the AES
      // key must fail, or the subkey derivation is not actually happening.
      final blob = await PayloadCipher(_key).seal({'n': 1});
      final raw = base64Decode(blob.substring(3));
      final box = SecretBoxShim.split(raw);
      expect(await SecretBoxShim.tryOpenWith(_key, box), isFalse);
    });

    test('a v1 blob written by the old code still opens', () async {
      final legacy = PayloadCipher.legacySeal({'note': 'old', 'n': 3}, _key);
      expect(PayloadCipher.isLegacy(legacy), isTrue);
      expect(legacy.split('.'), hasLength(3));
      expect(await PayloadCipher(_key).unseal(legacy), {'note': 'old', 'n': 3});
    });

    test('a tampered v1 blob is refused', () async {
      final legacy = PayloadCipher.legacySeal({'note': 'old'}, _key);
      final parts = legacy.split('.');
      final ct = base64Decode(parts[1]);
      ct[0] ^= 1;
      expect(
          await PayloadCipher(_key)
              .unseal('${parts[0]}.${base64Encode(ct)}.${parts[2]}'),
          isNull);
    });

    test('a key that is not 32 bytes is refused outright', () {
      expect(() => PayloadCipher([1, 2, 3]), throwsArgumentError);
    });
  });

  group('OfflineStore across the format change', () {
    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    test('a queued operation in the OLD format survives, and is re-sealed',
        () async {
      final dir = await Directory.systemTemp.createTemp('sn_crypto');
      final file = p.join(dir.path, 'offline.db');
      final secure = _Mem();

      final s = OfflineStore(secure: secure, path: file);
      await s.enqueue(
          module: 'expenses', op: Op.create, payload: {'note': 'placeholder'});
      await s.close();

      // Rewrite the row as the previous release would have left it.
      final key = base64Decode(secure.data['offline.payload.key']!);
      final legacy = PayloadCipher.legacySeal({'note': 'queued before'}, key);
      final db = await databaseFactoryFfi.openDatabase(file);
      await db.update('pending', {'body': legacy});
      await db.close();

      final reopened = OfflineStore(secure: secure, path: file);
      final ops = await reopened.allPending();
      expect(ops.single.payload, {'note': 'queued before'});
      await reopened.close();

      final check = await databaseFactoryFfi.openDatabase(file);
      final body = (await check.query('pending')).single['body'] as String;
      await check.close();
      expect(body, startsWith('v2:'));
      expect(await PayloadCipher(key).unseal(body), {'note': 'queued before'});

      await dir.delete(recursive: true);
    });

    test('the key is kept and marked as written under the unified options',
        () async {
      final secure = _Mem();
      final s = OfflineStore(secure: secure, path: inMemoryDatabasePath);
      await s.clearEverything();
      await s.putList('expenses', [
        {'id': 1, 'note': 'x'}
      ]);
      expect(secure.data['offline.payload.key'], isNotNull);
      expect(secure.data['offline.payload.key.opts'], '2');
      final before = secure.data['offline.payload.key'];
      // A second store over the same secure storage uses the SAME key — the
      // property the old option mismatch broke on Android.
      final again = OfflineStore(secure: secure, path: inMemoryDatabasePath);
      await again.putList('notes', [
        {'id': 2, 'note': 'y'}
      ]);
      expect(secure.data['offline.payload.key'], before);
      await s.close();
      await again.close();
    });
  });
}

/// Just enough AES-GCM to prove the raw master key is NOT the working key.
class SecretBoxShim {
  static List<List<int>> split(List<int> raw) =>
      [raw.sublist(0, 12), raw.sublist(12, raw.length - 16), raw.sublist(raw.length - 16)];

  static Future<bool> tryOpenWith(List<int> key, List<List<int>> parts) async {
    try {
      await AesGcm.with256bits().decrypt(
        SecretBox(parts[1], nonce: parts[0], mac: Mac(parts[2])),
        secretKey: SecretKey(key),
        aad: utf8.encode('safenest.offline.record.v2'),
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}
