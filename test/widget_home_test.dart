// The widget Home (canvas W1 + the details round, 10 Dec 2026): fits at real phone widths and text
// sizes with real-looking answers, hides what the edit sheet turns off, and
// splits storage correctly. SHOT_DIR=<dir> also writes a PNG per size.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:safenest/theme.dart';
import 'package:safenest/widgets/widget_home.dart';

const _gb = 1073741824;

final _debug = <String, dynamic>{
  'dashboard': {
    'stats': {'monthSpend': 18420, 'monthIncome': 52000},
    'moduleTotals': {
      'loans': 2, 'loansValue': 620000, 'cards': 3, 'insurance': 4, 'investments': 6, 'investValue': 840000,
      'expenses': 18420, 'reminders': 5, 'todo': 7, 'habits': 3, 'gallery': 18240, 'vault': 22,
      'notes': 48, 'documents': 1206, 'sheets': 14,
    },
  },
  'briefing': {
    'dues': [
      {'title': 'HDFC credit card bill', 'amount': 14280, 'days': 0, 'payable': true, 'payType': 'card', 'id': 1},
      {'title': 'Call the plumber about the kitchen tap', 'days': 1},
    ],
  },
  'documents': {
    'total': 1206,
    'items': [
      {'title': 'Car insurance 2026 renewal.pdf', 'size_bytes': 2100000},
      {'title': 'Home budget.xlsx', 'size_bytes': 48000},
    ],
  },
  'licence': {
    'licensed': true, 'state': 'ok', 'days_left': 284, 'expires_on': '21-09-2027', 'name': 'Raghu Family',
    'email': 'family@example.com', 'key_id': 'K-7F3A21',
  },
  'host': {
    'current': {
      'hostname': 'HOME-PC',
      'os_name': 'Windows 11 Pro',
      'local_ip': '192.168.1.20',
      'data_dir': r'D:\SafeNest\data',
      'first_seen': '02-09-2026, 9:12 AM',
      'public_url': 'https://safenesthub.in/',
      'uptime_seconds': 535000,
      'mem_total': 16 * _gb,
      'mem_used': 7.2 * _gb,
      'cpu_percent': 12,
      'cpu_count': 8,
    },
  },
  'version': '2.0',
  'storage': {
    'disk': {'total': 1000 * _gb, 'free': 412 * _gb},
    'mine': {
      'modules': {
        'gallery': {'files': 18240, 'bytes': 380 * _gb},
        'documents': {'files': 1206, 'bytes': 140 * _gb},
        'avatars': {'files': 5, 'bytes': 2 * 1048576},
      },
    },
  },
};

Future<void> _useRealFont() async {
  // CI has no Windows fonts and draws every glyph a full square wide; set
  // NO_REAL_FONT=1 to see that here.
  if (Platform.environment['NO_REAL_FONT'] != null) return;
  for (final path in [r'C:\Windows\Fonts\segoeui.ttf', r'C:\Windows\Fonts\arial.ttf']) {
    final f = File(path);
    if (!f.existsSync()) continue;
    final bytes = f.readAsBytesSync();
    for (final family in ['Roboto', 'packages/safenest/Roboto', '.SF UI Text']) {
      final loader = FontLoader(family)..addFont(Future.value(ByteData.view(bytes.buffer)));
      await loader.load();
    }
    return;
  }
}

Widget _app(Widget home, {double scale = 1}) => MaterialApp(
      theme: buildTheme(const Brand(), Brightness.light, skin: AppSkin.bold),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(body: SingleChildScrollView(child: home)),
    );

void main() {
  final out = Platform.environment['SHOT_DIR'];

  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final width in [320.0, 360.0, 412.0]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets('widget Home fits at ${width.toInt()}dp, text x$scale', (tester) async {
        tester.view.physicalSize = Size(width, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await _useRealFont();
        final key = GlobalKey();
        await tester.pumpWidget(_app(
          RepaintBoundary(
            key: key,
            child: WidgetHome(
              name: 'Raghu',
              memoryTitle: 'Ooty trip',
              memorySub: '24 photos',
              photoTotal: 18240,
              docTotal: 1206,
              debug: _debug,
              now: DateTime(2026, 12, 10, 8, 15),
            ),
          ),
          scale: scale,
        ));
        await tester.pump(const Duration(milliseconds: 300));
        final err = tester.takeException();
        if (out != null) {
          await tester.runAsync(() async {
            final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
            final ui.Image image = await b.toImage(pixelRatio: 1);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            File('$out/widgets-${width.toInt()}-x$scale.png').writeAsBytesSync(data!.buffer.asUint8List());
          });
        }
        expect(err, isNull, reason: 'overflow at ${width.toInt()}dp, text x$scale');
        for (final k in ['greeting', 'photos', 'drive', 'licence', 'money', 'modules', 'computer', 'storage', 'shortcuts']) {
          expect(find.byKey(ValueKey('widget-$k')), findsOneWidget, reason: k);
        }
        expect(find.textContaining('Good morning, Raghu'), findsOneWidget);
        expect(find.textContaining('Active'), findsOneWidget);
        expect(find.text('21 Sep 2027'), findsOneWidget);
        expect(find.text('K-7F3A21'), findsOneWidget);
        expect(find.text('192.168.1.20'), findsOneWidget);
        expect(find.text('2 Sep 2026'), findsOneWidget);
        expect(find.text('Profile pictures'), findsOneWidget);
        expect(find.byKey(const ValueKey('module-notes')), findsOneWidget);
        expect(find.textContaining('284 days left'), findsOneWidget);
        expect(find.text('Pay'), findsOneWidget);
        expect(find.textContaining('Windows 11 Pro'), findsOneWidget);
        expect(find.text('412 GB free'), findsWidgets);
      });
    }
  }

  testWidgets('a widget turned off in the edit sheet leaves Home and stays off', (tester) async {
    tester.view.physicalSize = const Size(412, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(WidgetHome(name: 'R', debug: _debug)));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('home-edit-widgets')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('widget-toggle-computer')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('widget-computer')), findsNothing);
    final p = await SharedPreferences.getInstance();
    expect(p.getStringList('home.widgets.hidden'), contains('computer'));
  });

  testWidgets('modules the account may not open are not on Home', (tester) async {
    tester.view.physicalSize = const Size(412, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(WidgetHome(name: 'R', debug: _debug, allowed: const {'notes'})));
    await tester.pump();
    expect(find.byKey(const ValueKey('widget-photos')), findsNothing);
    expect(find.byKey(const ValueKey('widget-drive')), findsNothing);
    expect(find.text('Vault'), findsNothing);
    expect(find.text('Notes'), findsWidgets);
    expect(find.byKey(const ValueKey('module-loans')), findsNothing);
  });

  test('the greeting follows the time of day', () {
    expect(dayPartOf(5), DayPart.morning);
    expect(dayPartOf(11), DayPart.morning);
    expect(dayPartOf(12), DayPart.afternoon);
    expect(dayPartOf(16), DayPart.afternoon);
    expect(dayPartOf(17), DayPart.evening);
    expect(dayPartOf(20), DayPart.evening);
    expect(dayPartOf(21), DayPart.night);
    expect(dayPartOf(0), DayPart.night);
    expect(dayPartOf(4), DayPart.night);
    expect(greetingOf(DayPart.night), 'Good night');
  });

  test('dates read in both shapes the server writes', () {
    expect(homeDay('2027-09-21'), '21 Sep 2027');
    expect(homeDay('21-09-2027'), '21 Sep 2027');
    expect(homeDay('02-09-2026, 9:12 AM'), '2 Sep 2026');
    expect(homeDay(null), '');
  });

  test('storage splits into photos, drive and the rest', () {
    final s = StorageSplit.of(_debug['storage'] as Map<String, dynamic>)!;
    expect(s.used, 588 * _gb);
    expect(s.other, 68 * _gb - 2 * 1048576);
    expect(s.photoFiles, 18240);
    expect(s.database, isNull, reason: 'only admins are sent the database size');
    expect(StorageSplit.of(null), isNull);
    expect(StorageSplit.of({'disk': {'total': 0, 'free': 0}}), isNull);
  });
}
