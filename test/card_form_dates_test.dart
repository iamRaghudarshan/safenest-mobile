// The card form's bill dates (17 Dec 2026): on ADD and EDIT, picking the two
// days fills the four dates in at once; they follow the days while automatic;
// changing one makes them this bill's own; the switch puts them back.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:safenest/modules.dart';
import 'package:safenest/screens/module_list_screen.dart';
import 'package:safenest/session.dart';
import 'package:safenest/theme.dart';
import 'package:safenest/widgets/card_face.dart';
import 'package:safenest/widgets/sn_pickers.dart';

Widget _wrap(Widget child) => ChangeNotifierProvider<Session>(
      create: (_) => Session(),
      child: MaterialApp(theme: buildTheme(const Brand(), Brightness.light), home: child),
    );

Future<void> _tall(WidgetTester t) async {
  t.view.physicalSize = const Size(480, 4000);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
}

Future<void> _pickDay(WidgetTester t, int grid, int day) async {
  await t.tap(find.descendant(of: find.byType(DayGrid).at(grid), matching: find.text('$day')));
  await t.pumpAndSettle();
}

String _note(WidgetTester t) =>
    t.widget<Text>(find.descendant(of: find.byType(CardDatesNote), matching: find.byType(Text)).first).data!;

SwitchListTile _auto(WidgetTester t) =>
    t.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Automatic dates'));

void main() {
  testWidgets('add: two days fill the dates, and they follow the days', (t) async {
    await _tall(t);
    await t.pumpWidget(_wrap(ModuleListScreen(spec: moduleByKey('cards')!, initialRows: const [])));
    await t.pump();
    await t.tap(find.byIcon(Icons.add));
    await t.pumpAndSettle();

    // Nothing to show until both days are picked.
    expect(find.text('Bill dates'), findsNothing);
    await _pickDay(t, 0, 10);
    expect(find.text('Bill dates'), findsNothing);
    await _pickDay(t, 1, 30);

    expect(find.text('Bill dates'), findsOneWidget);
    expect(find.text('Bill period from'), findsOneWidget);
    expect(find.text('Statement date'), findsOneWidget);
    expect(_auto(t).value, isTrue);
    final p = cardCyclePreview(10, 30, DateTime.now());
    expect(_note(t), contains('${p['grace_days']} days from statement to due date'));
    expect(_note(t), contains('${p['cycle_days']} days in the period'));

    // Change the due day: the dates follow while automatic.
    await _pickDay(t, 1, 28);
    final q = cardCyclePreview(10, 28, DateTime.now());
    expect(_note(t), contains('${q['grace_days']} days from statement to due date'));
    expect(_auto(t).value, isTrue);
  });

  testWidgets('add: changing a date turns automatic off; the switch puts it back', (t) async {
    await _tall(t);
    await t.pumpWidget(_wrap(ModuleListScreen(spec: moduleByKey('cards')!, initialRows: const [])));
    await t.pump();
    await t.tap(find.byIcon(Icons.add));
    await t.pumpAndSettle();
    await _pickDay(t, 0, 10);
    await _pickDay(t, 1, 30);
    final p = cardCyclePreview(10, 30, DateTime.now());
    final due = DateTime.parse(p['pay_by'] as String);

    // Open the due-date picker and move it two days earlier.
    await t.tap(find.byWidgetPredicate((w) => w is SnDateField && w.label == 'Payment due date'));
    await t.pumpAndSettle();
    final later = due.subtract(const Duration(days: 2));
    expect(later.month, due.month, reason: 'test assumes the picker stays in one month');
    await t.tap(find.text('${later.day}').hitTestable().first);
    await t.pumpAndSettle();
    if (find.text('OK').evaluate().isNotEmpty) await t.tap(find.text('OK'));
    await t.pumpAndSettle();

    expect(_auto(t).value, isFalse, reason: 'a date typed by hand is this bill\'s own');
    expect(_note(t), contains('${(p['grace_days'] as int) - 2} days from statement to due date'));
    // Changing the days now must not overwrite the typed date.
    await _pickDay(t, 1, 28);
    expect(_note(t), contains('${(p['grace_days'] as int) - 2} days'));

    // Automatic on: worked out again from the current days.
    await t.tap(find.widgetWithText(SwitchListTile, 'Automatic dates'));
    await t.pumpAndSettle();
    final q = cardCyclePreview(10, 28, DateTime.now());
    expect(_auto(t).value, isTrue);
    expect(_note(t), contains('${q['grace_days']} days from statement to due date'));
  });

  testWidgets('add: card name, bank search, card type, valid thru', (t) async {
    await _tall(t);
    await t.pumpWidget(_wrap(ModuleListScreen(spec: moduleByKey('cards')!, initialRows: const [])));
    await t.pump();
    await t.tap(find.byIcon(Icons.add));
    await t.pumpAndSettle();

    expect(find.text('Card name'), findsOneWidget);
    expect(find.text('Bank'), findsOneWidget);
    expect(find.text('Card type'), findsOneWidget);
    expect(find.text('Valid thru'), findsOneWidget);
    // No card type is chosen for you.
    for (final n in ['RuPay', 'Visa', 'Mastercard']) {
      expect(find.text(n), findsOneWidget);
    }

    // Bank: open, search, pick.
    await t.tap(find.byKey(const ValueKey('search-pick')));
    await t.pumpAndSettle();
    expect(find.text('HDFC Bank'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('search-pick-query')), 'kot');
    await t.pumpAndSettle();
    expect(find.text('HDFC Bank'), findsNothing, reason: 'the list narrows as you type');
    await t.tap(find.text('Kotak Mahindra Bank'));
    await t.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('search-pick')), matching: find.text('Kotak Mahindra Bank')),
        findsOneWidget);

    // A bank not on the list can be typed.
    await t.tap(find.byKey(const ValueKey('search-pick')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('search-pick-query')), 'OneCard');
    await t.pumpAndSettle();
    await t.tap(find.text('Use "OneCard"'));
    await t.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('search-pick')), matching: find.text('OneCard')),
        findsOneWidget);

    // Valid thru: a month without a year is not enough to save.
    await t.enterText(find.widgetWithText(TextField, 'Card name'), 'Kotak League');
    await _pickDay(t, 0, 10);
    await _pickDay(t, 1, 30);
    await t.tap(find.byKey(const ValueKey('expiry-month')));
    await t.pumpAndSettle();
    await t.tap(find.text('08').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Add it'));
    await t.pumpAndSettle();
    expect(find.text('Pick both the month and the year it is valid thru'), findsOneWidget);
  });

  testWidgets('edit: the saved bill dates are shown and editable', (t) async {
    await _tall(t);
    final p = cardCyclePreview(12, 1, DateTime.now());
    await t.pumpWidget(_wrap(ModuleListScreen(spec: moduleByKey('cards')!, initialRows: [
      {
        'id': 7, 'bank': 'Axis Ace', 'last4': '4417', 'credit_limit': 120000,
        'billing_day': 12, 'due_date': '2027-01-01', 'bill_day': 12, 'due_day': 1, 'estimated': false,
        'last_bill': p['last_bill'], 'period_from': p['period_from'], 'period_to': p['period_to'],
        'pay_by': p['pay_by'], 'paid': false, 'days_left': 10, 'free_days': 30, 'to_bill': 10,
        'to_pay': 20, 'edited': false, 'cycle_auto': true,
      },
    ])));
    await t.pump();
    await t.tap(find.text('Axis Ace').last);
    await t.pumpAndSettle();

    expect(find.text("Latest bill's dates"), findsOneWidget);
    expect(_auto(t).value, isTrue);
    expect(_note(t), contains('${p['grace_days']} days from statement to due date'));
    // New bill day while automatic: the dates are worked out again.
    await _pickDay(t, 0, 15);
    final q = cardCyclePreview(15, 1, DateTime.now());
    expect(_note(t), contains('${q['grace_days']} days from statement to due date'));
  });
}
