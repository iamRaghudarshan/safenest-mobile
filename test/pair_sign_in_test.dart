// Signing in by QR code (Session.signInWithPairCode) and the two new screens.
//
// The QR code carries a one-time sign-in. These tests pin WHERE that code is
// allowed to go: the web address first, the home Wi-Fi address only when the
// web address cannot be reached, never to something that is not a SafeNest,
// and never a second try after the computer has refused it.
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
import 'package:safenest/pairing.dart';
import 'package:safenest/screens/pair_scan_screen.dart';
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

const kWeb = 'https://photos.example.com';
const kLan = 'http://192.168.1.5:8080';
const kCode = 'Zx9_kQ-3vT0bN8mLp2Ys7aWc4Hd1Ef6G';
const kRefused = 'That code has expired. Show a new one on your computer and scan it again.';

http.Response _json(int status, Object body) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

enum _Host { safenest, offline, stranger, refuses }

/// The computer's two addresses behind one mock.
class _Net {
  _Net({this.web = _Host.safenest, this.lan = _Host.safenest});

  _Host web;
  _Host lan;
  final webPaths = <String>[];
  final lanPaths = <String>[];
  final redeemed = <Map<String, dynamic>>[];

  MockClient client() => MockClient((req) async {
        final origin = '${req.url.scheme}://${req.url.authority}';
        final path = req.url.path;
        final _Host host;
        if (origin == kWeb) {
          webPaths.add(path);
          host = web;
        } else if (origin == kLan) {
          lanPaths.add(path);
          host = lan;
        } else {
          throw StateError('unexpected host $origin');
        }
        switch (host) {
          case _Host.offline:
            throw const SocketException('Network is unreachable');
          case _Host.stranger:
            // Somebody else's website: answers, but is not a SafeNest.
            return _json(200, {'ok': true});
          case _Host.refuses:
          case _Host.safenest:
            break;
        }
        if (path == '/api/health') return _json(200, {'ok': true, 'service': 'finmate-api'});
        if (path == '/api/auth/pair/redeem') {
          redeemed.add({'at': origin, ...jsonDecode(req.body) as Map<String, dynamic>});
          if (host == _Host.refuses) return _json(401, {'detail': kRefused});
          return _json(200, {
            'token': 'token-from-${origin == kWeb ? 'web' : 'lan'}',
            'user': {'id': 1, 'email': 'asha@example.in'},
            'modules': <String>[],
          });
        }
        if (path == '/api/auth/me') {
          return _json(200, {'user': {'id': 1, 'email': 'asha@example.in', 'name': 'Asha'}});
        }
        return _json(404, {'detail': 'Not Found'});
      });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('where the one-time code goes', () {
    late _Net net;
    late Session s;
    Future<T> on<T>(Future<T> Function() f) => http.runWithClient(f, net.client);

    setUp(() {
      s = Session(store: _Mem(), netKind: () async => NetKind.local);
    });

    test('both addresses: signed in over the web address, Wi-Fi never contacted', () async {
      net = _Net();
      await on(() => s.signInWithPairCode(const PairPayload(code: kCode, lan: kLan, public: kWeb),
          device: 'Android phone'));
      expect(s.signedIn, isTrue);
      expect(s.baseUrl, kWeb);
      expect(s.api.token, 'token-from-web');
      expect(s.user?['email'], 'asha@example.in');
      expect(net.redeemed, hasLength(1));
      expect(net.redeemed.single, {'at': kWeb, 'code': kCode, 'device': 'Android phone'});
      expect(net.lanPaths, isEmpty);
    });

    test('checks it is a SafeNest BEFORE sending the code', () async {
      net = _Net();
      await on(() => s.signInWithPairCode(const PairPayload(code: kCode, public: kWeb)));
      expect(net.webPaths.take(2), ['/api/health', '/api/auth/pair/redeem']);
    });

    test('web address unreachable: falls back to home Wi-Fi', () async {
      net = _Net(web: _Host.offline);
      await on(() => s.signInWithPairCode(const PairPayload(code: kCode, lan: kLan, public: kWeb)));
      expect(s.baseUrl, kLan);
      expect(s.api.token, 'token-from-lan');
      expect(net.redeemed.single['at'], kLan);
    });

    test('a web address that is not a SafeNest never receives the code', () async {
      net = _Net(web: _Host.stranger);
      await on(() => s.signInWithPairCode(const PairPayload(code: kCode, lan: kLan, public: kWeb)));
      expect(net.webPaths, ['/api/health']);
      expect(net.redeemed.single['at'], kLan);
    });

    test('a refused code is final: no second try at the other address', () async {
      net = _Net(web: _Host.refuses);
      await expectLater(
        on(() => s.signInWithPairCode(const PairPayload(code: kCode, lan: kLan, public: kWeb))),
        throwsA(isA<ApiError>()
            .having((e) => e.status, 'status', 401)
            .having((e) => e.message, 'message', kRefused)),
      );
      expect(net.lanPaths, isEmpty);
      expect(s.signedIn, isFalse);
    });

    test('nothing reachable: says to check the computer and the network', () async {
      net = _Net(web: _Host.offline, lan: _Host.offline);
      await expectLater(
        on(() => s.signInWithPairCode(const PairPayload(code: kCode, lan: kLan, public: kWeb))),
        throwsA(isA<ApiError>()
            .having((e) => e.offline, 'offline', isTrue)
            .having((e) => e.message, 'message', contains('Could not reach your computer'))),
      );
      expect(net.redeemed, isEmpty);
      expect(s.signedIn, isFalse);
    });

    test('only a stranger answered: says so instead of "unreachable"', () async {
      net = _Net(web: _Host.stranger);
      await expectLater(
        on(() => s.signInWithPairCode(const PairPayload(code: kCode, public: kWeb))),
        throwsA(isA<ApiError>().having((e) => e.message, 'message', contains('not a SafeNest'))),
      );
      expect(net.redeemed, isEmpty);
    });

    test('home Wi-Fi only code', () async {
      net = _Net();
      await on(() => s.signInWithPairCode(const PairPayload(code: kCode, lan: kLan)));
      expect(s.baseUrl, kLan);
      expect(net.webPaths, isEmpty);
    });

    test('the address is remembered for typing later', () async {
      net = _Net();
      await on(() => s.signInWithPairCode(const PairPayload(code: kCode, lan: kLan, public: kWeb)));
      expect(await Session.knownAddresses(), contains(kWeb));
    });
  });

  group('screens', () {
    Widget wrap(Widget child, {Brightness b = Brightness.light}) =>
        ChangeNotifierProvider<Session>.value(
          value: Session(store: _Mem(), netKind: () async => NetKind.local),
          child: MaterialApp(theme: buildTheme(const Brand(), b), home: child),
        );

    testWidgets('sign-in leads with Scan QR code and says where the code is', (t) async {
      await t.pumpWidget(wrap(const SignInScreen(brand: Brand())));
      await t.pump();
      expect(find.text('Scan QR code'), findsOneWidget);
      expect(find.textContaining('Connect my phone', findRichText: true), findsOneWidget);
      expect(find.text('Find my computer on this Wi-Fi'), findsOneWidget);
      expect(find.text('or sign in by hand'), findsOneWidget);
      expect(find.text('Sign in'), findsOneWidget);
    });

    testWidgets('the help sheet points to the QR code first', (t) async {
      await t.pumpWidget(wrap(const SignInScreen(brand: Brand())));
      await t.pump();
      await t.ensureVisible(find.text('What address do I use?'));
      await t.tap(find.text('What address do I use?'));
      await t.pumpAndSettle();
      expect(find.textContaining('Easiest: on the computer, click Connect my phone'), findsOneWidget);
      expect(find.textContaining('Profile → Connect devices → Web address'), findsOneWidget);
    });

    for (final b in Brightness.values) {
      testWidgets('connected screen, both addresses ($b)', (t) async {
        await t.pumpWidget(wrap(
            const PairedScreen(
                brand: Brand(),
                pair: PairPayload(code: kCode, lan: kLan, public: kWeb),
                email: 'asha@example.in'),
            b: b));
        expect(find.text('You’re connected'), findsOneWidget);
        expect(find.text('asha@example.in', findRichText: true), findsNothing,
            reason: 'the email is part of a sentence, not a bare label');
        expect(find.textContaining('asha@example.in', findRichText: true), findsOneWidget);
        expect(find.text('At home, on Wi-Fi'), findsOneWidget);
        expect(find.text('192.168.1.5:8080'), findsOneWidget);
        expect(find.text('Away from home'), findsOneWidget);
        expect(find.text('photos.example.com'), findsOneWidget);
        expect(find.textContaining('picks whichever one works'), findsOneWidget);
        expect(find.text('Open SafeNest'), findsOneWidget);
      });
    }

    testWidgets('connected screen, home Wi-Fi only, says how to add the rest', (t) async {
      await t.pumpWidget(wrap(const PairedScreen(
          brand: Brand(), pair: PairPayload(code: kCode, lan: kLan), email: '')));
      expect(find.text('At home, on Wi-Fi'), findsOneWidget);
      expect(find.text('Away from home'), findsNothing);
      expect(find.textContaining('same Wi-Fi as your computer'), findsOneWidget);
      expect(find.textContaining('Signed in as', findRichText: true), findsNothing);
    });

    testWidgets('connected screen, web address only', (t) async {
      await t.pumpWidget(wrap(const PairedScreen(
          brand: Brand(), pair: PairPayload(code: kCode, public: kWeb), email: 'a@b.in')));
      expect(find.text('At home, on Wi-Fi'), findsNothing);
      expect(find.text('Away from home'), findsOneWidget);
      expect(find.textContaining('over the internet, wherever you are'), findsOneWidget);
    });

    testWidgets('Open SafeNest goes back to the first screen', (t) async {
      final key = GlobalKey<NavigatorState>();
      await t.pumpWidget(ChangeNotifierProvider<Session>.value(
        value: Session(store: _Mem(), netKind: () async => NetKind.local),
        child: MaterialApp(
          navigatorKey: key,
          theme: buildTheme(const Brand(), Brightness.light),
          home: const Scaffold(body: Text('home screen')),
        ),
      ));
      key.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('scanner'))));
      key.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => const PairedScreen(
              brand: Brand(), pair: PairPayload(code: kCode, lan: kLan, public: kWeb), email: 'a@b.in')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Open SafeNest'));
      await t.tap(find.text('Open SafeNest'));
      await t.pumpAndSettle();
      expect(find.text('home screen'), findsOneWidget);
      expect(find.text('scanner'), findsNothing);
    });
  });
}
