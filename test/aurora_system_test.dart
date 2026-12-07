// "Your SafeNest" on Aurora Home: the licence ticket and This computer.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:safenest/widgets/aurora_system.dart';

Widget _app(Widget child) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(14), child: child)),
    );

void main() {
  test('licence looks follow the state', () {
    expect(LicenceLook.of(null).label, 'Your own copy');
    expect(LicenceLook.of(null).forever, isTrue);
    expect(LicenceLook.of({'licensed': true, 'perpetual': true}).label, 'Lifetime');
    final ok = LicenceLook.of({'licensed': true, 'state': 'ok', 'days_left': 214});
    expect(ok.label, 'Active');
    expect(ok.days, 214);
    expect(ok.ring, closeTo(214 / 365, 1e-9));
    expect(LicenceLook.of({'licensed': true, 'state': 'expiring', 'days_left': 5}).label, 'Renew soon');
    expect(LicenceLook.of({'licensed': true, 'state': 'expired', 'days_left': -3}).ring, 0);
    expect(LicenceLook.of({'licensed': true, 'state': 'revoked'}).label, 'Withdrawn');
  });

  test('dates and uptime read naturally', () {
    expect(niceDate('2027-07-09'), '9 Jul 2027');
    expect(niceDate('2026-03-12T10:00:00'), '12 Mar 2026');
    expect(niceDate(null), '—');
    expect(uptimeText(3 * 86400 + 5), 'up 3 days');
    expect(uptimeText(7200), 'up 2 hours');
  });

  for (final w in [320.0, 412.0]) {
    testWidgets('both cards fit at ${w.round()}dp with long values', (tester) async {
      tester.view.physicalSize = Size(w, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(const AuroraSystem(debug: {
        'licence': {
          'licensed': true, 'state': 'ok', 'days_left': 214, 'expires_on': '2027-07-09',
          'name': 'Someone With A Very Long Family Name', 'key_id': 'SN-4F2A-99XQ',
        },
        'host': {
          'current': {
            'hostname': 'DESKTOP-6KK3ELO-WITH-A-LONG-NAME', 'os_name': 'Windows 11 Pro 10.0.26200',
            'public_url': 'https://app.safenesthub.in/', 'local_ip': '192.168.1.20',
            'first_seen': '2026-03-12T10:00:00',
          },
        },
        'version': '3.10',
        'storage': {'disk': {'total': 512e9, 'free': 342e9}},
      })));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('214'), findsOneWidget);
      expect(find.text('9 Jul 2027'), findsOneWidget);
      expect(find.text('Version 3.10'), findsOneWidget);
      expect(find.text('app.safenesthub.in'), findsOneWidget);
      expect(find.text('Disk'), findsOneWidget);
      // Not reported by the computer today, so not drawn.
      expect(find.text('Memory'), findsNothing);
      expect(find.text('Processor'), findsNothing);
    });
  }

  testWidgets('memory, processor and uptime appear once the computer reports them', (tester) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const AuroraSystem(debug: {
      'host': {
        'current': {
          'hostname': 'PC', 'mem_total': 17179869184, 'mem_used': 9878424780,
          'cpu_percent': 12, 'cpu_count': 8, 'uptime_seconds': 260000,
        },
      },
      'storage': {'disk': {'total': 512e9, 'free': 342e9}},
    })));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Memory'), findsOneWidget);
    expect(find.text('12% · 8 cores'), findsOneWidget);
    expect(find.text('Online · up 3 days'), findsOneWidget);
    expect(find.text('Your own copy'), findsOneWidget);
  });
}
