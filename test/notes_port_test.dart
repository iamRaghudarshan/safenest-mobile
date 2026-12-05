// The Notes port of the web's Keep screen (Notes.tsx): the one "New" that asks
// Note or List, ticking on the card, the editor's list tools, and the pure
// helpers that decide what a reminder says and how a drag reorders a list.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:safenest/screens/notes_screen.dart';
import 'package:safenest/theme.dart';
import 'package:safenest/widgets/notes_kit.dart';

Map<String, dynamic> _list(int id, String title, List<(String, bool)> items) => {
      'id': id,
      'title': title,
      'body': '',
      'kind': 'checklist',
      'color': 'default',
      'labels': <String>[],
      'items': [for (final i in items) {'text': i.$1, 'checked': i.$2}],
      'pinned': false,
      'archived': false,
      'reminder_at': null,
    };

Widget _app(List<Map<String, dynamic>> notes) => MaterialApp(
      theme: buildTheme(const Brand(), Brightness.light),
      home: NotesScreen(debugNotes: notes),
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('one New, which asks what to make', () {
    testWidgets('there is no separate take-a-note bar', (tester) async {
      await tester.pumpWidget(_app(const []));
      await tester.pumpAndSettle();
      expect(find.text('Take a note…'), findsNothing);
      expect(find.text('New'), findsOneWidget);
    });

    testWidgets('New offers Note and List', (tester) async {
      await tester.pumpWidget(_app(const []));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New'));
      await tester.pumpAndSettle();

      expect(find.text('What would you like to make?'), findsOneWidget);
      expect(find.text('Note'), findsOneWidget);
      expect(find.text('List'), findsOneWidget);
    });

    testWidgets('List opens the editor as a checklist', (tester) async {
      await tester.pumpWidget(_app(const []));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('List'));
      await tester.pumpAndSettle();

      expect(find.text('List item'), findsWidgets); // the row's hint and the add button
      expect(find.byTooltip('Hide checkboxes'), findsOneWidget);
    });

    testWidgets('Note opens the editor as free text, and a typed note is kept', (tester) async {
      await tester.pumpWidget(_app(const []));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Note'));
      await tester.pumpAndSettle();

      expect(find.text('Take a note…'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Title'), 'Gate code');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      expect(find.text('Gate code'), findsOneWidget);
      expect(find.text('1 note'), findsOneWidget);
    });

    testWidgets('an untouched new note is simply dropped', (tester) async {
      await tester.pumpWidget(_app(const []));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Note'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      expect(find.text('0 notes'), findsOneWidget);
    });
  });

  group('a checklist on the card', () {
    testWidgets('ticking a line on the card folds it into the count', (tester) async {
      await tester.pumpWidget(_app([
        _list(1, 'Shop', [('Rice', false), ('Dal', false)]),
      ]));
      await tester.pumpAndSettle();

      expect(find.text('Rice'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Tick Rice'));
      await tester.pumpAndSettle();

      expect(find.text('Rice'), findsNothing);
      expect(find.text('Dal'), findsOneWidget);
      expect(find.text('+ 1 checked item'), findsOneWidget);
    });

    testWidgets('the editor folds ticked lines and can uncheck them all', (tester) async {
      await tester.pumpWidget(_app([
        _list(1, 'Shop', [('Rice', true), ('Dal', false)]),
      ]));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Shop'));
      await tester.pumpAndSettle();

      expect(find.text('1 checked item'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Rice'), findsNothing); // folded away

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Uncheck all items'));
      await tester.pumpAndSettle();

      expect(find.text('1 checked item'), findsNothing);
      expect(find.widgetWithText(TextField, 'Rice'), findsOneWidget);
    });
  });

  testWidgets('the grid/list choice is remembered', (tester) async {
    await tester.pumpWidget(_app([_list(1, 'Shop', [('Rice', false)])]));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('List view'));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('notes.view'), 'list');
    expect(find.byTooltip('Grid view'), findsOneWidget);
  });

  testWidgets('long text wraps on the narrowest phone instead of overflowing', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app([
      _list(1, 'A' * 120, [('Supercalifragilisticexpialidocious' * 4, false)]),
      {
        ..._list(2, 'Note', const []),
        'kind': 'note',
        'body': 'https://example.com/${'x' * 300}',
        'labels': ['A label that is far too long for half a phone'],
        'reminder_at': '2030-01-01T09:00',
      },
    ]));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the selection bar fits the narrowest phone', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app([_list(1, 'Shop', [('Rice', false)])]));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Shop'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('pure helpers', () {
    final now = DateTime(2026, 12, 5, 10);

    test('reminders read as the web writes them', () {
      expect(noteReminderLabel('2026-12-05T20:00', now: now), 'Today, 8:00 pm');
      expect(noteReminderLabel('2026-12-06T08:00', now: now), 'Tomorrow, 8:00 am');
      expect(noteReminderLabel('2026-12-08 18:30:00', now: now), 'Tue 8 Dec, 6:30 pm');
      expect(noteReminderLabel('2026-12-08', now: now), 'Tue 8 Dec');
      expect(noteReminderLabel('', now: now), isNull);
      expect(noteReminderLabel(null, now: now), isNull);
    });

    test('a past reminder is past; a bare date lasts the day', () {
      expect(noteReminderPast('2026-12-05T09:00', now: now), isTrue);
      expect(noteReminderPast('2026-12-05', now: now), isFalse);
      expect(noteReminderPast('2026-12-06T09:00', now: now), isFalse);
    });

    test('what is sent is the web shape', () {
      expect(noteReminderValue(DateTime(2026, 1, 2, 3, 4)), '2026-01-02T03:04');
    });

    test('a drag moves open lines and leaves ticked ones in their slots', () {
      final items = [('a', false), ('x', true), ('b', false), ('c', false)];
      final out = reorderOpenItems(items, (i) => i.$2, 2, 0); // c to the top
      expect(out.map((i) => i.$1).toList(), ['c', 'x', 'a', 'b']);
    });

    test('list tools', () {
      final items = [
        {'text': 'a', 'checked': true},
        {'text': 'b', 'checked': false},
      ];
      expect(uncheckAllNoteItems(items).every((i) => i['checked'] == false), isTrue);
      expect(deleteCheckedNoteItems(items).map((i) => i['text']), ['b']);
      expect(toggleNoteItem(items, 1)[1]['checked'], isTrue);
      expect(noteBodyToLines('one\n\n two \n'), ['one', 'two']);
      expect(noteLinesToBody(['one', ' ', 'two']), 'one\ntwo');
    });
  });
}
