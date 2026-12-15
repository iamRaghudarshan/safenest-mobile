// The Files (Drive) screen: the pure rules it leans on, and the screen itself
// drawn with a listing (no server) at a phone's width.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:safenest/api.dart';
import 'package:safenest/screens/doc_trash.dart';
import 'package:safenest/screens/documents_screen.dart';
import 'package:safenest/session.dart';
import 'package:safenest/theme.dart';
import 'package:safenest/widgets/files_kit.dart';

final _listing = <String, dynamic>{
  'items': [
    {
      'id': 1,
      'title': 'Electricity bill',
      'category': 'financial',
      'ext': 'pdf',
      'is_pdf': true,
      'size_bytes': 421888,
      'is_favourite': 1,
      'created_at': '2026-12-04T10:00:00',
      'updated_at': '2026-12-04T10:00:00',
      'file_url': '/api/documents/1/file',
      'thumb_url': null,
    },
    {
      'id': 2,
      'title': 'Passport scan with a very long name that will not fit on one line',
      'category': 'id',
      'ext': 'jpg',
      'is_image': true,
      'size_bytes': 2400000,
      'is_favourite': 0,
      'doc_number': 'P1234567',
      'expiry_date': '2027-01-01',
      'days_until_expiry': 27,
      'expiry_status': 'soon',
      'created_at': '2026-11-01T09:00:00',
      'file_url': '/api/documents/2/file',
      'thumb_url': null,
    },
  ],
  'folders': [
    {'id': 7, 'name': 'Tax', 'parent_id': null, 'documents': 3, 'folders': 1},
  ],
  'path': <Map<String, dynamic>>[],
  'total': 2,
  'counts': {'financial': 1, 'id': 1, 'other': 0},
  'trashed': 4,
};

Widget _wrap(Widget child) => ChangeNotifierProvider<Session>.value(
      value: Session(),
      child: MaterialApp(theme: buildTheme(const Brand(), Brightness.light), home: child),
    );

void main() {
  group('pure rules', () {
    test('sizes read the way the web writes them', () {
      expect(filesSize(null), '—');
      expect(filesSize(0), '—');
      expect(filesSize(512), '512 B');
      expect(filesSize(421888), '412 KB');
      expect(filesSize(2400000), '2.3 MB');
      expect(filesSize(30 * 1048576), '30 MB');
      expect(filesSizeLong(1234567), '1.2 MB (1,234,567 bytes)');
    });

    test('dates: date-only and timestamps, a dash for nothing', () {
      expect(filesShortDate('2026-12-04'), '4 Dec 2026');
      expect(filesShortDate('2026-12-04T15:05:00'), '4 Dec 2026');
      expect(filesShortDate(null), '—');
      expect(filesWhen('2026-12-04T15:05:00'), '4 Dec 2026, 3:05 pm');
      expect(filesWhen('2026-12-04T00:30:00'), '4 Dec 2026, 12:30 am');
    });

    test('column headers cycle their order', () {
      expect(filesSortNext(FilesSortColumn.name, ''), 'name');
      expect(filesSortNext(FilesSortColumn.name, 'name'), '');
      expect(filesSortNext(FilesSortColumn.modified, ''), 'oldest');
      expect(filesSortNext(FilesSortColumn.modified, 'oldest'), '');
      expect(filesSortNext(FilesSortColumn.size, ''), 'largest');
      expect(filesSortNext(FilesSortColumn.size, 'largest'), 'smallest');
      expect(filesSortNext(FilesSortColumn.size, 'smallest'), 'largest');
      // The default order is "Modified, newest first".
      expect(filesSortArrow(FilesSortColumn.modified, ''), '↓');
      expect(filesSortArrow(FilesSortColumn.name, ''), isNull);
    });

    test('folder depth, path and subtree survive a cycle', () {
      final all = <Map>[
        {'id': 1, 'name': 'Tax', 'parent_id': null},
        {'id': 2, 'name': '2026', 'parent_id': 1},
        {'id': 3, 'name': 'Q1', 'parent_id': 2},
        {'id': 8, 'name': 'Loop A', 'parent_id': 9},
        {'id': 9, 'name': 'Loop B', 'parent_id': 8},
      ];
      expect(filesFolderDepth(all[2], all), 2);
      expect(filesFolderPath(3, all), 'My files › Tax › 2026 › Q1');
      expect(filesFolderPath(null, all), 'My files');
      expect(filesFolderAndBelow(1, all), {1, 2, 3});
      // A loop must end, not hang the sheet.
      expect(filesFolderDepth(all[3], all), lessThan(33));
      expect(filesFolderPath(8, all), isNotEmpty);
    });

    test('Recent shows each file once, changed first', () {
      final merged = filesMergeRecent({
        'added': [
          {'id': 1},
          {'id': 2},
        ],
        'changed': [
          {'id': 2},
          {'id': 3},
        ],
        'starred': [
          {'id': 9},
        ],
      });
      expect(merged.map((d) => d['id']), [2, 3, 1]);
      expect(filesMergeRecent(null), isEmpty);
    });

    test('filters count groups and send ISO days', () {
      final f = FilesFilter(ftype: 'pdf', since: DateTime(2026, 3, 5), until: DateTime(2026, 4, 1));
      expect(f.activeCount, 2);
      expect(f.toQuery(), {'ftype': 'pdf', 'since': '2026-03-05', 'until': '2026-04-01'});
      expect(f.copyWith(clearSince: true, clearUntil: true).activeCount, 1);
      expect(const FilesFilter().isEmpty, isTrue);
    });

    test('a document number is masked but for its last four', () {
      expect(filesMask('P1234567'), '••••4567');
      expect(filesMask('123'), '123');
    });
  });

  group('the Files screen', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('draws the banner, chips with counts, folders and files at 320pt', (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(DocumentsScreen(debugListing: _listing)));
      await tester.pump();
      expect(tester.takeException(), isNull);

      expect(find.text('Files'), findsWidgets);
      expect(find.text('2 files · on your computer'), findsOneWidget);
      expect(find.text('Starred'), findsOneWidget);
      // The chip row scrolls sideways and builds lazily; drag it to the end.
      expect(find.text('ID Cards', skipOffstage: false), findsOneWidget);
      await tester.drag(find.text('Starred'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.text('Financial'), findsOneWidget);
      // Empty categories wait under More rather than crowding the row.
      expect(find.text('More'), findsOneWidget);
      expect(find.text('Insurance'), findsNothing);
      expect(find.text('Tax'), findsOneWidget);
      expect(find.text('Electricity bill'), findsOneWidget);
      // The bin's count shows on its button.
      expect(find.text('4'), findsOneWidget);
    });

    testWidgets('a long press selects, and the bar names its actions', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(DocumentsScreen(debugListing: _listing)));
      await tester.pump();

      await tester.longPress(find.text('Electricity bill'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      for (final label in ['Share', 'Zip', 'Move', 'Delete']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      // The one picked is starred, so the bar offers to unstar it.
      expect(find.text('Unstar'), findsOneWidget);

      // While selecting, a tap picks rather than opens.
      await tester.tap(find.textContaining('Passport scan'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      expect(find.text('Star'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('⋮ opens the file\'s sheet with Drive\'s actions', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(DocumentsScreen(debugListing: _listing)));
      await tester.pump();

      await tester.tap(find.byTooltip('Actions for Electricity bill'));
      await tester.pumpAndSettle();
      for (final label in ['Open', 'Rename', 'Make a copy', 'Move to…', 'Remove from Starred', 'File details']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      await tester.scrollUntilVisible(find.text('Move to recycle bin'), 100,
          scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
      expect(find.text('Move to recycle bin'), findsOneWidget);
    });

    testWidgets('inside a folder: Back, a home link and the path, as on the web', (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final deep = {
        ..._listing,
        'path': [
          {'id': 7, 'name': 'Tax'},
          {'id': 9, 'name': 'Returns for the assessment year 2026-27'},
          {'id': 11, 'name': 'Form 16'},
        ],
      };
      await tester.pumpWidget(_wrap(DocumentsScreen(debugListing: deep)));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('files-crumbs')), findsOneWidget);
      expect(find.byKey(const ValueKey('files-up')), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Back to Returns for the assessment year 2026-27'),
          findsOneWidget);
      // The folder you are in is on screen without scrolling (the row starts at its end).
      expect(find.text('Form 16'), findsOneWidget);
      final here = tester.widget<Text>(find.text('Form 16'));
      expect(here.style?.fontWeight, FontWeight.w800);
      // The parents and My files are links.
      expect(find.text('My files', skipOffstage: false), findsOneWidget);
      expect(find.text('Tax', skipOffstage: false), findsWidgets);

      // The system back gesture steps up rather than leaving Files.
      final pop = tester.widget<PopScope>(find.byWidgetPredicate((w) => w is PopScope).first);
      expect(pop.canPop, isFalse);
    });

    testWidgets('at the top of Files there is no path row and Back leaves', (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_wrap(DocumentsScreen(debugListing: _listing)));
      await tester.pump();
      expect(find.byKey(const ValueKey('files-crumbs')), findsNothing);
      expect(tester.widget<PopScope>(find.byWidgetPredicate((w) => w is PopScope).first).canPop, isTrue);
    });

    testWidgets('the grid lays out at 320pt', (tester) async {
      SharedPreferences.setMockInitialValues({'documents.view.grid': true});
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(DocumentsScreen(debugListing: _listing)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('PDF'), findsOneWidget);
    });
  });

  testWidgets('the bin, unreachable, offers Try again and no Empty', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        MaterialApp(theme: buildTheme(const Brand(), Brightness.light), home: DocTrashScreen(api: Api(baseUrl: 'http://127.0.0.1:1', token: 'x'))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Empty bin'), findsNothing);
    expect(find.text('The bin is empty'), findsNothing);
  });
}
