// Expenses as a month calendar with a day popup, and the module banners'
// figures — the phone port of the web's Expenses.tsx and ModuleScreen stats.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:safenest/theme.dart';
import 'package:safenest/widgets/expense_calendar.dart';
import 'package:safenest/widgets/money_banner.dart';

final _now = DateTime(2026, 12, 5, 10);

List<Map<String, dynamic>> _rows() => [
      {'id': 1, 'kind': 'expense', 'category': 'Food', 'amount': 250, 'method': 'UPI', 'txn_date': '2026-12-05', 'note': 'Lunch'},
      {'id': 2, 'kind': 'expense', 'category': 'Transport', 'amount': 1200, 'method': 'Card', 'txn_date': '2026-12-05'},
      {'id': 3, 'kind': 'income', 'category': 'Salary', 'amount': 50000, 'txn_date': '2026-12-01'},
      {'id': 4, 'kind': 'expense', 'category': 'Rent', 'amount': 15000, 'txn_date': '2026-12-02'},
      {'id': 5, 'kind': 'expense', 'category': 'Food', 'amount': 999, 'txn_date': '2026-11-20'},
    ];

Widget _app(Widget child) => MaterialApp(theme: buildTheme(const Brand(), Brightness.light), home: child);

void main() {
  group('month totals', () {
    test('income, spent and saved count only the month on screen', () {
      final t = expenseMonthTotals(_rows(), month: DateTime(2026, 12), now: _now);
      expect(t.income, 50000);
      expect(t.spent, 16450);
      expect(t.saved, 33550);
      expect(t.savedPct, 67);
      expect(t.byCategory.first.key, 'Rent');
      expect(t.entries.first['id'], 2, reason: 'newest first, ties by id');
      expect(t.avgPerDay, closeTo(16450 / 5, 0.01), reason: 'this month: days so far');
      final d5 = t.perDay[DateTime(2026, 12, 5)]!;
      expect((d5.out, d5.inc, d5.n), (1450.0, 0.0, 2));
    });

    test('no income means no saved percentage', () {
      final t = expenseMonthTotals(_rows(), month: DateTime(2026, 11), now: _now);
      expect(t.savedPct, isNull);
      expect(t.avgPerDay, closeTo(999 / 30, 0.01), reason: 'a past month: all its days');
    });

    test('cell money is short, and categories map by keyword', () {
      expect(expenseShort(850), '₹850');
      expect(expenseShort(2400), '₹2.4k');
      expect(expenseShort(120000), '₹1.2L');
      expect(expenseCatMeta('Food & Dining').emoji, '🍔');
      expect(expenseCatMeta('Something odd').emoji, '💸');
      expect(expenseDayLabel(DateTime(2026, 12, 4), now: _now), 'Yesterday');
    });
  });

  group('module banners say what the web says', () {
    test('loans: outstanding and EMI of open loans, unpaid warns', () {
      final i = moduleBannerInfo('loans', const [
        {'outstanding': 1250000, 'emi': 25000, 'status': 'active', 'paid_this_month': false},
        {'outstanding': 99999, 'emi': 999, 'status': 'closed'},
      ]);
      expect(i.stats.map((s) => s.value), ['₹12.50L', '₹25.0K', '1 this month']);
      expect(i.stats[2].tone, isNotNull);
    });

    test('investments: gain with percentage; insurance: premium a year', () {
      final inv = moduleBannerInfo('investments', const [
        {'invested_amount': 100000, 'current_value': 110000},
      ]);
      expect(inv.stats[2].value, '+₹10.0K · 10.0%');
      final ins = moduleBannerInfo('insurance', const [
        {'premium': 1000, 'frequency': 'monthly', 'sum_assured': 500000},
      ]);
      expect(ins.stats[1].value, '₹12.0K');
      expect(ins.subtitle, '1 policy');
    });

    test('reminders, to-dos and habits count what is left', () {
      expect(
          moduleBannerInfo('reminders', const [
            {'is_done': 0, 'days': -2},
            {'is_done': 1},
          ]).stats.map((s) => s.value),
          ['1', '1', '1']);
      expect(
          moduleBannerInfo('habits', const [
            {'active_today': 1, 'done_today': 1},
            {'active_today': 1, 'done_today': 0},
          ]).stats.first.value,
          '1/2 done');
    });
  });

  testWidgets('the calendar puts each day\'s spend in its cell and a tap opens that day',
      (tester) async {
    tester.view.physicalSize = const Size(375, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    DateTime? tapped;
    await tester.pumpWidget(_app(Scaffold(
      body: ExpenseCalendar(rows: _rows(), month: DateTime(2026, 12), now: _now, onDayTap: (d) => tapped = d),
    )));
    expect(tester.takeException(), isNull);
    expect(find.text('−₹1.4k'), findsOneWidget, reason: '250 + 1200 on the 5th');
    expect(find.text('+₹50k'), findsOneWidget);
    expect(find.text('Where it went'.toUpperCase()), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('exp-day-2026-12-05')));
    expect(tapped, DateTime(2026, 12, 5));
  });

  testWidgets('the day popup lists the day, adds, edits and deletes (confirmed)', (tester) async {
    tester.view.physicalSize = const Size(375, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final live = ValueNotifier<List<Map<String, dynamic>>>(_rows());
    final saved = <(Map<String, dynamic>, Map<String, dynamic>?)>[];
    final deleted = <Object?>[];
    await tester.pumpWidget(_app(Builder(
      builder: (ctx) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => showExpenseDayPopup(
              ctx,
              date: DateTime(2026, 12, 5),
              rows: live,
              now: _now,
              onSave: (body, existing) async {
                saved.add((body, existing));
                live.value = [
                  ...live.value.where((r) => r['id'] != existing?['id']),
                  {...body, 'id': existing?['id'] ?? 99, 'amount': num.parse('${body['amount']}')},
                ];
                return null;
              },
              onDelete: (row) async {
                deleted.add(row['id']);
                live.value = live.value.where((r) => r['id'] != row['id']).toList();
                return null;
              },
            ),
            child: const Text('open'),
          ),
        ),
      ),
    )));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'the popup overflowed');

    // The day's two entries, its total, and the form.
    expect(find.text('Today · 05-12-2026'), findsOneWidget);
    expect(find.byKey(const ValueKey('exp-pop-item-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('exp-pop-item-2')), findsOneWidget);
    expect(find.text('Spent ₹1,450 · Earned ₹0'), findsOneWidget);
    expect(find.text('Add another'), findsOneWidget);

    // Add: nothing to save without an amount; then amount + category.
    final save = find.byKey(const ValueKey('exp-pop-save'));
    await tester.ensureVisible(save);
    await tester.pump();
    expect(tester.widget<FilledButton>(find.descendant(of: save, matching: find.byType(FilledButton))).onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('exp-pop-amount')), '300');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Groceries'));
    await tester.pump();
    await tester.tap(find.text('Groceries'));
    await tester.pump();
    await tester.ensureVisible(save);
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(saved.single.$1['category'], 'Groceries');
    expect(saved.single.$1['txn_date'], '2026-12-05');
    expect(saved.single.$2, isNull);
    expect(find.byKey(const ValueKey('exp-pop-item-99')), findsOneWidget, reason: 'it appears without closing');

    // Edit the first entry: the form fills in and says so.
    await tester.ensureVisible(find.byKey(const ValueKey('exp-pop-item-1')));
    await tester.pump();
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('exp-pop-item-1')), matching: find.byTooltip('Edit')));
    await tester.pump();
    expect(find.text('Edit Food'), findsOneWidget);
    expect(find.text('Save changes'), findsOneWidget);

    // Delete asks first; Cancel keeps it, Delete removes it.
    final del = find.descendant(of: find.byKey(const ValueKey('exp-pop-item-2')), matching: find.byTooltip('Delete'));
    await tester.ensureVisible(del);
    await tester.pump();
    await tester.tap(del);
    await tester.pumpAndSettle();
    expect(find.text('Delete this entry?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(deleted, isEmpty);
    await tester.ensureVisible(del);
    await tester.pump();
    await tester.tap(del);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(deleted, [2]);
    expect(find.byKey(const ValueKey('exp-pop-item-2')), findsNothing);
  });
}
