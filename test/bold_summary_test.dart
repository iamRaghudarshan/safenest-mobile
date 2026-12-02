// The numbers on the Bold+ module panels. Each one is something a person
// reads as a fact about their money or their week, so each has a test.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:safenest/theme.dart';
import 'package:safenest/widgets/bold_summary.dart';

void main() {
  // Wednesday 2 December 2026: the week runs Sun 29 Nov .. Sat 5 Dec.
  final now = DateTime(2026, 12, 2, 15);

  group('expenses', () {
    final rows = <Map<String, dynamic>>[
      {'kind': 'expense', 'category': 'Food', 'amount': 1200, 'txn_date': '2026-12-02'},
      {'kind': 'expense', 'category': 'Food', 'amount': '300', 'txn_date': '2026-12-01'},
      {'kind': 'expense', 'category': 'Rent', 'amount': 18000, 'txn_date': '2026-12-01'},
      {'kind': 'income', 'category': 'Salary', 'amount': 62000, 'txn_date': '2026-12-01'},
      // Last month: in this week's bars (Sunday 29 Nov), NOT in December's total.
      {'kind': 'expense', 'category': 'Travel', 'amount': 500, 'txn_date': '2026-11-29'},
      {'kind': 'expense', 'category': 'Bad', 'amount': 99, 'txn_date': ''},
    ];
    final s = expenseSummary(rows,
        dateField: 'txn_date', amountField: 'amount', now: now);

    test('this month only, income kept apart', () {
      expect(s.spent, 19500);
      expect(s.income, 62000);
    });

    test('categories biggest first, amounts given as text still count', () {
      expect(s.byCategory.first.key, 'Rent');
      expect(s.byCategory[1], isA<MapEntry<String, double>>());
      expect(s.byCategory[1].value, 1500);
    });

    test('the week runs Sunday to Saturday and crosses the month', () {
      expect(s.week, [500, 0, 18300, 1200, 0, 0, 0]);
    });

    test('more than four categories fold into Other', () {
      final many = [
        for (var i = 0; i < 7; i++)
          {'kind': 'expense', 'category': 'C$i', 'amount': 10 + i, 'txn_date': '2026-12-02'},
      ];
      final m = expenseSummary(many,
          dateField: 'txn_date', amountField: 'amount', now: now);
      expect(m.byCategory.length, 5);
      expect(m.byCategory.last.key, 'Other');
      expect(m.byCategory.last.value, 10 + 11 + 12);
    });
  });

  group('reminders', () {
    bool done(Map<String, dynamic> r) => r['is_done'] == 1;
    final rows = <Map<String, dynamic>>[
      {'due_date': '2026-12-02', 'is_done': 0},
      {'due_date': '2026-12-02', 'is_done': 1}, // done: not counted
      {'due_date': '2026-11-30', 'is_done': 0}, // overdue, and on this week's strip
      {'due_date': '2026-12-05', 'is_done': 0},
      {'due_date': '2026-12-20', 'is_done': 0},
    ];
    final d = dueCounts(rows, dateField: 'due_date', isDone: done, now: now);

    test('today, the next seven days, and overdue', () {
      expect(d.today, 1);
      expect(d.week, 2);
      expect(d.overdue, 1);
    });

    test('the strip marks the days that have something open', () {
      expect(d.days, [false, true, false, true, false, false, true]);
    });
  });

  testWidgets('the panels lay out on a small phone', (tester) async {
    tester.view.physicalSize = const Size(375, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final key in ['expenses', 'reminders', 'loans']) {
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(const Brand(), Brightness.light, skin: AppSkin.bold),
        home: Scaffold(
          body: BoldSummary(
            moduleKey: key,
            rows: const [
              {'kind': 'expense', 'category': 'A very long category name indeed', 'amount': 123456, 'txn_date': '2026-12-02', 'due_date': '2026-12-02', 'is_done': 0},
            ],
            dateField: key == 'expenses' ? 'txn_date' : 'due_date',
            amountField: key == 'reminders' ? null : 'amount',
            isDone: (r) => r['is_done'] == 1,
            now: now,
          ),
        ),
      ));
      expect(tester.takeException(), isNull, reason: key);
    }
  });
}
