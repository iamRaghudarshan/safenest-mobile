// A dead session is noticed wherever it is noticed — any screen, any call —
// and the token is renewed before it can die of old age.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:safenest/api.dart';
import 'package:safenest/session.dart';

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

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    data.remove(key);
  }
}

http.Response _json(int status, Object body) => http.Response(
    jsonEncode(body), status,
    headers: {'content-type': 'application/json'});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('which 401s mean the session is gone', () {
    test('an ordinary endpoint: yes', () {
      for (final p in [
        '/api/expenses',
        '/api/auth/me',
        '/api/auth/refresh',
        '/api/vault/3/reveal',
        '/api/auth/2fa',
        '/api/gallery/upload?x=1',
      ]) {
        expect(unauthorisedMeansSignedOut(p), isTrue, reason: p);
      }
    });

    test('a wrong password or code typed into a box: no', () {
      for (final p in [
        '/api/auth/login',
        '/api/auth/login/2fa',
        '/api/auth/2fa/disable',
        '/api/auth/2fa/recovery/new',
        '/api/auth/handoff/redeem',
        '/api/devices/upload',
      ]) {
        expect(unauthorisedMeansSignedOut(p), isFalse, reason: p);
      }
    });
  });

  group('Api reports a refused session once, and only when it should', () {
    Future<int> run(String path, {String? token, int status = 401}) async {
      var calls = 0;
      await http.runWithClient(() async {
        final api = Api(
            baseUrl: 'https://safenest.example.com',
            token: token,
            onUnauthorized: () => calls++);
        try {
          await api.get(path);
        } on ApiError catch (e) {
          expect(e.status, status);
        }
      }, () => MockClient((_) async => _json(status, {'detail': 'Not authenticated'})));
      return calls;
    }

    test('401 with a token from a normal endpoint', () async {
      expect(await run('/api/expenses', token: 't'), 1);
    });

    test('401 without a token is not a session ending', () async {
      expect(await run('/api/expenses'), 0);
    });

    test('401 from a password re-prompt is not a session ending', () async {
      expect(await run('/api/auth/2fa/disable', token: 't'), 0);
    });

    test('403 is not 401', () async {
      expect(await run('/api/expenses', token: 't', status: 403), 0);
    });

    test('downloads count too', () async {
      var calls = 0;
      await http.runWithClient(() async {
        final api = Api(
            baseUrl: 'https://x.example.com',
            token: 't',
            onUnauthorized: () => calls++);
        await expectLater(api.download('/api/documents/1/file'),
            throwsA(isA<ApiError>()));
      }, () => MockClient((_) async => http.Response('', 401)));
      expect(calls, 1);
    });
  });

  group('Session', () {
    test('a 401 from any screen signs out cleanly, once', () async {
      final store = _Mem()
        ..data['server.token'] = 'dead'
        ..data['server.url'] = 'https://x.example.com';
      final s = Session(store: store)..debugSignedIn('https://x.example.com', 'dead');
      var notified = 0;
      s.addListener(() => notified++);

      await http.runWithClient(() async {
        // Two screens failing at once must not start two sign-outs.
        await Future.wait([
          s.api.get('/api/expenses').catchError((_) => null),
          s.api.get('/api/notes').catchError((_) => null),
        ]);
        await s.signOut(); // waits for the one already running
      }, () => MockClient((_) async => _json(401, {'detail': 'Not authenticated'})));

      expect(s.signedIn, isFalse);
      expect(store.data.containsKey('server.token'), isFalse);
      expect(store.data['server.url'], 'https://x.example.com',
          reason: 'signing out keeps the address');
      expect(s.takeSignOutNotice(), contains('session has ended'));
      expect(s.takeSignOutNotice(), isNull, reason: 'read once');
      expect(notified, greaterThan(0));
    });

    test('a wrong password in a re-prompt does NOT sign out', () async {
      final s = Session(store: _Mem())..debugSignedIn('https://x.example.com', 't');
      await http.runWithClient(() async {
        await expectLater(
            s.api.post('/api/auth/2fa/disable', {'password': 'nope'}),
            throwsA(isA<ApiError>()));
      }, () => MockClient((_) async => _json(401, {'detail': 'That password is not right.'})));
      expect(s.signedIn, isTrue);
    });

    test('a stale token is renewed and the new one stored', () async {
      final now = DateTime(2026, 12, 6, 12);
      final store = _Mem()
        ..data['server.token'] = 'old'
        ..data['server.token.at'] =
            '${now.subtract(const Duration(days: 2)).millisecondsSinceEpoch}';
      final s = Session(store: store)..debugSignedIn('https://x.example.com', 'old');
      String? sentAuth;
      await http.runWithClient(() => s.refreshIfStale(now: now), () => MockClient((req) async {
            expect(req.url.path, '/api/auth/refresh');
            expect(req.method, 'POST');
            sentAuth = req.headers['Authorization'];
            return _json(200, {'token': 'fresh', 'expires_in': 2592000});
          }));
      expect(sentAuth, 'Bearer old');
      expect(store.data['server.token'], 'fresh');
      expect(store.data['server.token.at'], '${now.millisecondsSinceEpoch}');
      expect(s.api.token, 'fresh');
    });

    test('a token from earlier today is left alone', () async {
      final now = DateTime(2026, 12, 6, 12);
      final store = _Mem()
        ..data['server.token.at'] =
            '${now.subtract(const Duration(hours: 3)).millisecondsSinceEpoch}';
      final s = Session(store: store)..debugSignedIn('https://x.example.com', 't');
      var requests = 0;
      await http.runWithClient(() => s.refreshIfStale(now: now),
          () => MockClient((_) async {
                requests++;
                return _json(200, {'token': 'x'});
              }));
      expect(requests, 0);
    });

    test('offline: nothing changes, nothing is thrown, and it is not '
        'retried on every resume', () async {
      final now = DateTime(2026, 12, 6, 12);
      final store = _Mem();
      final s = Session(store: store)..debugSignedIn('https://x.example.com', 't');
      var requests = 0;
      Future<void> attempt(DateTime at) => http.runWithClient(
          () => s.refreshIfStale(now: at),
          () => MockClient((_) async {
                requests++;
                throw const SocketException('offline');
              }));
      await attempt(now);
      await attempt(now.add(const Duration(minutes: 5)));
      expect(requests, 1);
      expect(s.signedIn, isTrue);
      expect(s.api.token, 't');
      await attempt(now.add(const Duration(hours: 2)));
      expect(requests, 2);
    });

    test('an older server without /refresh (404) is ignored', () async {
      final s = Session(store: _Mem())..debugSignedIn('https://x.example.com', 't');
      await http.runWithClient(() => s.refreshIfStale(),
          () => MockClient((_) async => _json(404, {'detail': 'Not Found'})));
      expect(s.signedIn, isTrue);
      expect(s.api.token, 't');
    });

    test('tokenNeedsRefresh', () {
      final now = DateTime(2026, 12, 6);
      expect(tokenNeedsRefresh(null, now), isTrue);
      expect(tokenNeedsRefresh(now.subtract(const Duration(hours: 23)), now), isFalse);
      expect(tokenNeedsRefresh(now.subtract(const Duration(days: 1)), now), isTrue);
      expect(tokenNeedsRefresh(now.add(const Duration(days: 3)), now), isTrue,
          reason: 'a clock that went backwards');
    });
  });
}
