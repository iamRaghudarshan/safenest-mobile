// The credit card face (option A, 16 Dec 2026) and its colours, which go by
// the card's position in the list in the web app's order (SKINS in
// frontend/src/screens/Cards.tsx).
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
  test('colours go by position, in the web app order, and repeat after six', () {
    expect(gradientAt(0), const [Color(0xFF6D28D9), Color(0xFFC026D3)]);
    expect(gradientAt(1), const [Color(0xFF1E3A8A), Color(0xFF0284C7)]);
    expect(inkAt(0), const Color(0xFF7C3AED));
    expect(inkAt(1), const Color(0xFF2563EB));
    expect(gradientAt(6), gradientAt(0));
    final six = [for (var i = 0; i < 6; i++) inkAt(i)];
    expect(six.toSet().length, 6, reason: 'two of the first six cards must never share a colour');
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
    testWidgets('serial, limit, bill and due days, free-days split, status', (tester) async {
      var paid = 0;
      await _pump(tester, CardFace(card: _row, index: 1, best: true, onPay: () => paid++));
      expect(tester.takeException(), isNull);
      expect(find.text('2'), findsOneWidget, reason: 'serial number is index + 1');
      expect(find.text('Axis Ace'), findsOneWidget);
      expect(find.text('BEST TODAY'), findsOneWidget);
      expect(find.text('Limit ₹1,20,000'), findsOneWidget);
      expect(find.textContaining('Bill 12th'), findsOneWidget);
      expect(find.textContaining('Due 1st'), findsOneWidget);
      expect(find.text('Due in 17 days'), findsOneWidget);
      expect(find.textContaining('till bill'), findsOneWidget);
      expect(find.textContaining('free days'), findsOneWidget);
      expect(find.textContaining('Pay by 1 Jan'), findsOneWidget);
      await tester.tap(find.text('Mark paid'));
      expect(paid, 1);
    });

    testWidgets('a paid card looks forward and offers Undo', (tester) async {
      await _pump(tester, CardFace(card: {..._row, 'paid': true, 'next_due_date': '2027-02-01'}, onPay: () {}));
      expect(find.text('✓ Paid'), findsOneWidget);
      expect(find.textContaining('Next bill 12 Jan'), findsOneWidget);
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
      expect(find.textContaining('free days'), findsNothing);
    });

    for (final (w, s) in [(320.0, 1.3), (412.0, 1.0)]) {
      testWidgets('a long bank name fits ${w.toInt()}dp at text x$s', (tester) async {
        await _pump(tester, CardFace(
          card: {..._row, 'bank': 'Housing Development Finance Corporation Bank Limited',
            'credit_limit': 12500000, 'days_left': -6},
          best: true,
          onPay: () {},
        ), w: w, scale: s);
        expect(tester.takeException(), isNull);
        expect(find.textContaining('6 days late'), findsOneWidget);
      });
    }
  });
}
