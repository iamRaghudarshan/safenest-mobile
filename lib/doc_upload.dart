/// Sending a file into Files in resumable pieces.
///
/// WHY NOT ONE REQUEST
/// The Files screen used to read the whole file into memory and post it as one
/// multipart request. Three things followed: anything over Cloudflare's 100 MB
/// request limit could never arrive, a phone asked for a few hundred MB at
/// once is a phone that kills the app, and a dropped connection at 95% started
/// the file again from nothing.
///
/// Here the file is read 8 MB at a time from disk and sent to
/// `/api/documents/upload/chunk`, the route the web app uses. The computer
/// keeps what arrived, so after any failure the next piece starts from what
/// it actually holds (`/upload/status`), never from a guess. A lost or slow
/// connection is retried until it works or the person presses Cancel; a
/// refusal (a 4xx that is not about the connection) is final, because asking
/// again would get the same answer.
library;

import 'dart:async';
import 'dart:io';

import 'api.dart';

/// Thrown for an answer that will not change by asking again.
class DocUploadError implements Exception {
  DocUploadError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Raised inside [sendDocument] when [stopped] turns true.
class DocUploadStopped implements Exception {}

/// A file already in the target folder under the same name.
class DocClash {
  DocClash({required this.existingId, required this.identical});
  final int existingId;

  /// Same name AND same size: the same file, so it is never replaced, only
  /// skipped. Replacing would just stack up versions of identical bytes.
  final bool identical;
}

/// What to do with one file that clashes.
enum DocChoice { skip, replace, keepBoth }

const _piece = 8 * 1024 * 1024;

/// A stable id for one upload of one file, so a retry, or the same upload
/// started again after the app was closed, continues the same part file on
/// the computer. Letters and digits only, which is all the server keeps.
String docUploadId(String path, int size, int modifiedMs, int folderId,
    {int replaceId = 0, String asName = ''}) {
  final s = '$path|$size|$modifiedMs|$folderId|r$replaceId|n$asName';
  var a = 0x811c9dc5, b = 0x01000193 ^ s.length;
  for (final c in s.codeUnits) {
    a = ((a ^ c) * 0x01000193) & 0xffffffff;
    b = ((b ^ c) * 0x5bd1e995) & 0xffffffff;
  }
  return 'p${a.toRadixString(16).padLeft(8, '0')}${b.toRadixString(16).padLeft(8, '0')}';
}

/// "Name (2).ext", the first such name not already in [taken] (lower-cased).
String docFreeName(String name, Set<String> taken) {
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final ext = dot > 0 ? name.substring(dot) : '';
  for (var i = 2;; i++) {
    final n = '$stem ($i)$ext';
    if (taken.add(n.toLowerCase())) return n;
  }
}

/// Upload [file] into [folderId] (0 = the top level), or in place of
/// [replaceId] (the old file is kept as a version), under [name].
///
/// Returns the document the computer filed. Throws [DocUploadError] for a
/// refusal and [DocUploadStopped] once [stopped] says so. [onNote] carries a
/// sentence about a wait in progress ("trying again in 8 s"), and null once
/// things are moving again.
Future<Map<String, dynamic>> sendDocument(
  Api api,
  File file,
  String name, {
  int folderId = 0,
  int replaceId = 0,
  String asName = '',
  void Function(int sent, int total)? onBytes,
  void Function(String? note)? onNote,
  bool Function()? stopped,
}) async {
  final stat = await file.stat();
  final total = stat.size;
  final send = asName.isNotEmpty ? asName : name;
  final id = docUploadId(file.path, total, stat.modified.millisecondsSinceEpoch, folderId,
      replaceId: replaceId, asName: asName);
  const base = '/api/documents/upload';
  final q = 'upload_id=$id&total=$total&filename=${Uri.encodeQueryComponent(send)}'
      '${folderId > 0 ? '&folder_id=$folderId' : ''}'
      '${replaceId > 0 ? '&replace_id=$replaceId' : ''}';

  void check() {
    if (stopped?.call() ?? false) throw DocUploadStopped();
  }

  Future<void> wait(Duration d) async {
    final end = DateTime.now().add(d);
    while (DateTime.now().isBefore(end)) {
      check();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }

  void abandon() {
    api.post('$base/abandon?upload_id=$id').catchError((_) => null);
  }

  /// What the computer holds now: (received, the finished item if it is
  /// done). Waits through an outage, and while the computer is still filing
  /// the file. Null when the computer has no such route (an older SafeNest).
  Future<({int received, Map<String, dynamic>? item})?> resync() async {
    for (var n = 1;; n++) {
      check();
      dynamic s;
      try {
        s = await api.get('$base/status?upload_id=$id');
      } on ApiError catch (e) {
        if (e.status == 401) throw DocUploadError('Signed out — sign in again and upload it again');
        if (e.status == 404 || e.status == 405) return null;
        if (e.offline || e.status >= 500 || e.status == 0) {
          onNote?.call('No answer from your computer — trying again');
          await wait(Duration(seconds: n < 5 ? 1 << n : 30));
          continue;
        }
        throw DocUploadError(e.message);
      }
      if (s is! Map || !s.containsKey('upload_id')) return null;
      if (s['complete'] == true && s['item'] is Map) {
        return (received: total, item: Map<String, dynamic>.from(s['item'] as Map));
      }
      if (s['filing'] != true) {
        return (received: (s['received'] as num?)?.toInt() ?? 0, item: null);
      }
      onNote?.call('Saving on your computer…');
      await wait(const Duration(seconds: 3));
    }
  }

  Map<String, dynamic> done(Map<String, dynamic> item) {
    abandon();   // forget the server's marker, so the same file can come again later
    onNote?.call(null);
    return item;
  }

  try {
    final first = await resync();
    if (first == null) {
      // A computer from before pieces existed (customers update on their own
      // schedule): send it whole through the routes it has, as before.
      final bytes = await file.readAsBytes();
      if (replaceId > 0) {
        final r = await api.postMultipartJson('/api/documents/$replaceId/replace',
            fileField: 'file', filename: send, bytes: bytes);
        final item = (r is Map ? r['item'] : null);
        return item is Map ? Map<String, dynamic>.from(item) : {'id': replaceId};
      }
      final r = await api.postMultipartJson('/api/documents',
          fileField: 'file', filename: send, bytes: bytes);
      final item = (r is Map ? r['item'] : null);
      if (item is! Map) throw DocUploadError('Your computer did not file it');
      // That route always files at the top level.
      final newId = (item['id'] as num?)?.toInt();
      if (newId != null && folderId > 0) {
        await api.post('/api/documents/move', {'ids': [newId], 'folder_id': folderId});
      }
      return Map<String, dynamic>.from(item);
    }
    if (first.item != null) return done(first.item!);
    var off = first.received.clamp(0, total);
    onBytes?.call(off, total);

    final handle = await file.open();
    try {
      var failures = 0;
      for (;;) {
        check();
        await handle.setPosition(off);
        final bytes = await handle.read(off + _piece > total ? total - off : _piece);
        final r = await api.postRawResult(
            '$base/chunk?$q&offset=$off', bytes, 'application/octet-stream');
        if (r.status == 200) {
          failures = 0;
          onNote?.call(null);
          if (r.body['complete'] == true && r.body['item'] is Map) {
            return done(Map<String, dynamic>.from(r.body['item'] as Map));
          }
          off = ((r.body['received'] as num?)?.toInt() ?? off + bytes.length).clamp(0, total);
          onBytes?.call(off, total);
          continue;
        }
        if (r.status == 401) {
          throw DocUploadError('Signed out — sign in again and upload it again');
        } else if (r.status == 507) {
          onNote?.call('${r.body['detail'] ?? "Your computer's disk is full"} — free some space there and it carries on');
          await wait(const Duration(seconds: 30));
        } else if (r.status >= 400 && r.status < 500 && r.status != 408 && r.status != 409 && r.status != 429) {
          throw DocUploadError('${r.body['detail'] ?? 'Your computer refused it (${r.status})'}');
        } else if (r.status != 409) {
          // No answer, a timeout, the tunnel or a 5xx: the connection, not
          // the file. Wait longer each time, up to 30 s, and never give up
          // on our own; Cancel is the way out.
          failures++;
          final secs = failures < 5 ? 1 << failures : 30;
          onNote?.call(r.status == kTimedOut
              ? 'Your connection is slow — trying again in $secs s'
              : 'No answer from your computer — trying again in $secs s');
          await wait(Duration(seconds: secs));
        }
        final s = await resync();
        if (s == null) throw DocUploadError('Your computer stopped answering uploads');
        if (s.item != null) return done(s.item!);
        off = s.received.clamp(0, total);
        onBytes?.call(off, total);
      }
    } finally {
      await handle.close();
    }
  } on DocUploadStopped {
    // Cancelled: the half-sent copy should not sit on the computer's disk.
    // Asked twice, because the computer may still be writing the last piece.
    abandon();
    Future<void>.delayed(const Duration(seconds: 3), abandon);
    rethrow;
  }
}
