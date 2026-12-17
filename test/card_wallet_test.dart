// Credit cards as a wallet (design C, 17 Dec 2026).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:safenest/card_filters.dart';
import 'package:safenest/widgets/card_wallet.dart';

Map<String, dynamic> _c(int id, String name, {bool paid = false, int left = 10}) => {
      'id': id, 'bank': name, 'issuer_bank': 'HDFC Bank', 'network': 'Visa', 'last4': '000$id', 'paid': paid,
      'days_left': left, 'pay_by': '2027-01-0$id', 'next_bill': '2027-01-2$id', 'last_bill': '2026-12-1$id',
      'period_from': '2026-11-1$id', 'period_to': '2026-12-1$id', 'credit_limit': 100000, 'free_days': 40,
    };

void main() {
  test('status words and colours', () {
    expect(cardStatus(_c(1, 'a', paid: true)), 'Paid');
    expect(cardStatus(_c(1, 'a', left: -1)), '1 day late · 1 Jan');
    expect(cardStatus(_c(1, 'a', left: -10)), '10 days late · 1 Jan');
    expect(cardStatus(_c(1, 'a', left: 0)), 'Due today · 1 Jan');
    expect(cardStatus(_c(1, 'a', left: 1)), 'Due tomorrow · 1 Jan');
    expect(cardStatus(_c(1, 'a', left: 5)), 'Due in 5 days · 1 Jan');
    expect(cardStatus({..._c(1, 'a', left: 5), 'pay_by': null}), 'Due in 5 days');
    expect(cardStatusInk(_c(1, 'a', left: -1)), const Color(0xFFB91C1C));
    expect(cardStatusInk(_c(1, 'a', left: 7)), const Color(0xFFC2410C));
    expect(cardStatusInk(_c(1, 'a', left: 8)), const Color(0xFF3730A3));
    expect(cardStatusInk(_c(1, 'a', paid: true)), const Color(0xFF15803D));
  });

  testWidgets('first card open; a tap on a strip opens that card; Edit and Mark paid act on the open one', (t) async {
    t.view.physicalSize = const Size(412, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final rows = [_c(1, 'Alpha', left: -3), _c(2, 'Beta', left: 4), _c(3, 'Gamma', paid: true)];
    Map<String, dynamic>? edited;
    (Map<String, dynamic>, bool)? payed;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: CardWallet(
            rows: rows,
            colourIndex: (r) => rows.indexOf(r),
            onEdit: (r) => edited = r,
            onPay: (r, {required paid}) => payed = (r, paid),
          ),
        ),
      ),
    ));
    expect(find.byKey(const ValueKey('wallet-open-1')), findsOneWidget);
    expect(find.text('3 days late · 1 Jan'), findsOneWidget);
    expect(find.byKey(const ValueKey('wallet-strip-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('wallet-strip-1')), findsNothing, reason: 'the open card shows in full, not as a strip');
    final y2 = t.getTopLeft(find.byKey(const ValueKey('wallet-strip-2'))).dy;

    await t.tap(find.byKey(const ValueKey('wallet-pay')));
    expect(payed?.$1['id'], 1);
    expect(payed?.$2, isTrue);

    await t.tap(find.byKey(const ValueKey('wallet-strip-3')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('wallet-open-3')), findsOneWidget);
    expect(find.byKey(const ValueKey('wallet-strip-1')), findsOneWidget);
    expect(t.getTopLeft(find.byKey(const ValueKey('wallet-open-3'))).dy,
        greaterThan(t.getTopLeft(find.byKey(const ValueKey('wallet-strip-2'))).dy),
        reason: 'the card opens where it sits, below Beta, not at the top');
    expect(y2, greaterThan(0));
    expect(find.text('Undo paid'), findsOneWidget, reason: 'a paid card offers Undo');
    expect(find.text('NEXT BILL'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('wallet-edit')));
    expect(edited?['id'], 3);
    await t.tap(find.byKey(const ValueKey('wallet-open-3')));
    expect(edited?['id'], 3);
  });

  testWidgets('grouped: each bank heading over its own stack', (t) async {
    t.view.physicalSize = const Size(412, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final rows = [
      {..._c(1, 'Alpha'), 'issuer_bank': 'Axis Bank'},
      {..._c(2, 'Beta'), 'issuer_bank': 'HDFC Bank'},
      {..._c(3, 'Gamma'), 'issuer_bank': 'Axis Bank'},
    ];
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: CardWallet(
            rows: rows,
            groups: groupCardsByBank(rows),
            colourIndex: (r) => rows.indexOf(r),
            onEdit: (_) {},
            onPay: (_, {required paid}) {},
          ),
        ),
      ),
    ));
    expect(find.text('Axis Bank · 2 cards'), findsOneWidget);
    expect(find.byKey(const ValueKey('wallet-open-1')), findsOneWidget);
    expect(find.text('HDFC Bank · 1 card'), findsOneWidget);
  });
}
