/// Thumbnails kept on the phone, the way Google Photos keeps them.
///
/// WHY THIS EXISTS. Measured on 3 December 2026 through the public address:
/// the photo list comes back in 0.5 s and search in 0.4-0.6 s, but every
/// thumbnail costs ~0.45 s, and the phone kept none of them. `Image.network`
/// has no disk cache at all, and its memory cache is keyed by URL — while the
/// server signs every media URL with an expiry stamped at the moment the list
/// is fetched (signing.sign: `exp = now + ttl`). So the URL of the same photo
/// is different on every fetch, and leaving Photos and coming back, pulling to
/// refresh or changing a filter downloaded every visible thumbnail again.
///
/// So a thumbnail is identified by WHAT it is — the stored file's path, plus
/// the edit applied to it — never by the signed URL used to fetch it:
///
///   * the decoded image is shared in Flutter's ImageCache across refetches
///     (ThumbImage's equality is the key, not the URL);
///   * the bytes are written to the cache directory, so the next launch draws
///     the grid from disk with no network at all;
///   * downloads run at most [_maxParallel] at a time, NEWEST REQUEST FIRST.
///     A fast fling asks for hundreds of tiles; the ones on screen now are the
///     ones that matter, and a first-in-first-out queue would make them wait
///     behind every tile the finger has already flown past.
///
/// An edit (crop, rotate, filter) rewrites the thumbnail under the SAME file
/// name on the server, which is why the edit is part of the key — otherwise
/// a rotated photo would show its old orientation for ever.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// The identity of one thumbnail: the media path without its signature, plus
/// the edit applied. Pure, so the property that matters — the same photo maps
/// to the same key however often its URL is re-signed — has a test.
String thumbCacheKey(String thumbUrl, {Map<String, dynamic>? edit}) {
  var path = thumbUrl;
  final q = path.indexOf('?');
  if (q >= 0) path = path.substring(0, q);
  // An absolute URL and the relative one the server mints name the same file.
  final api = path.indexOf('/api/');
  if (api > 0) path = path.substring(api);
  if (edit == null || edit.isEmpty) return path;
  final e = sha1.convert(utf8.encode(_canonical(edit))).toString();
  return '$path#${e.substring(0, 12)}';
}

String _canonical(Object? v) {
  if (v is Map) {
    final keys = v.keys.map((k) => '$k').toList()..sort();
    return '{${keys.map((k) => '"$k":${_canonical(v[k])}').join(',')}}';
  }
  if (v is List) return '[${v.map(_canonical).join(',')}]';
  return jsonEncode(v);
}

/// Bytes on disk, downloads in flight, and the queue between them.
class ThumbStore {
  ThumbStore._();
  static final ThumbStore instance = ThumbStore._();

  /// Six at once: enough to fill a screen of tiles quickly through the tunnel
  /// without starving the request that loads the next page of the list.
  static const _maxParallel = 6;

  /// How much the cache may hold before the oldest files are removed. At
  /// ~36 KB a thumbnail this is roughly eleven thousand photos.
  static const maxBytes = 400 * 1024 * 1024;

  /// A video's still is replaced later when the phone sends a better frame
  /// (gallery.py, poster upload), under the same name, so a cached one is
  /// re-checked after a day rather than trusted for ever.
  static const videoMaxAge = Duration(days: 1);

  final _client = http.Client();
  final _inFlight = <String, Future<Uint8List>>{};
  final _waiting = <_Job>[];
  int _running = 0;
  Future<Directory>? _dir;
  bool _trimmed = false;

  @visibleForTesting
  int debugDownloads = 0;

  Future<Directory> _directory() => _dir ??= () async {
        final base = await getApplicationCacheDirectory();
        final d = Directory('${base.path}${Platform.pathSeparator}thumbs');
        if (!d.existsSync()) d.createSync(recursive: true);
        return d;
      }();

  /// Tests point the store at a temporary folder instead of the app's cache.
  @visibleForTesting
  void debugUseDirectory(Directory d) => _dir = Future.value(d);

  @visibleForTesting
  String debugFileName(String key) => _fileName(key);

  String _fileName(String key) =>
      '${sha1.convert(utf8.encode(key)).toString()}.jpg';

  /// The bytes of one thumbnail: from disk if held, otherwise downloaded and
  /// then kept. Two tiles asking for the same photo share one download.
  Future<Uint8List> load(String key, String url, {Duration? maxAge}) {
    final running = _inFlight[key];
    if (running != null) return running;
    // A BLOCK BODY, NOT `=> _inFlight.remove(key)`. remove() returns the
    // removed value — this very future — and whenComplete WAITS on a future
    // its callback returns, so the arrow form made every load wait on itself
    // for ever. Found on the emulator: 40 thumbnails read from disk, none drawn.
    final f = _load(key, url, maxAge).whenComplete(() {
      _inFlight.remove(key);
    });
    _inFlight[key] = f;
    return f;
  }

  Future<Uint8List> _load(String key, String url, Duration? maxAge) async {
    final dir = await _directory();
    _scheduleTrim(dir);
    final file = File('${dir.path}${Platform.pathSeparator}${_fileName(key)}');
    try {
      if (file.existsSync()) {
        final fresh = maxAge == null ||
            DateTime.now().difference(file.lastModifiedSync()) < maxAge;
        if (fresh) {
          final bytes = await file.readAsBytes();
          if (bytes.isNotEmpty) return bytes;
        }
      }
    } catch (_) {
      // A half-written or unreadable file is simply fetched again.
    }
    final bytes = await _queued(key, url);
    // Written beside and renamed, so a crash mid-write never leaves a
    // truncated JPEG that would be read back as a grey tile for ever.
    try {
      final tmp = File('${file.path}.part');
      await tmp.writeAsBytes(bytes, flush: false);
      await tmp.rename(file.path);
    } catch (_) {
      // Out of space or the cache was cleared under us: the tile still shows.
    }
    return bytes;
  }

  /// The newest signed URL seen for each thumbnail.
  ///
  /// The grid can be drawn from a list saved on the phone (grid_snapshot.dart)
  /// whose URLs were signed up to a day ago and may have
  /// expired. A thumbnail already on disk does not care; one that is not
  /// waits here for the refreshed list to supply a live URL instead of
  /// failing with the dead one and staying a grey square.
  final _latest = <String, String>{};
  final _fresh = <String, Completer<void>>{};

  void remember(String key, String url) {
    if (_latest[key] == url) return;
    _latest[key] = url;
    _fresh.remove(key)?.complete();
  }

  /// Seconds-since-epoch expiry in a signed media URL (`?t=<exp>.<mac>`),
  /// or null when there is none to read. Pure; tested.
  @visibleForTesting
  static int? expiryOf(String url) {
    final t = Uri.tryParse(url)?.queryParameters['t'];
    if (t == null) return null;
    return int.tryParse(t.split('.').first);
  }

  static bool _expired(String url) {
    final exp = expiryOf(url);
    // A minute's margin: the request still has to cross the tunnel.
    return exp != null &&
        exp < DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60;
  }

  Future<String> _liveUrl(String key, String url) async {
    var u = _latest[key] ?? url;
    if (!_expired(u)) return u;
    final c = _fresh.putIfAbsent(key, Completer<void>.new);
    await c.future.timeout(const Duration(seconds: 20), onTimeout: () {});
    return _latest[key] ?? u;
  }

  Future<Uint8List> _queued(String key, String url) async {
    final job = _Job(await _liveUrl(key, url));
    _waiting.add(job);
    _pump();
    return job.done.future;
  }

  void _pump() {
    while (_running < _maxParallel && _waiting.isNotEmpty) {
      // Newest first: what the finger is on now, not what it passed.
      final job = _waiting.removeLast();
      _running++;
      _fetch(job.url).then(job.done.complete, onError: job.done.completeError)
          .whenComplete(() {
        _running--;
        _pump();
      });
    }
  }

  Future<Uint8List> _fetch(String url) async {
    debugDownloads++;
    final r = await _client
        .get(Uri.parse(url))
        .timeout(const Duration(seconds: 30));
    if (r.statusCode != 200 || r.bodyBytes.isEmpty) {
      throw HttpException('thumbnail ${r.statusCode}', uri: Uri.parse(url));
    }
    return r.bodyBytes;
  }

  /// Keep the cache under [maxBytes], oldest first. Once per launch, a while
  /// after the first thumbnail, so it never competes with the grid appearing.
  void _scheduleTrim(Directory dir) {
    if (_trimmed) return;
    _trimmed = true;
    Timer(const Duration(seconds: 20), () => trim(dir, maxBytes));
  }

  @visibleForTesting
  static Future<void> trim(Directory dir, int limit) async {
    try {
      final files = <(File, int, DateTime)>[];
      var total = 0;
      await for (final e in dir.list()) {
        if (e is! File) continue;
        final s = await e.stat();
        files.add((e, s.size, s.modified));
        total += s.size;
      }
      if (total <= limit) return;
      files.sort((a, b) => a.$3.compareTo(b.$3));
      for (final (f, size, _) in files) {
        if (total <= limit * 0.8) break;
        try {
          await f.delete();
          total -= size;
        } catch (_) {}
      }
    } catch (_) {
      // Housekeeping only; a failure costs disk space, not a photo.
    }
  }

  /// Remove every saved thumbnail — for "clear cache" and sign-out.
  Future<void> clear() async {
    try {
      final d = await _directory();
      if (d.existsSync()) await d.delete(recursive: true);
    } catch (_) {}
    _dir = null;
  }
}

class _Job {
  _Job(this.url);
  final String url;
  final done = Completer<Uint8List>();
}

/// An image provider whose identity is the thumbnail, not its signed URL.
@immutable
class ThumbImage extends ImageProvider<ThumbImage> {
  const ThumbImage(this.cacheKey, this.url, {this.maxAge});

  final String cacheKey;

  /// Only used to fetch; deliberately NOT part of equality.
  final String url;
  final Duration? maxAge;

  @override
  Future<ThumbImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<ThumbImage>(this);

  @override
  ImageStreamCompleter loadImage(ThumbImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(
        codec: _decode(key, decode),
        scale: 1.0,
        debugLabel: key.cacheKey,
      );

  Future<ui.Codec> _decode(ThumbImage key, ImageDecoderCallback decode) async {
    final Uint8List bytes;
    try {
      bytes = await ThumbStore.instance
          .load(key.cacheKey, key.url, maxAge: key.maxAge);
    } catch (e) {
      // Logged, not swallowed: the tile shows its broken-image mark, and this
      // line in logcat says which photo and why.
      debugPrint('SafeNest thumb failed ${key.cacheKey}: $e');
      rethrow;
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) =>
      other is ThumbImage && other.cacheKey == cacheKey;

  @override
  int get hashCode => cacheKey.hashCode;

  @override
  String toString() => 'ThumbImage($cacheKey)';
}
