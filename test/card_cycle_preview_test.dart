// The card form's cycle preview, checked on the same dates as the server's
// tests/test_card_cycle.py BillingPeriod, so phone and server agree.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:safenest/widgets/card_face.dart';

void main() {
  test('period is the day after the last statement to the statement', () {
    final p = cardCyclePreview(12, 1, DateTime(2026, 12, 17));
    expect(p['period_from'], '2026-11-13');
    expect(p['period_to'], '2026-12-12');
    expect(p['cycle_days'], 30);
    expect(p['pay_by'], '2027-01-01');
    expect(p['grace_days'], 20);
    expect([p['free_min'], p['free_max']], [20, 50]);
  });

  test('a 31st statement day falls on the month end', () {
    final p = cardCyclePreview(31, 20, DateTime(2027, 3, 5));
    expect([p['period_from'], p['period_to'], p['cycle_days']], ['2027-02-01', '2027-02-28', 28]);
    final q = cardCyclePreview(31, 20, DateTime(2027, 4, 5));
    expect([q['period_from'], q['period_to'], q['cycle_days']], ['2027-03-01', '2027-03-31', 31]);
  });

  test('30-day, leap and ordinary February months', () {
    final a = cardCyclePreview(31, 20, DateTime(2027, 5, 5));
    expect([a['period_from'], a['period_to'], a['cycle_days']], ['2027-04-01', '2027-04-30', 30]);
    final b = cardCyclePreview(30, 20, DateTime(2028, 3, 5));
    expect([b['period_from'], b['period_to'], b['cycle_days'], b['grace_days']],
        ['2028-01-31', '2028-02-29', 30, 20]);
    expect(cardCyclePreview(15, 5, DateTime(2027, 2, 20))['grace_days'], 18);
    expect(cardCyclePreview(15, 5, DateTime(2027, 3, 20))['grace_days'], 21);
    expect(cardCyclePreview(15, 5, DateTime(2028, 2, 20))['grace_days'], 19);
  });

  test('every week of 2024-2040, every statement day', () {
    int monthLen(DateTime d) => DateTime.utc(d.year, d.month + 1, 0).day;
    DateTime p(Object? s) => DateTime.parse('$s');
    bool stmtOn(DateTime d, int bill) => d.day == (bill < monthLen(d) ? bill : monthLen(d));
    for (var day = DateTime(2024, 1, 1); day.year <= 2040; day = DateTime(day.year, day.month, day.day + 7)) {
      for (var bill = 1; bill <= 31; bill++) {
        for (final due in const [1, 5, 18, 28, 31]) {
          if (due == bill) continue;
          final c = cardCyclePreview(bill, due, day);
          final to = p(c['period_to']), from = p(c['period_from']), pay = p(c['pay_by']);
          final today = DateTime.utc(day.year, day.month, day.day);
          final why = '$day bill $bill due $due';
          expect(stmtOn(to, bill) && !to.isAfter(today), isTrue, reason: why);
          expect(stmtOn(from.subtract(const Duration(days: 1)), bill), isTrue, reason: why);
          expect(c['cycle_days'] as int, inInclusiveRange(28, 31), reason: why);
          expect(pay.day, due < monthLen(pay) ? due : monthLen(pay), reason: why);
          expect(c['grace_days'] as int, inInclusiveRange(1, 31), reason: why);
        }
      }
    }
  });

  test('statement day itself closes the period', () {
    expect(cardCyclePreview(12, 1, DateTime(2026, 12, 12))['period_to'], '2026-12-12');
  });

  testWidgets('preview warns when the gap is too short', (t) async {
    await t.pumpWidget(const MaterialApp(
        home: Scaffold(body: CardCyclePreview(billDay: 12, dueDay: 20, ink: Colors.pink))));
    expect(find.text('BILL PERIOD'), findsOneWidget);
    expect(find.textContaining('Only 8 days'), findsOneWidget);
  });
}
