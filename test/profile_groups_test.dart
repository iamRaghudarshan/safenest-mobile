// Profile as a list of groups, each on its own page (1.98.2).
//
// Pins what a user would notice: the six groups and no Photos & backup (photos
// are backed up from the Photos screen), every group opening onto its own
// page and back returning, the theme cards really changing the theme, and a
// page opened before the version had loaded still showing it once it arrives.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:safenest/customize.dart';
import 'package:safenest/screens/profile_screen.dart';
import 'package:safenest/session.dart';
import 'package:safenest/theme.dart';
import 'package:safenest/widgets/profile_groups.dart';

Future<void> _frames(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _open(WidgetTester tester, {ValueChanged<ThemeMode>? onTheme}) async {
  SharedPreferences.setMockInitialValues({});
  PackageInfo.setMockInitialValues(
      appName: 'SafeNest',
      packageName: 'x',
      version: '1.98.2',
      buildNumber: '252',
      buildSignature: '');
  await Customize.ensureLoaded();
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider<Session>.value(
    value: Session(),
    child: MaterialApp(
      theme: buildTheme(const Brand(), Brightness.light),
      home: ProfileScreen(brand: const Brand(), onThemeChanged: onTheme),
    ),
  ));
}

void main() {
  test('six groups, no Photos & backup', () {
    expect(kProfileGroups.map((g) => g.id).toList(),
        ['account', 'look', 'notify', 'devices', 'storage', 'licence']);
  });

  // Notifications is left out: its section starts the local-notifications
  // plugin, which has no implementation inside a widget test.
  for (final id in ['account', 'look', 'devices', 'storage', 'licence']) {
    testWidgets('$id opens on its own page and back returns', (tester) async {
      await _open(tester);
      await tester.pump(const Duration(milliseconds: 300));
      final g = kProfileGroups.firstWhere((g) => g.id == id);
      await tester.tap(find.byKey(Key('profile-group-$id')));
      await _frames(tester);
      expect(find.byType(ProfileGroupPage), findsOneWidget);
      expect(find.text(g.label), findsOneWidget);
      expect(find.text(g.sub), findsOneWidget);
      await tester.pageBack();
      await _frames(tester);
      expect(find.byType(ProfileGroupPage), findsNothing);
      expect(find.byKey(const Key('profile-group-look')), findsOneWidget);
    });
  }

  testWidgets('the Dark card changes the theme and shows as chosen',
      (tester) async {
    ThemeMode? picked;
    await _open(tester, onTheme: (m) => picked = m);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('profile-group-look')));
    await _frames(tester);
    await tester.tap(find.byKey(const Key('theme-dark')));
    await tester.pump();
    expect(picked, ThemeMode.dark);
    final dark = tester.widget<Semantics>(find.ancestor(
        of: find.byKey(const Key('theme-dark')),
        matching: find.byType(Semantics)).first);
    expect(dark.properties.selected, isTrue);
    // And the list behind it says so when you come back.
    await tester.pageBack();
    await _frames(tester);
    expect(find.text('Dark'), findsOneWidget);
  });

  testWidgets('a group opened before the version loaded still shows it',
      (tester) async {
    await _open(tester);
    // Straight in, before PackageInfo has answered.
    await tester.tap(find.byKey(const Key('profile-group-licence')));
    await _frames(tester);
    expect(find.text('1.98.2 (252)'), findsOneWidget);
  });
}
