// The Credit cards overview (design v1, 11 Dec 2026) fits a small phone at
// large text, and its buttons act on the right card. The data is the shape
// `/api/cards/overview` returns (money.card_overview on the server).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:safenest/widgets/card_face.dart';
import 'package:safenest/widgets/cards_overview.dart';

const _data = <String, dynamic>{
  'summary': {
    'to_pay': 69950, 'to_pay_unknown': 1, 'paid': 2, 'total': 4,
    'total_limit': 850000, 'used_pct': 8, 'month': 'Dec',
  },
  'next': [
    {'id': 3, 'name': 'SBI SimplyClick Platinum ••8890', 'bank': 'SBI SimplyClick Platinum',
     'due': '2026-12-14', 'due_fmt': 'Mon 14 Dec', 'days': 3, 'amount': 21750, 'bill_fmt': '25 Nov'},
    {'id': 1, 'name': 'HDFC ••4242', 'bank': 'HDFC', 'due': '2026-12-23',
     'due_fmt': 'Wed 23 Dec', 'days': 12, 'amount': 48200, 'bill_fmt': '3 Dec'},
  ],
  'month': {
    'days': 31, 'today': 11, 'label': 'Dec 2026',
    'marks': [
      {'id': 1, 'bank': 'HDFC', 'kind': 'due', 'day': 23, 'paid': false},
      {'id': 1, 'bank': 'HDFC', 'kind': 'bill', 'day': 3, 'paid': false},
      {'id': 4, 'bank': 'Axis', 'kind': 'due', 'day': 1, 'paid': true},
    ],
  },
  'best': [
    {'id': 1, 'name': 'HDFC ••4242', 'bank': 'HDFC', 'days': 43, 'pay_by': '2027-01-23',
     'pay_by_fmt': '23 Jan', 'best_day': '2027-01-04', 'best_day_fmt': '4 Jan', 'best_days': 50,
     'estimated': false},
    {'id': 4, 'name': 'Axis ••5521', 'bank': 'Axis', 'days': 21, 'pay_by': '2027-01-01',
     'pay_by_fmt': '1 Jan', 'best_day': '2026-12-13', 'best_day_fmt': '13 Dec', 'best_days': 50,
     'estimated': true},
  ],
  'tips': [
    {'tone': 'bad', 'title': 'Pay SBI SimplyClick Platinum ••8890 by Sat 12 Dec',
     'body': 'It is due Mon 14 Dec. A bank transfer can take a working day to reach the card.'},
    {'tone': 'good', 'title': 'Pay the full ₹48,200 on HDFC',
     'body': 'Paying only the minimum (about ₹2,410) brings interest of about 3.5% a month on the whole bill.'},
  ],
};

void main() {
  test('Indian money grouping matches the server', () {
    expect(inr(300000), '₹3,00,000');
    expect(inr(48200), '₹48,200');
    expect(inr(12345678), '₹1,23,45,678');
    expect(inrShort(850000), '₹8.5L');
  });

  for (final (w, scale) in [(320.0, 1.3), (412.0, 1.0)]) {
    testWidgets('overview fits ${w.toInt()}dp at text x$scale', (tester) async {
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
                  load: () async => _data,
                  debugData: _data,
                  onPay: paid.add,
                  onOpen: opened.add,
                ),
                const CardFace(card: {
                  'bank': 'HDFC', 'last4': '4242', 'credit_limit': 300000,
                  'statement_amount': 48200, 'due_day': 23, 'bill_day': 3,
                  'next_due_fmt': '23-12-2026', 'days_until': 12,
                }),
              ]),
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('₹69,950'), findsOneWidget);
      expect(find.byKey(const ValueKey('cards-month')), findsOneWidget);
      expect(find.byKey(const ValueKey('cards-tips')), findsOneWidget);
      expect(find.textContaining('% of the'), findsOneWidget, reason: 'the card shows limit used');
      await tester.tap(find.byKey(const ValueKey('cards-next-pay')));
      expect(paid, [3], reason: 'Mark as paid acts on the bill due first');
    });
  }
}
