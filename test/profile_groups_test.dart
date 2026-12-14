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
import 'package:safenest/api.dart';
import 'package:safenest/customize.dart';
import 'package:safenest/screens/storage_screen.dart';
import 'package:safenest/screens/profile_screen.dart';
import 'package:safenest/session.dart';
import 'package:safenest/theme.dart';
import 'package:safenest/widgets/profile_groups.dart';

Future<void> _frames(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

/// Answers the paths a test gives it; anything else is a 404.
class _Fake extends Api {
  _Fake(Api real, this.routes)
      : super(baseUrl: real.baseUrl, token: real.token, onUnauthorized: real.onUnauthorized);
  final Map<String, Object? Function()> routes;
  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async {
    final h = routes[path];
    if (h == null) throw ApiError(404, 'Not Found');
    return h();
  }
}

Session _session(Map<String, Object? Function()> routes) {
  final s = Session(wrapApi: (real) => _Fake(real, routes));
  s.debugSignedIn('http://home.test', 't');
  return s;
}

// What this computer's server really answered, 14 Dec 2026.
final _storageAdmin = {
  'mine': {'modules': {'gallery': {'files': 80, 'bytes': 6610053}, 'documents': {'files': 1, 'bytes': 4783}}, 'files': 81, 'bytes': 6614836},
  'server': {'modules': {'gallery': {'files': 4548, 'bytes': 18868381081}, 'documents': {'files': 23, 'bytes': 4872441}, 'avatars': {'files': 1, 'bytes': 33824}, 'partial': {'files': 0, 'bytes': 0}}, 'files': 4572, 'bytes': 18873287346},
  'database': 12992512,
  'disk': {'free': 257286643712, 'total': 486141849600},
};

Future<void> _open(WidgetTester tester,
    {ValueChanged<ThemeMode>? onTheme, Map<String, Object? Function()>? routes}) async {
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
    value: routes == null ? Session() : _session(routes),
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

  Future<void> openLicence(WidgetTester tester, Object? Function() answer) async {
    await _open(tester, routes: {'/api/licence/status': answer});
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('profile-group-licence')));
    await _frames(tester);
  }

  testWidgets('publisher copy says so instead of showing no licence', (tester) async {
    await openLicence(tester, () => {'licensed': false, 'state': 'ok'});
    expect(find.text('Publisher copy'), findsOneWidget);
    expect(find.text('No licence needed'), findsOneWidget);
    expect(find.text('Never expires'), findsOneWidget);
  });

  testWidgets('a licensed copy shows its name, expiry and days left', (tester) async {
    await openLicence(tester, () => {
          'licensed': true, 'state': 'ok', 'name': 'Sharma Family',
          'email': 'a@b.in', 'expires_on': '2027-12-31', 'days_left': 382,
          'key_id': 'SN-0042',
        });
    expect(find.text('Sharma Family'), findsOneWidget);
    expect(find.text('382 days left'), findsOneWidget);
    expect(find.text('SN-0042'), findsOneWidget);
  });

  testWidgets('a licence that cannot be read says so and offers a retry', (tester) async {
    await openLicence(tester, () => throw ApiError(500, 'down'));
    expect(find.text('Could not read the licence'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  Future<void> openStorage(WidgetTester tester, Map<String, dynamic> storage) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider<Session>.value(
      value: _session({
        '/api/system/storage': () => storage,
        '/api/system/records-location': () => {
              'path': '', 'can_change': false, 'size_bytes': 0, 'free_bytes': 0,
              'reason': 'This installation is run from its own folder.',
            },
        '/api/system/reconcile': () => {
              'clean': true, 'scope': 'everyone', 'accounts': 2,
              'gallery': {'rows': 2072, 'missing_file': 0, 'missing_thumb': 0, 'stray_file': 0},
              'documents': {'rows': 14, 'missing_file': 0, 'stray_file': 0},
            },
      }),
      child: MaterialApp(
        theme: buildTheme(const Brand(), Brightness.light),
        home: const StorageScreen(appName: 'SafeNest'),
      ),
    ));
    await _frames(tester);
  }

  testWidgets('an admin sees the whole computer, free space and records', (tester) async {
    await openStorage(tester, _storageAdmin);
    expect(tester.widget<Text>(find.byKey(const Key('storage-total'))).data, '17.6 GB');
    expect(find.text('Stored on your computer'), findsOneWidget);
    expect(find.textContaining('yours 6.3 MB'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('storage-free'))).data, '239.6 GB');
    expect(find.text('Media'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Records'), 200);
    expect(find.text('Records'), findsOneWidget);
    // Empty slices are not listed as "0 B".
    expect(find.text('Uploads in progress'), findsNothing);
    await tester.scrollUntilVisible(find.text('Find missing files'), 200);
    await tester.tap(find.text('Check'));
    await _frames(tester);
    expect(tester.widget<Text>(find.byKey(const Key('reconcile-clean'))).data,
        'All 2086 photos and files are on the computer.');
  });

  testWidgets('an ordinary account sees its own records', (tester) async {
    final mine = Map<String, dynamic>.from(_storageAdmin)
      ..remove('server')
      ..remove('database');
    await openStorage(tester, mine);
    expect(tester.widget<Text>(find.byKey(const Key('storage-total'))).data, '6.3 MB');
    expect(find.text('Your records'), findsOneWidget);
  });
}
