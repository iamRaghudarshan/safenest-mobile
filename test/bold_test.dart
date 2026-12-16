// Bold+, the app's one look since 2 Dec 2026.
//
// What is checked is what the design PROMISED: every module colour carries
// white text, a module's screen really wears that colour (not the brand blue),
// and Home leads with search, the Media and Files tiles and the quick actions.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:safenest/customize.dart';
import 'package:safenest/screens/vivid_home.dart';
import 'package:safenest/theme.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  final hi = x > y ? x : y, lo = x > y ? y : x;
  return (hi + 0.05) / (lo + 0.05);
}

Widget _app(Widget child, {AppSkin skin = AppSkin.bold}) => MaterialApp(
      theme: buildTheme(const Brand(), Brightness.light, skin: skin),
      home: child,
    );

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Customize.reloadForTest();
  });

  test('every Bold+ colour carries white text at 4.5:1 or better', () {
    for (final e in kModuleColoursBold.entries) {
      expect(_contrast(e.value, Colors.white), greaterThanOrEqualTo(4.5),
          reason: '${e.key} is used as a fill under white text');
    }
    // And the darker end of every gradient is the colour itself, so text on
    // a gradient is never on something lighter than the swatch tested above.
    final g = boldFill(const Color(0xFFC2410C));
    expect(g.colors.last, const Color(0xFFC2410C));
  });

  test('Bold+ is a kind of Colourful, so the redesigned screens apply', () {
    expect(SkinTokens.bold.isVivid, isTrue);
    expect(SkinTokens.bold.isBold, isTrue);
    expect(SkinTokens.vivid.isBold, isFalse);
    expect(SkinTokens.bold.module('gallery'), const Color(0xFF2563EB));
    expect(SkinTokens.bold.module('documents'), const Color(0xFF15803D));
  });

  testWidgets('a module screen wears its own colour in Bold+', (tester) async {
    await tester.pumpWidget(_app(const ModuleColours(
      module: 'expenses',
      child: Scaffold(appBar: _Bar()),
    )));
    final bar = tester.widget<Material>(find
        .descendant(of: find.byType(AppBar), matching: find.byType(Material))
        .first);
    expect(bar.color, kModuleColoursBold['expenses']);
  });

  testWidgets('…and is left alone in the other looks', (tester) async {
    await tester.pumpWidget(_app(
      const ModuleColours(module: 'expenses', child: Scaffold(appBar: _Bar())),
      skin: AppSkin.classic,
    ));
    final bar = tester.widget<Material>(find
        .descendant(of: find.byType(AppBar), matching: find.byType(Material))
        .first);
    expect(bar.color, isNot(kModuleColoursBold['expenses']));
  });

  testWidgets('Home leads with search, Photos, Drive and the quick actions',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opened = <String>[];
    await tester.pumpWidget(_app(VividHome(
      brand: const Brand(),
      onOpen: opened.add,
      debugData: const VividHomeData(photos: 12480, documents: 326),
    )));
    await tester.pump();
    expect(tester.takeException(), isNull);

    // Horizon Home (16 Dec 2026): search, then Media, Files, Reminders and
    // Due this week, then the shortcuts.
    expect(find.byKey(const ValueKey('horizon-search')), findsOneWidget);
    expect(find.byKey(const ValueKey('horizon-tile-media')), findsOneWidget);
    expect(find.byKey(const ValueKey('horizon-tile-files')), findsOneWidget);
    expect(find.byKey(const ValueKey('horizon-tile-reminders')), findsOneWidget);
    expect(find.byKey(const ValueKey('horizon-tile-due')), findsOneWidget);
    expect(find.textContaining('12,480 moments.'), findsOneWidget);
    Finder short(String t) => find.descendant(
        of: find.byKey(const ValueKey('horizon-shortcuts')), matching: find.text(t));
    for (final a in ['Scan', 'Upload', 'Add spend', 'Notes', 'Back up', 'Cards', 'Vault']) {
      expect(short(a), findsOneWidget, reason: 'shortcut "$a"');
    }

    await tester.tap(find.byKey(const ValueKey('horizon-search')));
    // The shortcuts sit below the fold.
    await tester.ensureVisible(short('Notes'));
    await tester.pump();
    await tester.tap(short('Notes'));
    expect(opened, ['search', 'notes']);
  });

  testWidgets('a shortcut the account may not use is not offered',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(VividHome(
      brand: const Brand(),
      allowed: const {'gallery', 'documents', 'notes'},
      debugData: const VividHomeData(),
    )));
    await tester.pump();
    Finder short(String t) => find.descendant(
        of: find.byKey(const ValueKey('horizon-shortcuts')), matching: find.text(t));
    expect(short('Notes'), findsOneWidget);
    expect(short('Scan'), findsOneWidget);
    expect(short('Back up'), findsOneWidget);
    expect(short('Add spend'), findsNothing);
    expect(short('Cards'), findsNothing);
    expect(short('Vault'), findsNothing);
  });

  test('the saved look reads back as Bold+', () async {
    await Customize.setSkin(Customize.skinBold);
    await Customize.reloadForTest();
    expect(Customize.boldSkin, isTrue);
    await Customize.setSkin('something-a-future-build-invents');
    expect(Customize.skin, Customize.skinClassic);
  });
}

class _Bar extends StatelessWidget implements PreferredSizeWidget {
  const _Bar();
  @override
  Size get preferredSize => const Size.fromHeight(56);
  @override
  Widget build(BuildContext context) => AppBar(title: const Text('Expenses'));
}
