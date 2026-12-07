// Search finds screens and settings as well as what is kept, forgives typos,
// and draws every kind of result the server now returns.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:safenest/search_destinations.dart';
import 'package:safenest/screens/search_screen.dart';
import 'package:safenest/session.dart';
import 'package:safenest/theme.dart';

List<String> _titles(String q, {Set<String>? allowed, bool android = true}) =>
    [for (final d in matchDestinations(q, allowed: allowed, android: android)) d.title];

void main() {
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
      expect(_titles('passwords', allowed: {'notes'}), isNot(contains('Passwords')));
      expect(_titles('tasks', allowed: {'todo'}).first, 'Tasks');
    });

    test('Android-only rows stay off iPhone', () {
      expect(_titles('updates'), contains('Check for updates'));
      expect(_titles('updates', android: false), isNot(contains('Check for updates')));
    });

    test('edit distance counts a swap as one', () {
      expect(editDistance('hdcf', 'hdfc', 1), 1);
      expect(editDistance('abc', 'xyz', 1), 2);
    });
  });

  testWidgets('new result kinds render, with why they matched', (tester) async {
    await tester.pumpWidget(ChangeNotifierProvider<Session>.value(
      value: Session(),
      child: MaterialApp(
        theme: buildTheme(const Brand(), Brightness.light),
        home: SearchScreen(onOpen: (_) {}, initialResults: const {
          'query': 'rice',
          'total': 3,
          'groups': [
            {
              'kind': 'notes', 'label': 'Notes', 'count': 1,
              'items': [
                {'id': 1, 'title': 'Shopping', 'sub': 'Checklist · 4 items',
                 'why': 'in the checklist', 'route': 'notes'}
              ]
            },
            {
              'kind': 'albums', 'label': 'Albums', 'count': 1,
              'items': [{'id': 2, 'title': 'Goa trip', 'sub': 'Album', 'route': 'gallery'}]
            },
            // Drawn as faces from /api/people, so not repeated as a group.
            {
              'kind': 'people', 'label': 'People', 'count': 1,
              'items': [{'id': 3, 'title': 'Meera', 'route': 'gallery'}]
            },
          ],
        }),
      ),
    ));
    await tester.pump();
    expect(find.text('Shopping'), findsOneWidget);
    expect(find.text('Checklist · 4 items · in the checklist'), findsOneWidget);
    expect(find.text('Goa trip'), findsOneWidget);
    expect(find.text('Meera'), findsNothing);
    expect(find.textContaining('2 results'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
