// The credit card face (design of 15 Dec 2026), and the hash that decides its
// colour.
//
// THE COLOUR IS DERIVED FROM THE BANK NAME, not stored, so the same card is the
// same colour on the laptop and the phone. That only holds if the two hashes
// agree exactly — JavaScript's `(h * 31 + c) >>> 0` wraps at 32 bits while a
// Dart int is 64 — and the seven colours are in the web app's order
// (SKINS in frontend/src/screens/Cards.tsx).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:safenest/theme.dart';
import 'package:safenest/widgets/card_face.dart';

/// A row as `/api/cards` returns it: Axis-like, bill 12th, due 1st, on 15 Dec.
const _row = <String, dynamic>{
  'id': 1, 'bank': 'Axis Ace', 'last4': '4417', 'credit_limit': 120000,
  'bill_day': 12, 'due_day': 1, 'estimated': false,
  'last_bill': '2026-12-12', 'pay_by': '2027-01-01', 'paid': false, 'days_left': 17,
  'next_bill': '2027-01-12', 'next_due_date': '2027-01-01',
  'today_bill': '2027-01-12', 'today_due': '2027-02-01',
  'to_bill': 28, 'to_pay': 20, 'free_days': 48,
  'paid_this_month': false, 'days_until': 17,
};

Future<void> _pump(WidgetTester tester, Widget child, {double w = 360, double scale = 1}) async {
  tester.view.physicalSize = Size(w, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildTheme(const Brand(), Brightness.light),
    home: MediaQuery(
      data: MediaQueryData(size: Size(w, 800), textScaler: TextScaler.linear(scale)),
      child: Scaffold(body: Padding(padding: const EdgeInsets.all(12), child: child)),
    ),
  ));
  await tester.pump();
}

void main() {
  group('gradientFor matches the web app byte for byte', () {
    // bank -> index into the seven, per the JS implementation.
    const expected = <String, int>{
      'HDFC Bank': 1, 'ICICI Bank': 4, 'State Bank of India': 1, 'Axis Bank': 5,
      'Kotak Mahindra': 1, 'Punjab National Bank': 2, 'Yes Bank': 0,
      'IDFC First': 3, 'Other': 6, 'card': 5,
    };
    // The web's SKINS, in order: gradient from, to.
    const gradients = <List<Color>>[
      [Color(0xFF5B21B6), Color(0xFFA21CAF)],
      [Color(0xFF1E3A8A), Color(0xFF0369A1)],
      [Color(0xFF9F1239), Color(0xFFEA580C)],
      [Color(0xFF115E59), Color(0xFF15803D)],
      [Color(0xFF78350F), Color(0xFFB45309)],
      [Color(0xFF334155), Color(0xFF0F172A)],
      [Color(0xFF4338CA), Color(0xFF7C3AED)],
    ];
    expected.forEach((bank, index) {
      test('$bank picks colour $index', () {
        expect(gradientFor(bank), gradients[index],
            reason: 'a mismatch means the card is one colour on the laptop and another on the phone');
      });
    });
    test('an empty name falls back to "card"', () {
      expect(gradientFor(''), gradients[5]);
    });
  });

  test('ordinal reads like a date', () {
    for (final (n, s) in [(1, '1st'), (2, '2nd'), (3, '3rd'), (4, '4th'), (11, '11th'),
        (12, '12th'), (13, '13th'), (21, '21st'), (22, '22nd'), (31, '31st')]) {
      expect(ordinal(n), s);
    }
  });

  test('dates read as calendar days, labels start with a capital', () {
    expect(dayMonth('2027-01-12'), '12 Jan');
    expect(dayMonth('2028-02-29'), '29 Feb');
    expect(dayMonth(null), '—');
    expect(inDays(5), 'In 5 days');
    expect(inDays(1), 'Tomorrow');
    expect(inDays(0), 'Today');
    expect(inDays(-1), '1 day late');
    expect(inDays(-3), '3 days late');
  });

  group('the card carries everything on its face', () {
    testWidgets('limit, bill and due with next dates, free-days split, status', (tester) async {
      var paid = 0;
      await _pump(tester, CardFace(card: _row, onPay: () => paid++));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Axis Ace'), findsOneWidget);
      expect(find.text('₹1,20,000'), findsOneWidget);
      expect(find.text('12th'), findsOneWidget);
      expect(find.text('12 Jan'), findsOneWidget, reason: 'next bill');
      expect(find.text('1st'), findsOneWidget);
      expect(find.text('1 Jan'), findsOneWidget, reason: 'next due while unpaid');
      expect(find.text('28'), findsOneWidget);
      expect(find.text('20'), findsOneWidget);
      expect(find.text('48'), findsOneWidget);
      expect(find.text('Till bill'), findsOneWidget);
      expect(find.text('Free days'), findsOneWidget);
      expect(find.text('Pay by 1 Jan · In 17 days'), findsOneWidget);
      await tester.tap(find.text('Mark paid'));
      expect(paid, 1);
    });

    testWidgets('a paid card looks forward and offers Undo', (tester) async {
      await _pump(tester, CardFace(card: {..._row, 'paid': true, 'next_due_date': '2027-02-01'}, onPay: () {}));
      expect(find.text('✓ Paid · Next bill 12 Jan'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
    });

    testWidgets('an estimated bill date says so', (tester) async {
      await _pump(tester, CardFace(card: {..._row, 'estimated': true}));
      expect(find.textContaining('worked out as 20 days before due'), findsOneWidget);
      expect(find.text('Mark paid'), findsNothing, reason: 'nothing to press without a handler');
    });

    testWidgets('an older server row with no cycle still lays out', (tester) async {
      await _pump(tester, const CardFace(card: {'bank': 'HDFC', 'due_day': 5, 'days_until': 3, 'next_due': '2026-12-18'}));
      expect(tester.takeException(), isNull);
      expect(find.text('Free days'), findsNothing);
    });

    for (final (w, s) in [(320.0, 1.3), (412.0, 1.0)]) {
      testWidgets('a long bank name fits ${w.toInt()}dp at text x$s', (tester) async {
        await _pump(tester, CardFace(
          card: {..._row, 'bank': 'Housing Development Finance Corporation Bank Limited',
            'credit_limit': 12500000, 'days_left': -6},
          onPay: () {},
        ), w: w, scale: s);
        expect(tester.takeException(), isNull);
        expect(find.textContaining('6 days late'), findsOneWidget);
      });
    }
  });
}
