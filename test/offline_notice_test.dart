// Reported from an iPhone: Reminders showed "From this phone · last checked
// 08-10-2026" in December. The server was answering the whole time. Two things
// are pinned here: a server answer is never thrown away because the phone could
// not keep a copy, and the notice says WHY the list is the phone's copy.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:safenest/api.dart';
import 'package:safenest/offline/mode.dart';
import 'package:safenest/offline/notice.dart';
import 'package:safenest/offline/records.dart';
import 'package:safenest/offline/store.dart';

import 'offline_store_test.dart' show memSecure;

class _CannotKeepStore extends OfflineStore {
  _CannotKeepStore() : super(secure: memSecure(), path: inMemoryDatabasePath);
  @override
  Future<void> putList(String module, List<Map<String, dynamic>> rows) async =>
      throw StateError('keychain refused');
}

Future<HttpServer> _serve(int status, Object body) async {
  final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  s.listen((r) {
    r.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
    r.response.close();
  });
  return s;
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    HttpOverrides.global = null;
  });

  test('a server answer survives the phone failing to keep a copy', () async {
    final server = await _serve(200, {
      'items': [
        {'id': 1, 'title': 'Vitamin D3'}
      ]
    });
    final store = _CannotKeepStore();
    final mode = OfflineMode();
    final got = await OfflineRecords(store: store, mode: mode)
        .list(Api(baseUrl: 'http://127.0.0.1:${server.port}'), 'reminders');
    expect(got.fromCache, isFalse, reason: 'the computer answered; that list is current');
    expect(got.rows.single['title'], 'Vitamin D3');
    expect(mode.computerAway, isFalse, reason: 'a local failure is not the computer being away');
    await server.close(force: true);
  });

  test('a server error is reported as one, not as "unreachable"', () async {
    final server = await _serve(500, {'detail': 'boom'});
    final store = OfflineStore(secure: memSecure(), path: inMemoryDatabasePath);
    await store.clearEverything();
    final mode = OfflineMode();
    final got = await OfflineRecords(store: store, mode: mode)
        .list(Api(baseUrl: 'http://127.0.0.1:${server.port}'), 'reminders');
    expect(got.fromCache, isTrue);
    expect(got.why, CacheReason.serverError);
    expect(mode.computerAway, isFalse);
    await store.close();
    await server.close(force: true);
  });

  test('working offline says so', () async {
    final store = OfflineStore(secure: memSecure(), path: inMemoryDatabasePath);
    await store.clearEverything();
    final mode = OfflineMode();
    await mode.set(true);
    final got = await OfflineRecords(store: store, mode: mode)
        .list(Api(baseUrl: 'http://127.0.0.1:1'), 'reminders');
    expect(got.why, CacheReason.offlineMode);
    await mode.set(false);
    await store.close();
  });

  group('the notice text', () {
    final now = DateTime(2026, 12, 7, 12, 39);
    test('names the switch', () {
      expect(offlineNoticeText(CacheReason.offlineMode, now.subtract(const Duration(minutes: 5)), now),
          'Working offline is on · last updated 5 min ago');
    });
    test('names an unreachable computer, with an old date in full', () {
      expect(offlineNoticeText(CacheReason.unreachable, DateTime(2026, 10, 8, 12, 52), now),
          startsWith('Can\'t reach your computer · last updated on '));
    });
    test('passes the server\'s message through', () {
      expect(offlineNoticeText(CacheReason.serverError, null, now, detail: 'Not allowed'),
          'Your computer answered with an error (Not allowed) · never fetched from your computer');
    });
    test('ages read as words', () {
      expect(cacheAge(now, now), 'just now');
      expect(cacheAge(now.subtract(const Duration(hours: 3)), now), '3 h ago');
      expect(cacheAge(now.subtract(const Duration(days: 1)), now), 'yesterday');
      expect(cacheAge(now.subtract(const Duration(days: 4)), now), '4 days ago');
      // A clock that disagrees must not say "in 13 minutes".
      expect(cacheAge(now.add(const Duration(minutes: 13)), now), 'just now');
    });
  });
}
