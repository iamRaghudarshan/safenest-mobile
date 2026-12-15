// The top of the Credit Cards screen (design of 15 Dec 2026): Use today and
// Pay next fit a small phone at large text, and Mark paid acts on the right
// card. Rows are the shape `/api/cards` returns; use_today is the overview's.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:safenest/widgets/card_face.dart';
import 'package:safenest/widgets/cards_overview.dart';

Map<String, dynamic> _card(int id, String bank, int bill, int due, String lastBill, String payBy, int left,
        {bool paid = false, int toBill = 10, int toPay = 20}) =>
    {
      'id': id, 'bank': bank, 'last4': '00$id', 'credit_limit': 100000, 'bill_day': bill, 'due_day': due,
      'last_bill': lastBill, 'pay_by': payBy, 'paid': paid, 'days_left': left,
      'next_bill': '2027-01-$bill'.replaceAll(RegExp(r'-(\d)$'), '-0\$1'), 'next_due_date': payBy,
      'today_bill': '2027-01-12', 'today_due': '2027-02-01',
      'to_bill': toBill, 'to_pay': toPay, 'free_days': toBill + toPay,
    };

final _rows = [
  _card(1, 'Axis Ace', 12, 1, '2026-12-12', '2027-01-01', 17, toBill: 28, toPay: 20),
  _card(2, 'HDFC Millennia', 5, 25, '2026-12-05', '2026-12-25', 10),
  _card(3, 'Kotak League', 28, 17, '2026-11-28', '2026-12-17', 2),
  _card(4, 'SBI SimplyClick', 20, 9, '2026-11-20', '2026-12-09', -6, paid: true),
];

const _overview = <String, dynamic>{
  'use_today': {'id': 1, 'free_days': 48, 'until': '2026-12-17', 'then_id': 2, 'then_days': 49},
};

void main() {
  test('Indian money grouping matches the server', () {
    expect(inr(300000), '₹3,00,000');
    expect(inr(48200), '₹48,200');
    expect(inr(12345678), '₹1,23,45,678');
    expect(inrShort(850000), '₹8.5L');
  });

  for (final (w, scale) in [(320.0, 1.3), (412.0, 1.0)]) {
    testWidgets('Use today + Pay next fit ${w.toInt()}dp at text x$scale', (tester) async {
      tester.view.physicalSize = Size(w, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final paid = <int>[], opened = <int>[];
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: Size(w, 2400), textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                CardsOverview(
                  load: () async => _overview,
                  debugData: _overview,
                  rows: _rows,
                  onPay: paid.add,
                  onOpen: opened.add,
                ),
                CardFace(card: _rows.first, onPay: () {}),
              ]),
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('USE TODAY'), findsOneWidget);
      expect(find.text('Days till bill'), findsOneWidget);
      expect(find.text('Bill 12 Jan'), findsOneWidget);
      expect(find.text('Due 1 Feb'), findsOneWidget);
      expect(find.textContaining('HDFC Millennia gives more (49 days)'), findsOneWidget);
      // Pay next: unpaid only, soonest first.
      final order = ['Kotak League', 'HDFC Millennia', 'Axis Ace']
          .map((b) => tester.getTopLeft(find.descendant(
              of: find.byKey(const ValueKey('cards-pay-next')), matching: find.text(b))).dy)
          .toList();
      expect(order, [...order]..sort());
      expect(find.text('In 2 days'), findsOneWidget);
      expect(find.text('✓ 1 other card already paid'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('cards-pay-3')));
      expect(paid, [3], reason: 'Mark paid acts on the bill due first');
    });
  }
}
