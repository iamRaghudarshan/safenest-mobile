/// The first page of the photo timeline, saved on the phone.
///
/// Opening Photos used to mean a spinner for as long as the list took to come
/// through the tunnel, then a grid of empty squares while every thumbnail did
/// the same. Google Photos opens on the grid instantly because it draws from
/// what the phone already holds and refreshes behind it. This is the list half
/// of that; thumb_cache.dart is the picture half.
///
/// One file per server address and account, so signing into a different
/// SafeNest — or as someone else — never shows the previous person's photos.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'session.dart';

class GridSnapshot {
  GridSnapshot(this.items, this.total, this.videoTotal);

  final List<Map<String, dynamic>> items;
  final int total;
  final int videoTotal;

  /// Older than this and it is not worth drawing: the library has probably
  /// changed enough that the jump to the fresh list would be jarring.
  static const maxAge = Duration(days: 14);

  static Future<File?> _file(Session s) async {
    final base = s.baseUrl ?? '';
    final who = '${s.user?['id'] ?? s.user?['email'] ?? ''}';
    if (base.isEmpty || who.isEmpty) return null;
    final id = sha1.convert(utf8.encode('$base|$who')).toString().substring(0, 16);
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}grid_$id.json');
  }

  static Future<GridSnapshot?> read(Session s) async {
    try {
      final f = await _file(s);
      if (f == null || !f.existsSync()) return null;
      if (DateTime.now().difference(f.lastModifiedSync()) > maxAge) return null;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return null;
      final items = [
        for (final e in (j['items'] as List? ?? const []))
          if (e is Map) Map<String, dynamic>.from(e),
      ];
      if (items.isEmpty) return null;
      return GridSnapshot(items, (j['total'] as num?)?.toInt() ?? items.length,
          (j['video_total'] as num?)?.toInt() ?? 0);
    } catch (_) {
      // A damaged snapshot only costs the instant first frame.
      return null;
    }
  }

  static Future<void> write(Session s, List<Map<String, dynamic>> items,
      int total, int videoTotal) async {
    try {
      final f = await _file(s);
      if (f == null) return;
      final tmp = File('${f.path}.part');
      await tmp.writeAsString(jsonEncode(
          {'items': items, 'total': total, 'video_total': videoTotal}));
      await tmp.rename(f.path);
    } catch (_) {
      // Not saved: the next launch simply waits for the network, as before.
    }
  }

  /// Forget every saved timeline — on sign-out.
  static Future<void> clearAll() async {
    try {
      final dir = await getApplicationSupportDirectory();
      for (final e in dir.listSync()) {
        final n = e.path.split(Platform.pathSeparator).last;
        if (e is File && n.startsWith('grid_') && n.endsWith('.json')) {
          e.deleteSync();
        }
      }
    } catch (_) {}
  }
}
