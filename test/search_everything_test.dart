// Search finds screens and settings as well as what is kept, forgives typos,
// and draws every kind of result the server now returns.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:safenest/memory/dictation.dart';
import 'package:safenest/search_destinations.dart';
import 'package:safenest/screens/search_screen.dart';
import 'package:safenest/session.dart';
import 'package:safenest/theme.dart';

List<String> _titles(String q, {Set<String>? allowed, bool android = true}) => [
  for (final d in matchDestinations(q, allowed: allowed, android: android))
    d.title,
];

void main() {
  _showMoreTests();
  group('Go to', () {
    test('settings by the words people use', () {
      expect(_titles('dark mode').first, 'Theme');
      expect(_titles('fingerprint').first, 'App lock');
      expect(_titles('backup').first, 'Back up this phone');
      expect(_titles('logout').first, 'Sign out');
      expect(_titles('2fa').first, 'Two-step sign-in');
      expect(_titles('change password').first, 'Change password');
      expect(_titles('wifi').first, 'Connect on home Wi-Fi');
    });

    test('modules by name and by other names', () {
      expect(_titles('photos').first, 'Photos');
      expect(_titles('excel').first, 'Sheets');
      expect(_titles('emi').first, 'Loans');
      expect(_titles('diary').first, 'Life memory');
      expect(_titles('pho').first, 'Photos'); // still typing
    });

    test('typos still find it', () {
      expect(_titles('pasword'), contains('Change password'));
      expect(_titles('insurence').first, 'Insurance');
      expect(_titles('notificatons').first, 'Notifications');
    });

    test('every word must match, and nonsense finds nothing', () {
      expect(_titles('zzqx'), isEmpty);
      expect(_titles('dark loans'), isEmpty);
      expect(_titles(''), isEmpty);
      expect(_titles('the my'), isEmpty);
    });

    test('a barred module is never offered; the todo key maps', () {
      expect(
        _titles('passwords', allowed: {'notes'}),
        isNot(contains('Passwords')),
      );
      expect(_titles('tasks', allowed: {'todo'}).first, 'Tasks');
    });

    test('Android-only rows stay off iPhone', () {
      expect(_titles('updates'), contains('Check for updates'));
      expect(
        _titles('updates', android: false),
        isNot(contains('Check for updates')),
      );
    });

    test('edit distance counts a swap as one', () {
      expect(editDistance('hdcf', 'hdfc', 1), 1);
      expect(editDistance('abc', 'xyz', 1), 2);
    });
  });

  testWidgets('results: top card, groups, why, people not repeated, mic', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<Session>.value(
        value: Session(),
        child: MaterialApp(
          theme: buildTheme(const Brand(), Brightness.light),
          home: SearchScreen(
            onOpen: (_) {},
            dictation: FakeDictation(),
            initialResults: const {
              'query': 'rice',
              'total': 4,
              'groups': [
                {
                  'kind': 'notes',
                  'label': 'Notes',
                  'count': 2,
                  'items': [
                    {
                      'id': 1,
                      'title': 'Shopping',
                      'sub': 'Checklist · 4 items',
                      'why': 'in the checklist',
                      'route': 'notes',
                    },
                    {
                      'id': 4,
                      'title': 'Rice recipes',
                      'sub': 'Cooking',
                      'why': 'in the note',
                      'route': 'notes',
                    },
                  ],
                },
                {
                  'kind': 'expenses',
                  'label': 'Expenses',
                  'count': 1,
                  'items': [
                    {
                      'id': 2,
                      'title': 'Groceries',
                      'sub': 'Rice and dal',
                      'amount': 124500,
                      'route': 'expenses',
                    },
                  ],
                },
                // Drawn as faces from /api/people, so not repeated as a group.
                {
                  'kind': 'people',
                  'label': 'People',
                  'count': 1,
                  'items': [
                    {'id': 3, 'title': 'Meera', 'route': 'gallery'},
                  ],
                },
              ],
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('search-top-result')), findsOneWidget);
    expect(find.text('Top result · Note'), findsOneWidget);
    expect(find.text('Shopping'), findsOneWidget); // once: not repeated below
    expect(find.text('in the note'), findsOneWidget);
    expect(find.text('₹1,24,500'), findsOneWidget);
    expect(find.text('Meera'), findsNothing);
    expect(find.byKey(const Key('search-mic')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('rupees use Indian grouping', () {
    expect(fmtRupees(950), '₹950');
    expect(fmtRupees(2450), '₹2,450');
    expect(fmtRupees(124500), '₹1,24,500');
    expect(fmtRupees(12345678), '₹1,23,45,678');
  });
}

Map<String, dynamic> _expenses(int shown, int count) => {
  'query': 'bill',
  'total': count,
  'groups': [
    {
      'kind': 'expenses',
      'label': 'Expenses',
      'count': count,
      'items': [
        for (var i = 0; i < shown; i++)
          {
            'id': i + 1,
            'title': 'Bill $i',
            'amount': 100 + i,
            'route': 'expenses',
          },
      ],
    },
  ],
};

final _page = find.byWidgetPredicate(
  (w) => w is ListView && w.scrollDirection == Axis.vertical,
);

void _showMoreTests() {
  Future<List<String>> pump(
    WidgetTester tester,
    Map<String, dynamic> first,
    Map<String, dynamic> Function(int limit) answer,
  ) async {
    final asked = <String>[];
    tester.view.physicalSize = const Size(393, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<Session>.value(
        value: Session(),
        child: MaterialApp(
          theme: buildTheme(const Brand(), Brightness.light),
          home: SearchScreen(
            onOpen: (_) {},
            dictation: FakeDictation(),
            initialResults: first,
            initialFilter: 'money',
            fetch: (path, q) async {
              asked.add(q['limit'] ?? '');
              return answer(int.parse(q['limit'] ?? '6'));
            },
          ),
        ),
      ),
    );
    await tester.pump();
    return asked;
  }

  testWidgets('Show more asks for twice as many and the list grows', (
    tester,
  ) async {
    final asked = await pump(
      tester,
      _expenses(25, 70),
      (n) => _expenses(n.clamp(0, 70), 70),
    );
    final more = find.byKey(const Key('search-more-expenses'));
    await tester.dragUntilVisible(more, _page, const Offset(0, -300));
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(asked, ['50']);
    await tester.dragUntilVisible(
      find.text('Bill 49'),
      _page,
      const Offset(0, -300),
    );
    expect(find.text('Bill 49'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an answer no longer than before stops offering more', (
    tester,
  ) async {
    await pump(
      tester,
      _expenses(25, 70),
      (n) => _expenses(25, 70),
    ); // an older server
    final more = find.byKey(const Key('search-more-expenses'));
    await tester.dragUntilVisible(more, _page, const Offset(0, -300));
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(more, findsNothing);
    expect(find.text('Showing the best 25 of 70'), findsOneWidget);
  });
}
