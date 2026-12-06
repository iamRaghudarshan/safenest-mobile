// Two-step sign-in on the phone: the code screen's methods (authenticator,
// emailed code, recovery code) and the Profile → Two-step sign-in settings.
//
// A fake Api stands in for the server through Session(wrapApi:), so the real
// Session paths run — the token really is adopted and stored — while every
// answer follows backend/app/routers/auth.py. The fake also replays Api's own
// 401 rule (unauthorisedMeansSignedOut), so "a wrong code does not sign you
// out" is tested against the real exclusion list, not assumed.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:safenest/api.dart';
import 'package:safenest/screens/two_factor_screen.dart';
import 'package:safenest/screens/two_step_settings_screen.dart';
import 'package:safenest/session.dart';
import 'package:safenest/theme.dart';

final _mem = <String, String>{};

void _mockSecureStorage() {
  _mem.clear();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async {
    final args = Map<String, dynamic>.from(call.arguments as Map? ?? {});
    final key = args['key'] as String?;
    switch (call.method) {
      case 'read':
        return _mem[key];
      case 'write':
        if (args['value'] != null) _mem[key!] = args['value'] as String;
        return null;
      case 'delete':
        _mem.remove(key);
        return null;
      case 'readAll':
        return Map<String, String>.from(_mem);
      case 'deleteAll':
        _mem.clear();
        return null;
      case 'containsKey':
        return _mem.containsKey(key);
    }
    return null;
  });
}

typedef _Handler = Object? Function(Map<String, dynamic> body);

/// One fake server shared by every Api the session makes.
class _Server {
  final calls = <(String, Map<String, dynamic>)>[];
  final routes = <String, _Handler>{};

  Object? answer(String path, Object? body) {
    final b = body is Map ? Map<String, dynamic>.from(body) : <String, dynamic>{};
    calls.add((path, b));
    final h = routes[path];
    if (h == null) throw ApiError(404, 'Not Found');
    return h(b);
  }
}

class _FakeApi extends Api {
  _FakeApi(this.server, Api real)
      : super(
          baseUrl: real.baseUrl,
          token: real.token,
          onUnauthorized: real.onUnauthorized,
        );

  final _Server server;

  Future<dynamic> _run(String path, Object? body) async {
    try {
      return server.answer(path, body);
    } on ApiError catch (e) {
      // Api._noteStatus, replayed.
      if (e.status == 401 && token != null && unauthorisedMeansSignedOut(path)) {
        onUnauthorized?.call();
      }
      rethrow;
    }
  }

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) =>
      _run(path, null);

  @override
  Future<dynamic> post(String path, [Object? body]) => _run(path, body);
}

Session _session(_Server server, {bool signedIn = false}) {
  final s = Session(wrapApi: (real) => _FakeApi(server, real));
  if (signedIn) s.debugSignedIn('http://home.test', 'old-token');
  return s;
}

Widget _app(Session s, Widget home) => ChangeNotifierProvider<Session>.value(
      value: s,
      child: MaterialApp(
        theme: buildTheme(const Brand(), Brightness.light),
        home: home,
      ),
    );

TwoFactorRequired _pending(List<String> methods, {String? hint}) =>
    TwoFactorRequired(
      url: 'http://home.test',
      challenge: 'ch-1',
      methods: methods,
      emailHint: hint,
    );

void main() {
  setUp(() {
    _mockSecureStorage();
    SharedPreferences.setMockInitialValues({});
  });

  test('the sign-in code endpoints never count as a dead session', () {
    expect(unauthorisedMeansSignedOut('/api/auth/login/2fa'), isFalse);
    expect(unauthorisedMeansSignedOut('/api/auth/login/2fa/email'), isFalse);
    expect(unauthorisedMeansSignedOut('/api/auth/2fa'), isTrue);
  });

  group('code screen', () {
    testWidgets('offers the methods in the server\'s order and switches',
        (tester) async {
      final server = _Server();
      await tester.pumpWidget(_app(
          _session(server),
          TwoFactorScreen(
              brand: const Brand(), pending: _pending(['totp', 'recovery']))));
      await tester.pumpAndSettle();

      expect(find.text('Enter your code'), findsOneWidget);
      expect(find.text('Authenticator app'), findsOneWidget);
      expect(find.text('Recovery code'), findsOneWidget);
      expect(find.text('Email me a code'), findsNothing);

      await tester.tap(find.text('Recovery code'));
      await tester.pumpAndSettle();
      expect(find.text('Use a recovery code'), findsOneWidget);
      final field = tester.widget<TextField>(find.byKey(const ValueKey('2fa-code')));
      expect(field.keyboardType, TextInputType.text);
      // Nothing was sent just by switching.
      expect(server.calls, isEmpty);
    });

    testWidgets('email first sends at once and counts down to resend',
        (tester) async {
      final server = _Server()
        ..routes['/api/auth/login/2fa/email'] = (_) {
          return {
              'sent': true,
              'email_hint': 'r•••@mail.test',
              'expires_in': 600,
              'resend_in': 60,
            };
        };
      await tester.pumpWidget(_app(
          _session(server),
          TwoFactorScreen(
              brand: const Brand(),
              pending: _pending(['email', 'recovery'], hint: 'r•••@mail.test'))));
      await tester.pump();
      await tester.pump();

      expect(server.calls.single.$1, '/api/auth/login/2fa/email');
      expect(server.calls.single.$2['challenge'], 'ch-1');
      expect(find.textContaining('We sent a 6-digit code to r•••@mail.test'),
          findsOneWidget);
      expect(find.text('Resend in 60s'), findsOneWidget);
      final field = tester.widget<TextField>(find.byKey(const ValueKey('2fa-code')));
      expect(field.autofillHints, contains(AutofillHints.oneTimeCode));
      expect(field.keyboardType, TextInputType.number);

      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Resend in 59s'), findsOneWidget);
      await tester.pump(const Duration(seconds: 60));
      expect(find.text('Resend code'), findsOneWidget);

      await tester.tap(find.text('Resend code'));
      await tester.pump();
      expect(server.calls.length, 2);
      expect(find.text('Resend in 60s'), findsOneWidget);
    });

    testWidgets('a rate-limited send shows the server\'s sentence',
        (tester) async {
      final server = _Server()
        ..routes['/api/auth/login/2fa/email'] = (_) =>
            throw ApiError(429, 'Too many codes. Try again in 1 minute.');
      await tester.pumpWidget(_app(
          _session(server),
          TwoFactorScreen(
              brand: const Brand(), pending: _pending(['email', 'recovery']))));
      await tester.pump();
      await tester.pump();
      expect(find.text('Too many codes. Try again in 1 minute.'), findsOneWidget);
    });

    testWidgets('the right code signs in and stores the token',
        (tester) async {
      final server = _Server()
        ..routes['/api/auth/login/2fa'] = (b) {
          return {
              'token': 'fresh-token',
              'user': {'name': 'R'},
              'modules': [],
            };
        }
        ..routes['/api/auth/me'] = (_) => {'user': {'name': 'R'}};
      final s = _session(server);
      var signedIn = false;
      await tester.pumpWidget(_app(
          s,
          TwoFactorScreen(
            brand: const Brand(),
            pending: _pending(['totp', 'recovery']),
            onSignedIn: () => signedIn = true,
          )));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('2fa-code')), '123456');
      // Not pumpAndSettle: on success the screen pops itself, and as `home`
      // here there is nothing to pop to, so its spinner keeps turning.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      final sent = server.calls.firstWhere((c) => c.$1 == '/api/auth/login/2fa');
      expect(sent.$2, {'challenge': 'ch-1', 'code': '123456', 'method': 'totp'});
      expect(signedIn, isTrue);
      expect(s.signedIn, isTrue);
      expect(s.api.token, 'fresh-token');
      expect(_mem.values, contains('fresh-token'));
    });

    testWidgets('a wrong code shows the error and signs nobody out',
        (tester) async {
      final server = _Server()
        ..routes['/api/auth/login/2fa'] = (_) =>
            throw ApiError(401, 'That code is not right. Try the next one.');
      final s = _session(server, signedIn: true);
      await tester.pumpWidget(_app(
          s,
          TwoFactorScreen(
              brand: const Brand(), pending: _pending(['totp', 'recovery']))));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('2fa-code')), '000000');
      await tester.pumpAndSettle();

      expect(find.text('That code is not right. Try the next one.'), findsOneWidget);
      expect(find.text('Enter your code'), findsOneWidget);
      expect(s.signedIn, isTrue);
      expect(s.api.token, 'old-token');
    });

    testWidgets('a recovery code is sent as one', (tester) async {
      final server = _Server()
        ..routes['/api/auth/login/2fa'] = (_) =>
            throw ApiError(423, 'Account locked. Try again in 15 min.');
      await tester.pumpWidget(_app(
          _session(server),
          TwoFactorScreen(
              brand: const Brand(), pending: _pending(['totp', 'recovery']))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Recovery code'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('2fa-code')), 'apple-otter-7');
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(server.calls.last.$2['method'], 'recovery');
      expect(find.text('Account locked. Try again in 15 min.'), findsOneWidget);
    });
  });

  group('settings', () {
    Map<String, dynamic> status({bool totp = false, bool email = false}) => {
          'enabled': totp,
          'totp': totp,
          'email': email,
          'email_available': true,
          'email_hint': 'r•••@mail.test',
          'any': totp || email,
          'recovery_left': (totp || email) ? 10 : 0,
          'since': null,
        };

    final codes = [for (var i = 0; i < 10; i++) 'code-$i'];

    testWidgets('turn on the authenticator app, see the codes, keep the session',
        (tester) async {
      var state = status();
      final server = _Server()
        ..routes['/api/auth/2fa'] = (_) {
          return state;
        }
        ..routes['/api/auth/2fa/setup'] = (_) {
          return {
              'secret': 'ABCDEFGHIJKLMNOP',
              'uri': 'otpauth://totp/SafeNest:r?secret=ABCDEFGHIJKLMNOP',
              'digits': 6,
              'period': 30,
            };
        }
        ..routes['/api/auth/2fa/enable'] = (b) {
          if (b['password'] != 'right') {
            throw ApiError(403, 'That password is not right.');
          }
          state = status(totp: true);
          return {'enabled': true, 'recovery_codes': codes, 'token': 'tok-2'};
        };
      final s = _session(server, signedIn: true);
      await tester.pumpWidget(_app(s, const TwoStepSettingsScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Off'), findsNWidgets(2));
      await tester.tap(find.byKey(const ValueKey('2fa-totp-row')));
      await tester.pumpAndSettle();
      expect(find.text('ABCD EFGH IJKL MNOP'), findsOneWidget);
      expect(find.text('Copy setup link'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('2fa-field-code')), '123456');
      await tester.enterText(
          find.byKey(const ValueKey('2fa-field-password')), 'wrong');
      await tester.tap(find.text('Turn on'));
      await tester.pumpAndSettle();
      expect(find.text('That password is not right.'), findsOneWidget);
      expect(s.signedIn, isTrue);

      await tester.enterText(
          find.byKey(const ValueKey('2fa-field-password')), 'right');
      await tester.tap(find.text('Turn on'));
      await tester.pumpAndSettle();

      final enable = server.calls.lastWhere((c) => c.$1 == '/api/auth/2fa/enable');
      expect(enable.$2['adopt_token'], true);
      expect(find.text('Save your recovery codes'), findsOneWidget);
      expect(find.textContaining('code-9'), findsOneWidget);
      expect(s.api.token, 'tok-2');

      await tester.tap(find.text('I saved them'));
      await tester.pumpAndSettle();
      expect(find.text('On'), findsOneWidget);
      expect(find.text('10 left'), findsOneWidget);
    });

    testWidgets('turn the authenticator app off with the password',
        (tester) async {
      var state = status(totp: true);
      final server = _Server()
        ..routes['/api/auth/2fa'] = (_) {
          return state;
        }
        ..routes['/api/auth/2fa/disable'] = (b) {
          state = status();
          return {'enabled': false, 'token': 'tok-3'};
        };
      final s = _session(server, signedIn: true);
      await tester.pumpWidget(_app(s, const TwoStepSettingsScreen()));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('2fa-totp-row')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('2fa-field-password')), 'right');
      await tester.tap(find.text('Turn off'));
      await tester.pumpAndSettle();

      final off = server.calls.lastWhere((c) => c.$1 == '/api/auth/2fa/disable');
      expect(off.$2, {'password': 'right', 'adopt_token': true});
      expect(s.api.token, 'tok-3');
      expect(find.text('On'), findsNothing);
    });

    testWidgets('turn on email codes: password, then the emailed code',
        (tester) async {
      var state = status();
      final server = _Server()
        ..routes['/api/auth/2fa'] = (_) {
          return state;
        }
        ..routes['/api/auth/2fa/email/start'] = (_) {
          return {
              'sent': true,
              'email_hint': 'r•••@mail.test',
              'expires_in': 600,
              'resend_in': 60,
            };
        }
        ..routes['/api/auth/2fa/email/enable'] = (b) {
          state = status(email: true);
          return {'email': true, 'recovery_codes': codes, 'token': 'tok-4'};
        };
      final s = _session(server, signedIn: true);
      await tester.pumpWidget(_app(s, const TwoStepSettingsScreen()));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('2fa-email-row')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('2fa-field-password')), 'right');
      await tester.tap(find.text('Send code'));
      await tester.pumpAndSettle();
      expect(find.textContaining('r•••@mail.test'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('2fa-field-code')), '654321');
      await tester.tap(find.text('Turn on'));
      await tester.pumpAndSettle();

      expect(server.calls.lastWhere((c) => c.$1 == '/api/auth/2fa/email/enable').$2,
          {'code': '654321', 'adopt_token': true});
      expect(s.api.token, 'tok-4');
      expect(find.text('Save your recovery codes'), findsOneWidget);
    });

    testWidgets('email row is disabled where the server cannot send mail',
        (tester) async {
      final server = _Server()
        ..routes['/api/auth/2fa'] =
            (_) => {...status(), 'email_available': false};
      await tester.pumpWidget(
          _app(_session(server, signedIn: true), const TwoStepSettingsScreen()));
      await tester.pumpAndSettle();
      expect(find.text('This server cannot send email'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('2fa-email-row')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });
  });
}
