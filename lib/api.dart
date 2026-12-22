/// Talking to the customer's own SafeNest, and nothing else.
///
/// The web app's api.ts is the model for this, deliberately — the same server,
/// the same JWT, the same errors — so a fix in one is a fix worth copying to the
/// other rather than a difference to discover later.
///
/// TWO THINGS CARRIED OVER FROM ITS MISTAKES
///
/// A validation failure answers with a LIST of objects, not a string. Rendering
/// that naively produced the literal text "[object Object]" in the web app, shown
/// to a real person, saying nothing. `_readable` unpacks it here from the start.
///
/// The base address is the CUSTOMER'S machine, and there is no default for it.
/// Nothing in this app may ever point at the publisher's server: that was a real
/// bug in the desktop product, where a hard-coded address meant every customer's
/// Profile screen advertised somebody else's domain as "your web address".
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'dart:typed_data' show BytesBuilder;
import 'dart:io';

import 'package:http/http.dart' as http;

/// An upload that ran out of time rather than failing to connect.
///
/// Negative so it can never collide with an HTTP status, and distinct from 0,
/// which means "could not reach it at all".
const int kTimedOut = -2;

class ApiError implements Exception {
  ApiError(this.status, this.message, {this.offline = false, this.licence});
  final int status;
  final String message;
  final bool offline;

  /// The licence gate answers 402 with {state, expires_on, key_id} beside the
  /// message. Kept whole rather than flattened to a sentence: "expired" and
  /// "withdrawn" need different things said to the person, and the key id is
  /// what they will be asked for when they get in touch.
  final Map<String, dynamic>? licence;

  bool get licenceBlocked => status == 402;

  @override
  String toString() => message;
}

const _offlineMsg = 'No connection — your records are on your own computer, '
    'and this phone cannot reach it right now.';
const _unreachableMsg = 'Cannot reach your SafeNest. Check the address, and that '
    'the computer running it is switched on.';

/// Endpoints that answer 401 to a perfectly good session — because the
/// PASSWORD or CODE typed into them was wrong, not because the token is.
///
/// Read from the server (backend/app/routers/auth.py, devices.py): the sign-in
/// steps, turning two-step sign-in off and minting new recovery codes (both
/// re-ask for the password), a web-view handoff code being spent, and device
/// tokens. Signing somebody out because they mistyped their password into a
/// confirmation box would be its own bug. change-password answers 400 for a
/// wrong current password, so it is not here.
const _credentialChecks = [
  '/api/auth/login', // and /api/auth/login/2fa below it
  '/api/auth/2fa/disable',
  '/api/auth/2fa/recovery/new',
  '/api/auth/handoff/redeem',
  '/api/auth/pair/redeem', // a used or expired QR code, not a dead session
  '/api/devices/upload',
];

/// Whether a 401 from [path], sent WITH a token, means the session is dead.
@visibleForTesting
bool unauthorisedMeansSignedOut(String path) {
  final p = (Uri.tryParse(path)?.path ?? path).replaceAll(RegExp(r'/+$'), '');
  for (final c in _credentialChecks) {
    if (p == c || p.startsWith('$c/')) return false;
  }
  return true;
}

/// The last refused session: the token that was refused, and the server's
/// sentence. Set just before [Api.onUnauthorized] is called, and read by
/// Session as it decides whether to sign out.
///
/// A variable beside the callback rather than an argument to it, because that
/// callback's shape is shared by tests and wrappers, and none of them needs
/// either part.
({String token, String? detail})? lastSessionRefusal;

/// Whether [detail] says this device was taken off the account's signed-in
/// devices list on another device (backend signins.py, REMOVED), rather than
/// the session simply running out. Matched on a phrase, so a newer server
/// that rewords the sentence still counts.
bool refusalMeansRemoved(String? detail) =>
    detail != null && detail.contains('removed from your signed-in devices');

/// The `detail` sentence from a refusal's body, in whatever shape the body
/// arrived: decoded already, as text, or as bytes. Null when there is none.
@visibleForTesting
String? refusalDetail(Object? body) {
  var data = body;
  try {
    if (data is List<int>) data = utf8.decode(data, allowMalformed: true);
    if (data is String) data = data.isEmpty ? null : jsonDecode(data);
  } catch (_) {
    return null; // not JSON, so there is no sentence to read
  }
  return (data is Map && data['detail'] is String) ? data['detail'] as String : null;
}

class Api {
  Api({
    required this.baseUrl,
    this.token,
    this.onLicenceBlocked,
    this.onUnauthorized,
    this.onConnectionFailed,
  });

  /// Asked when a request never reached the computer at all: returns another
  /// address to try ONCE, or null. This is how a request that was in flight
  /// while the phone walked out of the house (direct -> internet), or got home
  /// to a dead broadband line (internet -> direct), still lands.
  ///
  /// Whatever it returns must already be safe to send the token to — the
  /// internet address, or a LAN address that has PROVEN itself (Session and
  /// connect_route.dart guarantee that); this class does not re-check.
  final Future<String?> Function(String failedBase)? onConnectionFailed;

  /// Told whenever the server refuses on licence grounds, so the whole app can
  /// say so once instead of every screen discovering it separately. The gate is
  /// global — middleware over every /api/ path — so the answer to it should be
  /// global too.
  final void Function(ApiError)? onLicenceBlocked;

  /// Told when the server refuses THE SESSION — a 401 to a request that
  /// carried a token, from anything but [_credentialChecks]. The token has
  /// expired, or was retired by a password change or a removal on the
  /// computer; every further call will fail the same way, so the app signs out
  /// once here instead of each screen showing "Not authenticated" in turn.
  final void Function()? onUnauthorized;

  /// [body] is the answer, in any shape [refusalDetail] reads; it is only
  /// looked at when the session was refused.
  void _noteStatus(String path, int status, [Object? body]) {
    final sent = token;
    if (status == 401 && sent != null && unauthorisedMeansSignedOut(path)) {
      lastSessionRefusal = (token: sent, detail: refusalDetail(body));
      onUnauthorized?.call();
    }
  }

  /// Who is asking, for the computer's Signed-in devices list:
  /// "SafeNest/2.0.15 (Android 14; Pixel 7)". Set once at launch by
  /// DeviceName.init. Empty in tests, where Dart's default is sent instead.
  static String userAgent = '';

  /// The headers every request carries, whatever else it sends.
  Map<String, String> get _common => {
        if (token != null) 'Authorization': 'Bearer $token',
        if (userAgent.isNotEmpty) 'User-Agent': userAgent,
      };

  /// e.g. https://finmate.example.com — the customer's own address.
  ///
  /// Not final: after a successful retry on another route
  /// ([onConnectionFailed]) the object follows it, so a screen holding one Api
  /// does not go back to the dead address on its next call.
  String baseUrl;
  String? token;

  Uri _url(String path, [Map<String, String>? query]) =>
      _urlOn(baseUrl, path, query);

  static Uri _urlOn(String base, String path, [Map<String, String>? query]) =>
      Uri.parse('${base.replaceAll(RegExp(r'/+$'), '')}$path')
          .replace(queryParameters: query);

  Map<String, String> _headers({bool json = true}) => {
        if (json) 'Content-Type': 'application/json',
        ..._common,
      };

  Future<dynamic> get(String path, [Map<String, String>? query]) => _send(
      path,
      (b) => http.get(_urlOn(b, path, query), headers: _headers(json: false)));

  Future<dynamic> post(String path, [Object? body]) =>
      _send(path, (b) => http.post(
            _urlOn(b, path),
            headers: _headers(),
            body: body == null ? null : jsonEncode(body),
          ));

  Future<dynamic> put(String path, [Object? body]) =>
      _send(path, (b) => http.put(
            _urlOn(b, path),
            headers: _headers(),
            body: body == null ? null : jsonEncode(body),
          ));

  Future<dynamic> delete(String path) => _send(path,
      (b) => http.delete(_urlOn(b, path), headers: _headers(json: false)));

  /// Fetch a file's bytes — a document to open, an export to save.
  ///
  /// Signed and expiring on the server, and bound to the owner, so this cannot
  /// be handed to an external viewer as a URL and fetched later: by then the
  /// signature has lapsed. It is downloaded here and written to a temporary file
  /// instead, which is also the only way a PDF viewer on the phone can see it.
  Future<List<int>> download(String path) async {
    final res = await http.get(_url(path), headers: _common)
        .timeout(const Duration(minutes: 5));
    _noteStatus(path, res.statusCode, res.bodyBytes);
    if (res.statusCode >= 400) {
      throw ApiError(res.statusCode,
          res.statusCode == 404 ? 'That file is no longer there' : 'Could not fetch it');
    }
    return res.bodyBytes;
  }

  /// A POST whose ANSWER is a file rather than JSON.
  ///
  /// `download` above cannot do it: the export endpoint needs a body saying
  /// WHICH documents, and a GET has nowhere to put a list of ids. Reading the
  /// answer as bytes matters too — decoding a zip as text and then failing to
  /// parse it is the shape this would otherwise take.
  Future<List<int>> downloadPost(String path, Object body) async {
    final res = await http
        .post(_url(path),
            headers: {
              'Content-Type': 'application/json',
              ..._common,
            },
            body: jsonEncode(body))
        .timeout(const Duration(minutes: 5));
    _noteStatus(path, res.statusCode, res.bodyBytes);
    if (res.statusCode >= 400) {
      // The body of a failure IS json, even here, so the server's own sentence
      // is used when there is one.
      String msg = 'Could not fetch it';
      try {
        final d = jsonDecode(utf8.decode(res.bodyBytes));
        if (d is Map && d['detail'] is String) msg = d['detail'] as String;
      } catch (_) {}
      throw ApiError(res.statusCode, msg);
    }
    return res.bodyBytes;
  }

  /// Stream a GET into [out] without ever holding the file in memory.
  ///
  /// `download` above reads the whole answer into a list first, so a large
  /// file was as much RAM as it was big, with no progress until the end,
  /// and Android kills an app that asks for a few hundred MB at once. Here
  /// the bytes go to `<out>.part` as they arrive and are renamed only once
  /// complete, so a cut-off download never looks like a finished file.
  ///
  /// The time limit is on SILENCE (two minutes without a byte), not on the
  /// whole transfer, which for a big file on a slow line can take an hour.
  Future<void> downloadToFile(String path, File out,
      {void Function(int got, int? total)? onProgress}) async {
    final client = http.Client();
    final tmp = File('${out.path}.part');
    try {
      final req = http.Request('GET', _url(path));
      req.headers.addAll(_common);
      final res = await client.send(req).timeout(const Duration(minutes: 1));
      if (res.statusCode >= 400) {
        String? text;
        try {
          text = await res.stream.bytesToString();
        } catch (_) {}
        _noteStatus(path, res.statusCode, text);
        var msg = res.statusCode == 404 ? 'That file is no longer there' : 'Could not fetch it';
        // The server's own sentence where it has one, except on a 404, which
        // a signed link answers with a bare "Not found" on purpose.
        try {
          final d = jsonDecode(text ?? '');
          if (res.statusCode != 404 && d is Map && d['detail'] is String) msg = d['detail'] as String;
        } catch (_) {}
        throw ApiError(res.statusCode, msg);
      }
      final total = res.contentLength;
      final sink = tmp.openWrite();
      var got = 0;
      try {
        await for (final chunk in res.stream.timeout(const Duration(minutes: 2))) {
          sink.add(chunk);
          got += chunk.length;
          onProgress?.call(got, total);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (total != null && got != total) {
        throw ApiError(0, 'The download was cut off — try again', offline: true);
      }
      if (await out.exists()) await out.delete();
      await tmp.rename(out.path);
    } on TimeoutException {
      throw ApiError(0, 'Your computer stopped sending — try again', offline: true);
    } on SocketException {
      throw ApiError(0, 'Could not reach your computer — try again', offline: true);
    } on http.ClientException {
      throw ApiError(0, 'The connection dropped — try again', offline: true);
    } finally {
      client.close();
      if (await tmp.exists()) {
        try { await tmp.delete(); } catch (_) {}
      }
    }
  }

  /// The server has no such route at all: an older SafeNest. FastAPI's own
  /// "Not Found" (or a 405), as against this app's 404s, which always say
  /// what was not found ("Document not found", "Nothing to export").
  static bool _routeMissing(ApiError e) =>
      e.status == 405 || (e.status == 404 && e.message == 'Not Found');

  /// One document (or one old [version] of it) streamed into [out].
  ///
  /// Through the short-lived signed link from `/link`, so the file never sits
  /// in memory. A computer still running a server from before that route
  /// answers 404/405 there, and gets the old authenticated path instead,
  /// which streams the same way.
  Future<void> downloadDocument(int id, File out,
      {int version = 0, void Function(int got, int? total)? onProgress}) async {
    String path;
    try {
      final r = await post('/api/documents/$id/link${version > 0 ? '?version=$version' : ''}');
      path = '${(r as Map)['url']}';
    } on ApiError catch (e) {
      if (!_routeMissing(e)) rethrow;
      path = version > 0 ? '/api/documents/$id/versions/$version/file' : '/api/documents/$id/file';
    }
    await downloadToFile(path, out, onProgress: onProgress);
  }

  /// Several documents, or a whole folder with its subfolders, as one zip
  /// the server streams while it builds it, into [out]. Falls back to the
  /// older whole-zip POST on a server that predates `/export/link`.
  Future<void> downloadZip(Map<String, Object?> body, File out,
      {void Function(int got, int? total)? onProgress}) async {
    String path;
    try {
      final r = await post('/api/documents/export/link', body);
      path = '${(r as Map)['url']}';
    } on ApiError catch (e) {
      if (!_routeMissing(e)) rethrow;
      final bytes = await downloadPost('/api/documents/export', body);
      await out.writeAsBytes(bytes);
      return;
    }
    await downloadToFile(path, out, onProgress: onProgress);
  }

  /// Every photo and video (or one album, or [ids]) as one zip the server
  /// streams, originals in year folders. No older fallback: a computer
  /// without the route says so as "update SafeNest on your computer".
  Future<void> downloadPhotosZip(Map<String, Object?> body, File out,
      {void Function(int got, int? total)? onProgress}) async {
    final dynamic r;
    try {
      r = await post('/api/gallery/export/link', body);
    } on ApiError catch (e) {
      if (_routeMissing(e)) throw ApiError(404, 'Update SafeNest on your computer to download all photos');
      rethrow;
    }
    await downloadToFile('${(r as Map)['url']}', out, onProgress: onProgress);
  }

  /// One file plus form fields, framed by hand.
  ///
  /// By hand rather than with a client package because the framing has to match
  /// what the server's UploadFile expects exactly, and that shape has already
  /// been driven end to end against these endpoints.
  /// Builds the multipart body. Shared so the two callers cannot drift.
  ///
  /// A BytesBuilder rather than `<int>[]` + addAll: that builds a growable list
  /// of BOXED integers, which for an 8 MB image is eight million heap objects
  /// instead of an eight-megabyte buffer.
  List<int> _multipart(
    String boundary, {
    required String fileField,
    required String filename,
    required List<int> bytes,
    Map<String, String> fields = const {},
  }) {
    // A filename is a header VALUE — a quote or a newline in it breaks the
    // Content-Disposition line, and a newline can inject headers of its own.
    final safe = filename
        .replaceAll(RegExp(r'[\r\n"\\]'), '_')
        .replaceAll(RegExp(r'[\x00-\x1f]'), '_');

    final buf = BytesBuilder(copy: false);
    void add(String s) => buf.add(utf8.encode(s));

    fields.forEach((k, v) {
      add('--$boundary\r\nContent-Disposition: form-data; name="$k"\r\n\r\n$v\r\n');
    });
    add('--$boundary\r\n'
        'Content-Disposition: form-data; name="$fileField"; filename="$safe"\r\n'
        'Content-Type: application/octet-stream\r\n\r\n');
    buf.add(bytes);
    add('\r\n--$boundary--\r\n');
    return buf.takeBytes();
  }

  /// Upload and return the parsed reply, THROWING ApiError with whatever the
  /// server said.
  ///
  /// `postMultipart` returns a bool, which throws away the one useful thing:
  /// this endpoint answers "Image too large (max 8 MB)" and "That file isn't a
  /// readable image", and a person can act on either. A bare false leaves them
  /// pressing the same button again.
  Future<dynamic> postMultipartJson(
    String path, {
    required String fileField,
    required String filename,
    required List<int> bytes,
    Map<String, String> fields = const {},
  }) async {
    final boundary = '----safenest${DateTime.now().microsecondsSinceEpoch}';
    final body = _multipart(boundary,
        fileField: fileField, filename: filename, bytes: bytes, fields: fields);

    http.Response res;
    try {
      res = await http
          .post(_url(path),
              headers: {
                'Content-Type': 'multipart/form-data; boundary=$boundary',
                ..._common,
              },
              body: body)
          .timeout(const Duration(minutes: 5));
    } on SocketException {
      throw ApiError(0, _offlineMsg, offline: true);
    } catch (_) {
      throw ApiError(0, _unreachableMsg, offline: true);
    }

    dynamic data;
    if (res.body.isNotEmpty) {
      try {
        data = jsonDecode(res.body);
      } catch (_) {
        data = res.body;
      }
    }
    _noteStatus(path, res.statusCode, data);
    if (res.statusCode >= 200 && res.statusCode < 300) return data;

    final detail = (data is Map && data['detail'] != null)
        ? '${data['detail']}'
        : 'That could not be uploaded (${res.statusCode}).';
    throw ApiError(res.statusCode, detail);
  }

  /// SEVERAL files under the SAME field name, plus form fields.
  ///
  /// `POST /api/documents/scan` takes `files: list[UploadFile]` — one part per
  /// page, in order — and assembles them into a single multi-page PDF. A
  /// scanned passport is one document, not a pile of loose photos, and nothing
  /// here could send more than one file at a time.
  ///
  /// Order is the order of the list, and it matters: it becomes the page order
  /// of the PDF.
  Future<dynamic> postMultipartFiles(
    String path, {
    required String fileField,
    required List<({String name, List<int> bytes})> files,
    Map<String, String> fields = const {},
  }) async {
    final boundary = '----safenest${DateTime.now().microsecondsSinceEpoch}';
    final buf = BytesBuilder(copy: false);
    void add(String s) => buf.add(utf8.encode(s));

    fields.forEach((k, v) {
      add('--$boundary\r\nContent-Disposition: form-data; name="$k"\r\n\r\n$v\r\n');
    });
    for (final f in files) {
      final safe = f.name
          .replaceAll(RegExp(r'[\r\n"\\]'), '_')
          .replaceAll(RegExp(r'[\x00-\x1f]'), '_');
      add('--$boundary\r\n'
          'Content-Disposition: form-data; name="$fileField"; filename="$safe"\r\n'
          'Content-Type: image/jpeg\r\n\r\n');
      buf.add(f.bytes);
      add('\r\n');
    }
    add('--$boundary--\r\n');

    http.Response res;
    try {
      res = await http
          .post(_url(path),
              headers: {
                'Content-Type': 'multipart/form-data; boundary=$boundary',
                ..._common,
              },
              body: buf.takeBytes())
          .timeout(const Duration(minutes: 5));
    } on SocketException {
      throw ApiError(0, _offlineMsg, offline: true);
    } catch (_) {
      throw ApiError(0, _unreachableMsg, offline: true);
    }

    dynamic data;
    if (res.body.isNotEmpty) {
      try {
        data = jsonDecode(res.body);
      } catch (_) {
        data = res.body;
      }
    }
    _noteStatus(path, res.statusCode, data);
    if (res.statusCode >= 200 && res.statusCode < 300) return data;
    final detail = (data is Map && data['detail'] != null)
        ? '${data['detail']}'
        : 'That could not be saved (${res.statusCode}).';
    throw ApiError(res.statusCode, detail);
  }

  Future<bool> postMultipart(
    String path, {
    required String fileField,
    required String filename,
    required List<int> bytes,
    Map<String, String> fields = const {},
  }) async {
    final boundary = '----safenest${DateTime.now().microsecondsSinceEpoch}';
    final body = _multipart(boundary,
        fileField: fileField, filename: filename, bytes: bytes, fields: fields);
    try {
      final res = await http
          .post(_url(path),
              headers: {
                'Content-Type': 'multipart/form-data; boundary=$boundary',
                ..._common,
              },
              body: body)
          .timeout(const Duration(minutes: 5));
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  /// A body we have already framed ourselves — one photo, as multipart.
  ///
  /// Returns true for "the server has this photo", which INCLUDES the duplicate
  /// answer. A photo the server already had is not a failure to retry for ever;
  /// it is the backup working, and counting it as an error would make every
  /// second run look broken.
  /// Returns the HTTP status, or 0 when the request never got an answer.
  ///
  /// This used to return a bare bool, and that is precisely why a failing
  /// backup could not be reported: an expired token (401), a lapsed licence
  /// (402), a file the server refused (413) and a dropped connection all
  /// collapsed into `false`. The screen could then only say "could not be
  /// read", which is not even the right half of the system — the photo read
  /// perfectly, the upload failed.
  ///
  /// Keeping the status is what separates "sign in again" from "your laptop is
  /// asleep", and the person can act on exactly one of those.
  /// Status AND body. `postRawStatus` throws the body away, which was fine
  /// until a caller needed to know WHAT the server did, not just that it
  /// worked: /api/gallery/upload answers 200 for a photo it already had, with
  /// `duplicate: true` in the body. Counting that as a new upload is how a
  /// backup reported thousands sent while the gallery gained none.
  /// How long to allow for a body of this size.
  ///
  /// A FLAT FIVE MINUTES WAS THE BUG. backup.dart measured 51 MB in 67 seconds
  /// over the tunnel -- about 0.76 MB/s on a home upstream -- so a 250 MB clip
  /// needs five and a half minutes and timed out at five. Worse, every
  /// exception here became `status: 0`, which the backup screen reports as
  /// "your computer could not be reached", sending somebody to check a network
  /// that was working perfectly. Reported by a customer: 1,137 photos through,
  /// 22 videos refused, all blamed on reachability.
  ///
  /// Allows 100 KB/s, which is well below the measured rate, with a five-minute
  /// floor. A timeout is a last resort against something genuinely stuck, not a
  /// budget for how fast an upload ought to be.
  @visibleForTesting
  static Duration uploadTimeout(int bytes) => _uploadTimeout(bytes);

  static Duration _uploadTimeout(int bytes) {
    final seconds = bytes ~/ 100000;
    return Duration(seconds: seconds < 300 ? 300 : seconds);
  }

  Future<({int status, Map<String, dynamic> body})> postRawResult(
      String path, List<int> body, String contentType) async {
    try {
      final res = await http
          .post(_url(path),
              headers: {
                'Content-Type': contentType,
                ..._common,
              },
              body: body)
          .timeout(_uploadTimeout(body.length));
      Map<String, dynamic> parsed = const {};
      try {
        final d = jsonDecode(res.body);
        if (d is Map) parsed = d.cast<String, dynamic>();
      } catch (_) {
        // A body that is not JSON is not a reason to fail an upload that the
        // status code says succeeded.
      }
      _noteStatus(path, res.statusCode, parsed);
      return (status: res.statusCode, body: parsed);
    } on TimeoutException {
      // NOT the same as unreachable, and saying so matters: one means check
      // the network, the other means the file is large or the link is slow.
      // Collapsing both into 0 is what had a customer checking a computer that
      // was awake the whole time.
      return (status: kTimedOut, body: const <String, dynamic>{});
    } catch (_) {
      return (status: 0, body: const <String, dynamic>{});
    }
  }

  Future<int> postRawStatus(String path, List<int> body, String contentType) async {
    try {
      final res = await http
          .post(_url(path),
              headers: {
                'Content-Type': contentType,
                ..._common,
              },
              body: body)
          .timeout(const Duration(minutes: 5));
      return res.statusCode;
    } catch (_) {
      return 0;   // never reached the server at all
    }
  }

  Future<bool> postRaw(String path, List<int> body, String contentType) async {
    final s = await postRawStatus(path, body, contentType);
    return s >= 200 && s < 300;
  }

  Future<http.Response> _attempt(
      Future<http.Response> Function(String base) run, String base) async {
    try {
      return await run(base).timeout(const Duration(seconds: 60));
    } on SocketException {
      throw ApiError(0, _offlineMsg, offline: true);
    } catch (_) {
      throw ApiError(0, _unreachableMsg, offline: true);
    }
  }

  Future<dynamic> _send(
      String path, Future<http.Response> Function(String base) run) async {
    http.Response res;
    try {
      res = await _attempt(run, baseUrl);
    } on ApiError {
      // Never reached the computer. If the route has changed underneath —
      // or a re-check finds a better one — try the new route ONCE.
      final failed = baseUrl;
      String? next;
      try {
        next = await onConnectionFailed?.call(failed);
      } catch (_) {
        next = null;
      }
      if (next == null || next.isEmpty || next == failed) rethrow;
      res = await _attempt(run, next);
      baseUrl = next;
    }

    dynamic data;
    if (res.body.isNotEmpty) {
      try {
        data = jsonDecode(res.body);
      } catch (_) {
        data = res.body;
      }
    }
    _noteStatus(path, res.statusCode, data);

    if (res.statusCode == 402) {
      // The licence gate. Reads and writes are refused, but an export never is —
      // a lapsed licence ends the right to USE the software, it does not make
      // somebody's records ours to withhold.
      final err = ApiError(
        402,
        _detailOf(data) ?? 'This copy of SafeNest needs its licence renewing.',
        licence: (data is Map && data['licence'] is Map)
            ? Map<String, dynamic>.from(data['licence'] as Map)
            : null,
      );
      onLicenceBlocked?.call(err);
      throw err;
    }
    // A GATEWAY error is not the app failing. 502/503/504 come from the tunnel
    // in front of it: Cloudflare answered, the computer behind it did not. That
    // is the laptop asleep, the API not started, or the terminal closed — none
    // of which is a bug in SafeNest.
    //
    // Lumping these in with 500 told a real person "your SafeNest ran into a
    // problem" while the truth was that it was not running, and sent them
    // looking at the app instead of at the machine. The web client already drew
    // this distinction; it was not carried across, and it cost a sign-in that
    // looked like a broken app.
    // A STORAGE fault is a 503, and it is not a reachability problem. The
    // computer answered; it answered saying it cannot read the disk the records
    // are on. Claimed before the gateway branch below, which would otherwise
    // tell somebody whose USB drive has failed to check that their computer is
    // switched on -- sending them to the one place the fault is not.
    if (res.statusCode == 503 && data is Map && data['storage'] is Map) {
      final s = Map<String, dynamic>.from(data['storage'] as Map);
      final where = (s['volume'] ?? s['folder'] ?? 'another disk').toString();
      final reason = (s['reason'] ?? 'unreadable').toString();
      throw ApiError(
        503,
        reason == 'missing'
            ? 'Your records are kept on $where, which is not connected to your '
                'computer. Nothing has been deleted — plug it back in.'
            : reason == 'readonly'
                ? 'Your records are on $where, which is refusing to be written '
                    'to. Nothing has been deleted.'
                : 'Your records are on $where, which your computer cannot read. '
                    'Nothing has been deleted. It needs looking at on the '
                    'computer itself.',
      );
    }
    if (res.statusCode == 502 || res.statusCode == 503 || res.statusCode == 504) {
      throw ApiError(res.statusCode,
          'Your computer is not answering. Check that it is switched on and '
          'that SafeNest is running on it.',
          offline: true);
    }
    if (res.statusCode >= 500) {
      // The computer now answers an unexpected failure with a sentence and a
      // reference ("quote reference 3f9c2a1b") that finds it in errors.log;
      // show that rather than a sentence that names nothing.
      throw ApiError(res.statusCode,
          _detailOf(data) ?? 'Your SafeNest ran into a problem.');
    }
    if (res.statusCode >= 400) {
      throw ApiError(res.statusCode,
          _detailOf(data) ?? _readable(null, res.statusCode));
    }
    return data;
  }

  String? _detailOf(dynamic data) {
    if (data is Map && data['detail'] != null) {
      return _readable(data['detail'], 0);
    }
    return null;
  }

  /// Whatever came back in `detail`, as a sentence a person can read.
  static String _readable(dynamic detail, int status) {
    if (detail is String && detail.isNotEmpty) return detail;

    String one(dynamic v) {
      if (v is String) return v;
      if (v is Map && v['msg'] is String) {
        // loc is ["body", "name"] — the last part names the field that upset it,
        // which is the difference between "invalid" and "which one?".
        final loc = v['loc'];
        final field = (loc is List && loc.isNotEmpty) ? loc.last : null;
        return (field != null && field != 'body')
            ? '$field: ${v['msg']}'
            : v['msg'] as String;
      }
      return '';
    }

    if (detail is List) {
      final parts = detail.map(one).where((s) => s.isNotEmpty).toList();
      if (parts.isNotEmpty) return parts.join('; ');
    }
    final single = one(detail);
    if (single.isNotEmpty) return single;
    // Never fall through to printing an object. A status code is not much, but
    // it is honest, and "[object Object]" is not even that.
    return status == 422
        ? 'The app sent something this screen could not accept'
        : 'Request failed${status > 0 ? ' ($status)' : ''}';
  }
}
