// Signed-in devices on the phone: naming this phone to the computer, being
// told it was removed, ending the session on sign-out, and the list screen
// (backend signins.py is the other half).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:safenest/api.dart';
import 'package:safenest/connect_route.dart';
import 'package:safenest/device_name.dart';
import 'package:safenest/pairing.dart';
import 'package:safenest/screens/devices_screen.dart';
import 'package:safenest/screens/sign_in_screen.dart';
import 'package:safenest/session.dart';
import 'package:safenest/theme.dart';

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

/// The server's own sentence (backend signins.py REMOVED).
const kRemoved =
    'This device was removed from your signed-in devices. Sign in again to use it.';

/// The User-Agent pattern backend signins.py reads, copied from there.
final _serverPattern = RegExp(
    r'^SafeNest/([0-9A-Za-z.+_-]{1,24})\s*\(([^;()]{1,40});\s*([^()]{1,80})\)');

/// The computer's /api/signins, in memory.
class _Server {
  final calls = <(String, String, String?)>[];
  bool old = false;
  final devices = <Map<String, dynamic>>[
    {
      'id': 3, 'name': 'Pixel 7', 'kind': 'phone', 'system': 'Android 14',
      'app': '2.0.15', 'via': 'qr', 'how': 'Connected by QR code',
      'since': '22 Dec 2026', 'seen': 'Active now', 'active': true,
      'network': 'Home Wi-Fi', 'ip': '192.168.1.20', 'current': true,
    },
    {
      'id': 12, 'name': 'Chrome on Windows', 'kind': 'computer', 'system': '',
      'app': '', 'via': 'password', 'how': 'Signed in with password',
      'since': '20 Dec 2026', 'seen': 'Last used 2 hours ago', 'active': false,
      'network': 'On this computer', 'ip': '127.0.0.1', 'current': false,
    },
    {
      'id': 14, 'name': 'iPhone 13', 'kind': 'phone', 'system': 'iOS 18.1',
      'app': '2.0.15', 'via': 'qr', 'how': 'Connected by QR code',
      'since': '21 Dec 2026', 'seen': 'Last used yesterday', 'active': false,
      'network': 'Over the internet', 'ip': '203.0.113.9', 'current': false,
    },
  ];

  Object? answer(String method, String path, String? token) {
    calls.add((method, path, token));
    if (old) throw ApiError(404, 'Not Found');
    if (method == 'GET' && path == '/api/signins') {
      return {
        'devices': devices,
        'others': devices.where((d) => d['current'] != true).length,
        'alerts': true,
        'can_email': true,
      };
    }
    if (method == 'DELETE' && path.startsWith('/api/signins/')) {
      final id = int.parse(path.split('/').last);
      final d = devices.firstWhere((d) => d['id'] == id);
      devices.remove(d);
      return {'ok': true, 'name': d['name']};
    }
    if (method == 'POST' && path == '/api/signins/sign-out-others') {
      final n = devices.where((d) => d['current'] != true).length;
      devices.removeWhere((d) => d['current'] != true);
      return {'ok': true, 'signed_out': n, 'token': 'fresh'};
    }
    throw ApiError(404, 'Not Found');
  }
}

class _FakeApi extends Api {
  _FakeApi(Api real, this.server)
      : super(baseUrl: real.baseUrl, token: real.token, onUnauthorized: real.onUnauthorized);
  final _Server server;

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async =>
      server.answer('GET', path, token);

  @override
  Future<dynamic> post(String path, [Object? body]) async =>
      server.answer('POST', path, token);

  @override
  Future<dynamic> delete(String path) async => server.answer('DELETE', path, token);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Api.userAgent = '';
    lastSessionRefusal = null;
  });

  group('what this phone calls itself', () {
    test('the User-Agent is the shape the server reads', () {
      final ua = userAgentFor(version: '2.0.15', system: 'Android 14', model: 'Pixel 7');
      expect(ua, 'SafeNest/2.0.15 (Android 14; Pixel 7)');
      final m = _serverPattern.firstMatch(ua)!;
      expect([m[1], m[2], m[3]], ['2.0.15', 'Android 14', 'Pixel 7']);
      expect(userAgentFor(version: '2.0.15', system: 'iOS 18.1', model: 'iPhone 13'),
          'SafeNest/2.0.15 (iOS 18.1; iPhone 13)');
    });

    test('brackets and semicolons in a name cannot break the pattern', () {
      final ua = userAgentFor(
          version: '2.0.15', system: 'Android (14); beta', model: 'Pixel (7); Pro');
      expect(_serverPattern.hasMatch(ua), isTrue, reason: ua);
      expect(ua, 'SafeNest/2.0.15 (Android 14 beta; Pixel 7 Pro)');
    });

    test('nothing to say: no agent, so the pairing label is used', () {
      expect(userAgentFor(version: '', system: 'Android 14', model: 'Pixel 7'), '');
      expect(userAgentFor(version: '2.0.15', system: '', model: 'Pixel 7'), '');
      expect(userAgentFor(version: '2.0.15', system: 'Android 14', model: ''), '');
    });

    test('labels are printable ASCII, single-spaced and short', () {
      expect(cleanLabel('Asha’s  Galaxy\n', 60), "Asha's Galaxy");
      expect(cleanLabel('राघु का फ़ोन', 60), '', reason: 'nothing sendable in a header');
      expect(cleanLabel('Redmi\tNote\u0000 10', 60), 'Redmi Note 10');
      expect(cleanLabel('x' * 100, 60), hasLength(60));
    });

    test('an Android phone by the name its owner knows', () {
      expect(androidModel(name: 'Redmi Note 10 Pro', manufacturer: 'Xiaomi', model: 'M2101K6I'),
          'Redmi Note 10 Pro');
      expect(androidModel(name: '', manufacturer: 'samsung', model: 'SM-G991B'),
          'Samsung SM-G991B');
      expect(androidModel(name: '', manufacturer: 'OnePlus', model: 'OnePlus 9'), 'OnePlus 9');
      expect(androidModel(name: '', manufacturer: '', model: 'Pixel 7'), 'Pixel 7');
      expect(androidModel(name: 'राघु', manufacturer: 'Google', model: 'Pixel 7'),
          'Google Pixel 7', reason: 'a name with nothing sendable falls back');
    });

    test('every request carries it once set', () async {
      Api.userAgent = 'SafeNest/2.0.15 (Android 14; Pixel 7)';
      final seen = <String?>[];
      await http.runWithClient(() async {
        final api = Api(baseUrl: 'https://x.example.com', token: 't');
        await api.get('/api/auth/me');
        await api.post('/api/notes', {'a': 1});
        await api.download('/api/documents/1/file');
      }, () => MockClient((req) async {
            seen.add(req.headers['User-Agent']);
            expect(req.headers['Authorization'], 'Bearer t');
            return _json(200, {'ok': true});
          }));
      expect(seen, List.filled(3, 'SafeNest/2.0.15 (Android 14; Pixel 7)'));
    });
  });

  group('reading why a session was refused', () {
    test('the sentence, whatever shape the body came in', () {
      expect(refusalDetail({'detail': kRemoved}), kRemoved);
      expect(refusalDetail(jsonEncode({'detail': kRemoved})), kRemoved);
      expect(refusalDetail(utf8.encode(jsonEncode({'detail': kRemoved}))), kRemoved);
      expect(refusalDetail('<html>gateway</html>'), isNull);
      expect(refusalDetail(''), isNull);
      expect(refusalDetail(null), isNull);
      expect(refusalDetail({'detail': [{'msg': 'x'}]}), isNull);
    });

    test('removed, as against ran out', () {
      expect(refusalMeansRemoved(kRemoved), isTrue);
      expect(refusalMeansRemoved('Could not validate credentials'), isFalse);
      expect(refusalMeansRemoved(null), isFalse);
    });

    test('the refusal names the token that was refused', () async {
      await http.runWithClient(() async {
        final api = Api(baseUrl: 'https://x.example.com', token: 'gone', onUnauthorized: () {});
        await expectLater(api.get('/api/expenses'), throwsA(isA<ApiError>()));
      }, () => MockClient((_) async => _json(401, {'detail': kRemoved})));
      expect(lastSessionRefusal?.token, 'gone');
      expect(lastSessionRefusal?.detail, kRemoved);
    });

    test('a streamed download reads it too', () async {
      String? refused;
      await http.runWithClient(() async {
        final api = Api(
            baseUrl: 'https://x.example.com',
            token: 't',
            onUnauthorized: () => refused = lastSessionRefusal?.detail);
        final out = File('${Directory.systemTemp.createTempSync('sd').path}/f.bin');
        await expectLater(api.downloadToFile('/api/documents/1/file', out),
            throwsA(isA<ApiError>()));
      }, () => MockClient((_) async => _json(401, {'detail': kRemoved})));
      expect(refused, kRemoved);
    });
  });

  group('Session', () {
    test('removed on another device: signed out, and the sign-in screen is told', () async {
      final store = _Mem()..data['server.token'] = 'mine';
      final s = Session(store: store)..debugSignedIn('https://x.example.com', 'mine');
      final paths = <String>[];
      await http.runWithClient(() async {
        await s.api.get('/api/expenses').catchError((_) => null);
        await s.signOut(); // joins the one the refusal started
      }, () => MockClient((req) async {
            paths.add(req.url.path);
            return _json(401, {'detail': kRemoved});
          }));
      expect(s.signedIn, isFalse);
      expect(s.removedFromDevices, isTrue);
      expect(s.takeSignOutNotice(), isNull,
          reason: 'the sign-in screen explains a removal itself');
      expect(paths, isNot(contains('/api/auth/logout')),
          reason: 'the server has just refused this session');
      expect(store.data.containsKey('server.token'), isFalse);
    });

    test('a session that ran out is still a passing message', () async {
      final s = Session(store: _Mem())..debugSignedIn('https://x.example.com', 't');
      await http.runWithClient(() async {
        await s.api.get('/api/expenses').catchError((_) => null);
        await s.signOut();
      }, () => MockClient((_) async => _json(401, {'detail': 'Could not validate credentials'})));
      expect(s.signedIn, isFalse);
      expect(s.removedFromDevices, isFalse);
      expect(s.takeSignOutNotice(), contains('session has ended'));
    });

    test('signing out ends the session on the computer', () async {
      final s = Session(store: _Mem())..debugSignedIn('https://x.example.com', 'mine');
      final sent = <(String, String, String?)>[];
      await http.runWithClient(() => s.signOut(), () => MockClient((req) async {
            sent.add((req.method, req.url.path, req.headers['Authorization']));
            return _json(200, {'ok': true});
          }));
      expect(sent, contains(('POST', '/api/auth/logout', 'Bearer mine')));
      expect(s.signedIn, isFalse);
    });

    test('signing out works with the computer switched off', () async {
      final s = Session(store: _Mem())..debugSignedIn('https://x.example.com', 'mine');
      await http.runWithClient(() => s.signOut(),
          () => MockClient((_) async => throw const SocketException('offline')));
      expect(s.signedIn, isFalse);
    });

    test('a refusal of a token already replaced does not sign out', () async {
      final s = Session(store: _Mem())..debugSignedIn('https://x.example.com', 'old');
      final before = s.api; // a request that left before the swap
      await s.adoptToken('new');
      await http.runWithClient(() async {
        await expectLater(before.get('/api/gallery/upload'), throwsA(isA<ApiError>()));
      }, () => MockClient((_) async => _json(401, {'detail': 'Could not validate credentials'})));
      expect(s.signedIn, isTrue);
      expect(s.api.token, 'new');

      // The new token refused too: that one is real.
      await http.runWithClient(() async {
        await s.api.get('/api/expenses').catchError((_) => null);
        await s.signOut();
      }, () => MockClient((_) async => _json(401, {'detail': kRemoved})));
      expect(s.signedIn, isFalse);
      expect(s.removedFromDevices, isTrue);
    });

    test('the next sign-in clears the removed notice', () async {
      final s = Session(store: _Mem(), netKind: () async => NetKind.local)
        ..debugSignedIn('https://x.example.com', 'mine');
      await http.runWithClient(() async {
        await s.api.get('/api/expenses').catchError((_) => null);
        await s.signOut();
      }, () => MockClient((_) async => _json(401, {'detail': kRemoved})));
      expect(s.removedFromDevices, isTrue);

      await http.runWithClient(
          () => s.signInWithPairCode(
              const PairPayload(code: 'Zx9_kQ-3vT0bN8mLp2Ys7aWc4Hd1Ef6G', public: 'https://x.example.com'),
              device: 'Pixel 7'),
          () => MockClient((req) async {
                switch (req.url.path) {
                  case '/api/health':
                    return _json(200, {'ok': true, 'service': 'finmate-api'});
                  case '/api/auth/pair/redeem':
                    return _json(200, {'token': 'back', 'user': {'id': 1}});
                  case '/api/auth/me':
                    return _json(200, {'user': {'id': 1, 'email': 'asha@example.in'}});
                }
                return _json(404, {'detail': 'Not Found'});
              }));
      expect(s.signedIn, isTrue);
      expect(s.removedFromDevices, isFalse);
    });
  });

  group('screens', () {
    Future<(Session, _Server)> open(WidgetTester t, {bool old = false}) async {
      final server = _Server()..old = old;
      final s = Session(store: _Mem(), wrapApi: (real) => _FakeApi(real, server))
        ..debugSignedIn('http://home.test', 'old');
      await t.pumpWidget(ChangeNotifierProvider<Session>.value(
        value: s,
        child: MaterialApp(
          theme: buildTheme(const Brand(), Brightness.light),
          home: const DevicesScreen(appName: 'SafeNest'),
        ),
      ));
      await t.pumpAndSettle();
      return (s, server);
    }

    Finder inRow(int id, Finder f) =>
        find.descendant(of: find.byKey(ValueKey('device-$id')), matching: f);

    testWidgets('lists every device, this phone first and badged', (t) async {
      await open(t);
      expect(find.text('3 devices'), findsOneWidget);
      expect(find.textContaining('Everything signed in to your SafeNest'), findsOneWidget);
      expect(inRow(3, find.text('This phone')), findsOneWidget);
      expect(inRow(3, find.text('Remove')), findsNothing, reason: 'not this phone');
      expect(inRow(12, find.text('Remove')), findsOneWidget);
      expect(inRow(14, find.text('Remove')), findsOneWidget);
      expect(inRow(3, find.text('Connected by QR code · 22 Dec 2026 · Android 14 · App 2.0.15')),
          findsOneWidget);
      expect(inRow(12, find.text('Last used 2 hours ago · On this computer')), findsOneWidget);
      expect(find.text('Sign out all other devices (2)'), findsOneWidget);
      expect(find.textContaining('Connect my phone', findRichText: true), findsOneWidget);
    });

    testWidgets('Remove asks first, then signs that one out', (t) async {
      final (_, server) = await open(t);
      await t.tap(inRow(12, find.text('Remove')));
      await t.pumpAndSettle();
      expect(find.text('Remove Chrome on Windows?'), findsOneWidget);
      expect(find.textContaining('sign in on it with your password'), findsOneWidget);
      expect(find.text('Last used 2 hours ago · On this computer'), findsNWidgets(2),
          reason: 'the dialog says which one it is');

      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(server.calls.where((c) => c.$1 == 'DELETE'), isEmpty);

      await t.tap(inRow(14, find.text('Remove')));
      await t.pumpAndSettle();
      expect(find.textContaining('scan the QR code on your computer'), findsOneWidget);
      await t.tap(find.widgetWithText(FilledButton, 'Remove'));
      await t.pumpAndSettle();
      expect(server.calls, contains(('DELETE', '/api/signins/14', 'old')));
      expect(find.text('iPhone 13 is signed out'), findsOneWidget);
      expect(find.byKey(const ValueKey('device-14')), findsNothing);
      expect(find.text('Sign out all other devices (1)'), findsOneWidget);
    });

    testWidgets('sign out all others keeps this phone, on its new token', (t) async {
      final (s, server) = await open(t);
      await t.tap(find.byKey(const Key('sign-out-others')));
      await t.pumpAndSettle();
      expect(find.text('Sign out all other devices?'), findsOneWidget);
      expect(find.textContaining('All 2 other devices are signed out'), findsOneWidget);
      await t.tap(find.widgetWithText(FilledButton, 'Sign out 2 devices'));
      await t.pumpAndSettle();
      expect(s.signedIn, isTrue);
      expect(s.api.token, 'fresh');
      expect(server.calls.last, ('GET', '/api/signins', 'fresh'),
          reason: 'the list is read again with the new token');
      expect(find.text('2 devices signed out'), findsOneWidget);
      expect(find.text('1 device'), findsOneWidget);
      expect(find.byKey(const Key('sign-out-others')), findsNothing);
    });

    testWidgets('a small phone with large text still fits', (t) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      t.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      final server = _Server();
      server.devices[1]['name'] = 'Samsung Internet on Android tablet';
      server.devices[1]['seen'] = 'Last used on 22 Nov 2026';
      final s = Session(store: _Mem(), wrapApi: (real) => _FakeApi(real, server))
        ..debugSignedIn('http://home.test', 'old');
      await t.pumpWidget(ChangeNotifierProvider<Session>.value(
        value: s,
        child: MaterialApp(
          theme: buildTheme(const Brand(), Brightness.light),
          home: const DevicesScreen(appName: 'SafeNest'),
        ),
      ));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.tap(inRow(12, find.text('Remove')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: 'the confirm dialog too');
    });

    testWidgets('an older SafeNest says to update it', (t) async {
      await open(t, old: true);
      expect(find.textContaining('Update SafeNest on your computer'), findsOneWidget);
    });

    testWidgets('the sign-in screen says this phone was removed', (t) async {
      final s = Session(store: _Mem(), netKind: () async => NetKind.local)
        ..debugSignedIn('https://x.example.com', 'mine');
      await t.runAsync(() => http.runWithClient(() async {
            await s.api.get('/api/expenses').catchError((_) => null);
            await s.signOut();
          }, () => MockClient((_) async => _json(401, {'detail': kRemoved}))));
      expect(s.removedFromDevices, isTrue);

      await t.pumpWidget(ChangeNotifierProvider<Session>.value(
        value: s,
        child: MaterialApp(
          theme: buildTheme(const Brand(), Brightness.light),
          home: const SignInScreen(brand: Brand()),
        ),
      ));
      await t.pump();
      expect(find.byKey(const Key('removed-notice')), findsOneWidget);
      expect(find.text('This phone was removed'), findsOneWidget);
      expect(find.textContaining('connect it with the QR code'), findsOneWidget);
      expect(find.text('Scan QR code'), findsOneWidget);
    });

    testWidgets('and says nothing of the kind on an ordinary sign-in', (t) async {
      await t.pumpWidget(ChangeNotifierProvider<Session>.value(
        value: Session(store: _Mem(), netKind: () async => NetKind.local),
        child: MaterialApp(
          theme: buildTheme(const Brand(), Brightness.light),
          home: const SignInScreen(brand: Brand()),
        ),
      ));
      await t.pump();
      expect(find.byKey(const Key('removed-notice')), findsNothing);
    });
  });
}
