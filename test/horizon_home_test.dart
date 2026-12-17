// Horizon Home (canvas round 4, R2-2 + R3 merged, 16 Dec 2026): fits at real
// phone widths and text sizes, keeps the person's shortcuts, and leaves out
// what the account may not open. SHOT_DIR=<dir> also writes a PNG per size.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:safenest/session.dart';
import 'package:safenest/theme.dart';
import 'package:safenest/widgets/horizon_home.dart';

final _debug = <String, dynamic>{
  'dashboard': {
    'moduleTotals': {'reminders': 6, 'cards': 3},
  },
  'briefing': {
    'dues': [
      {
        'title': 'IndusInd credit card bill', 'amount': 14280, 'days': 4, 'payable': true,
        'payType': 'card', 'id': 1, 'module': 'cards',
      },
      {'title': 'Renew the car insurance before it lapses', 'days': 12, 'module': 'insurance'},
    ],
  },
  'documents': {
    'total': 1206,
    'items': [
      {'title': 'Home budget 2026', 'ext': 'xlsx', 'size_bytes': 48000},
      {'title': 'Rental agreement', 'ext': 'docx', 'size_bytes': 210000},
      {'title': 'Car insurance renewal', 'ext': 'pdf', 'size_bytes': 2100000},
    ],
  },
  'best': {
    'cards': [
      {'id': 2, 'bank': 'HDFC Bank', 'last4': '4412', 'days': 45},
    ],
  },
};

Future<void> _useRealFont() async {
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

  test('saved shortcuts: defaults when unset, cleaned, at most eight', () {
    expect(shortcutsFrom(null), kDefaultShortcuts);
    expect(kDefaultShortcuts, contains('act:backup'));
    expect(shortcutsFrom(const []), isEmpty);
    expect(shortcutsFrom(const ['notes', 'nope', 'notes', 'act:scan']), ['notes', 'act:scan']);
    final all = [for (final s in kShortcutCatalog) s.key];
    expect(shortcutsFrom(all).length, kMaxShortcuts);
    for (final k in kDefaultShortcuts) {
      expect(shortcutByKey(k), isNotNull, reason: k);
    }
  });

  for (final width in [320.0, 360.0, 412.0]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets('Horizon Home fits at ${width.toInt()}dp, text x$scale', (tester) async {
        tester.view.physicalSize = Size(width, 2000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await _useRealFont();
        final key = GlobalKey();
        await tester.pumpWidget(_app(
          RepaintBoundary(
            key: key,
            child: HorizonHome(
              name: 'Raghu',
              photoTotal: 2077,
              docTotal: 1206,
              lastRun: DateTime(2026, 12, 16, 17),
              debug: _debug,
              now: DateTime(2026, 12, 16, 18, 30),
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
            File('$out/horizon-${width.toInt()}-x$scale.png').writeAsBytesSync(data!.buffer.asUint8List());
          });
        }
        expect(err, isNull, reason: 'overflow at ${width.toInt()}dp, text x$scale');
        expect(find.text('Good evening, Raghu'), findsOneWidget);
        expect(find.textContaining('2,077 moments.'), findsOneWidget);
        expect(find.textContaining('all backed up'), findsOneWidget);
        for (final k in ['media', 'files', 'reminders', 'due']) {
          expect(find.byKey(ValueKey('horizon-tile-$k')), findsOneWidget, reason: k);
        }
        expect(find.text('1 bill'), findsOneWidget);
        expect(find.text('Spent this month'), findsNothing);
        for (final k in kDefaultShortcuts) {
          expect(find.byKey(ValueKey('shortcut-$k')), findsOneWidget, reason: k);
        }
        expect(find.byKey(const ValueKey('horizon-pay-1')), findsOneWidget);
        expect(find.text('Spend on HDFC Bank today'), findsOneWidget);
        expect(find.text('XLSX'), findsOneWidget);
      });
    }
  }

  // Lost once already: Horizon replaced the widget Home on 16 Dec and the
  // Wi-Fi / internet switch went with it, unnoticed until a person asked.
  testWidgets('signed in, Home shows the Wi-Fi / internet connection card', (tester) async {
    tester.view.physicalSize = const Size(412, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final session = Session()..debugSignedIn('https://app.example.com', 'tok');
    await tester.pumpWidget(ChangeNotifierProvider<Session>.value(
      value: session,
      child: _app(HorizonHome(name: 'R', debug: _debug)),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('home-connection')), findsOneWidget);
    expect(find.text('Connected through the internet'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-connection-head')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-connection-wifi')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-connection-internet')), findsOneWidget);
  });

  testWidgets('shortcuts edited in the sheet change Home and are kept', (tester) async {
    tester.view.physicalSize = const Size(412, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opened = <String>[];
    await tester.pumpWidget(_app(HorizonHome(name: 'R', debug: _debug, onOpen: opened.add)));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('shortcut-act:backup')));
    expect(opened, ['act:backup']);

    await tester.tap(find.byKey(const ValueKey('shortcuts-edit')));
    await tester.pumpAndSettle();
    expect(find.text('8 of 8 used. Remove one to add another.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('shortcut-remove-vault')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shortcut-add-sheets')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shortcuts-done')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('shortcut-vault')), findsNothing);
    expect(find.byKey(const ValueKey('shortcut-sheets')), findsOneWidget);
    final p = await SharedPreferences.getInstance();
    expect(p.getStringList(kShortcutsPref), [...kDefaultShortcuts.where((k) => k != 'vault'), 'sheets']);
  });

  testWidgets('modules the account may not open are not on Horizon Home', (tester) async {
    tester.view.physicalSize = const Size(412, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(HorizonHome(name: 'R', debug: _debug, allowed: const {'notes', 'reminders'})));
    await tester.pump();
    expect(find.byKey(const ValueKey('horizon-tile-media')), findsNothing);
    expect(find.byKey(const ValueKey('horizon-tile-files')), findsNothing);
    expect(find.byKey(const ValueKey('horizon-tile-reminders')), findsOneWidget);
    expect(find.byKey(const ValueKey('shortcut-vault')), findsNothing);
    expect(find.byKey(const ValueKey('shortcut-notes')), findsOneWidget);
    expect(find.byKey(const ValueKey('horizon-files')), findsNothing);
  });
}
