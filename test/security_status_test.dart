// Profile › Security on the phone: it draws the account's own protections
// and the audit summary the server sends (backend/app/routers/auth.py
// security_status), at a small phone's width, without overflowing.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:safenest/api.dart';
import 'package:safenest/screens/security_status_screen.dart';
import 'package:safenest/session.dart';
import 'package:safenest/theme.dart';

class _FakeApi extends Api {
  _FakeApi(this.answer, Api real)
      : super(baseUrl: real.baseUrl, token: real.token);
  final Object? Function(String path) answer;

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async =>
      answer(path);
}

Map<String, dynamic> _report({bool two = false}) => {
      'account': {'two_factor': two, 'recovery_left': two ? 8 : null},
      'audit': {
        'checked': '2026-12-16',
        'passed': 43, 'waiting': 3, 'accepted': 2, 'failing': 0, 'total': 48,
        'disclaimer': 'Our own review.',
        'categories': [
          {'key': 'signin', 'label': 'Sign-in', 'passed': 7, 'total': 8, 'note': ''},
          {'key': 'data', 'label': 'Your data', 'passed': 13, 'total': 13, 'note': ''},
          {'key': 'code', 'label': 'Code', 'passed': 11, 'total': 12, 'note': ''},
          {'key': 'privacy', 'label': 'Privacy', 'passed': 3, 'total': 3, 'note': ''},
          {'key': 'phone', 'label': 'Phone apps', 'passed': 9, 'total': 12, 'note': ''},
        ],
      },
    };

Future<void> _pump(WidgetTester tester, Map<String, dynamic> report,
    {String base = 'https://home.test'}) async {
  final s = Session(wrapApi: (real) => _FakeApi(
      (p) => p == '/api/auth/security'
          ? report
          : throw ApiError(404, 'Not Found'),
      real));
  s.debugSignedIn(base, 'tok');
  await tester.pumpWidget(ChangeNotifierProvider<Session>.value(
    value: s,
    child: MaterialApp(
      theme: buildTheme(const Brand(), Brightness.light),
      home: const SecurityStatusScreen(),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
            (call) async => null);
  });

  testWidgets('shows the account and the audit, at 360dp, without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 740 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await _pump(tester, _report());

    expect(find.textContaining('of 2 on'), findsOneWidget); // no AppLock provided
    expect(find.text('Turn on'), findsOneWidget);
    expect(find.text('HTTPS'), findsOneWidget);
    expect(find.text('43'), findsOneWidget);
    expect(find.textContaining('of 48 checks passed'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Phone apps'), 200);
    expect(find.text('9 of 12'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('two-step on, plain http at home', (tester) async {
    await _pump(tester, _report(two: true), base: 'http://192.168.1.5:8080');
    expect(find.text('On · 8 codes left'), findsOneWidget);
    expect(find.text('Home network only'), findsOneWidget);
    expect(find.textContaining('1 of 2 on'), findsOneWidget);
  });
}
