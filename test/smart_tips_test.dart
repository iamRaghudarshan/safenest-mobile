// The smart features' phone widgets, fed canned server answers.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safenest/screens/vault_screen.dart' show strongPassword;
import 'package:safenest/widgets/smart_tips.dart';

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)));

void main() {
  testWidgets('expense insights show the forecast, an unusual category and repeat payments', (t) async {
    await t.pumpWidget(_host(ExpenseInsights(load: () async => {
          'outlook': {
            'spent': 18420, 'forecast': 31900, 'usual': 27500, 'months_compared': 6,
            'unusual': [{'category': 'Transport', 'so_far': 4500, 'usual': 2000}],
          },
          'recurring': [
            {'key': 'netflix', 'merchant': 'Netflix premium', 'every': 'monthly', 'amount': 649,
             'usual': 499, 'per_month': 649, 'next_due': '2027-01-05', 'went_up': true},
            {'key': 'lic', 'merchant': 'LIC premium', 'every': 'yearly', 'amount': 12000,
             'usual': 12000, 'per_month': 1000, 'next_due': '2027-03-10', 'went_up': false},
          ],
          'recurring_per_month': 1649,
        })));
    await t.pumpAndSettle();
    expect(find.textContaining('by month end'), findsOneWidget);
    expect(find.textContaining('2.3× your usual'), findsOneWidget);
    expect(find.text('Netflix premium'), findsOneWidget);
    expect(find.textContaining('up from ₹499'), findsOneWidget);
    expect(find.textContaining('₹1,000 a month'), findsOneWidget); // the yearly one, per month
  });

  testWidgets('nothing at all when the server cannot be reached', (t) async {
    await t.pumpWidget(_host(ExpenseInsights(load: () async => throw Exception('offline'))));
    await t.pumpAndSettle();
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('pay-off order needs two loans and opens the one tapped', (t) async {
    int? opened;
    await t.pumpWidget(_host(PayoffOrder(
      load: () async => {'order': [
        {'id': 7, 'lender': 'Bajaj', 'rate': 14, 'outstanding': 200000, 'saves_per_10k': 3940},
        {'id': 3, 'lender': 'HDFC', 'rate': 8.5, 'outstanding': 1840000, 'saves_per_10k': 26100},
      ]},
      onOpen: (id) => opened = id,
    )));
    await t.pumpAndSettle();
    expect(find.text('PAY OFF FIRST'), findsOneWidget);
    await t.tap(find.text('HDFC'));
    expect(opened, 3);

    await t.pumpWidget(_host(PayoffOrder(
        key: const ValueKey('one-loan'),
        load: () async => {'order': [{'id': 1, 'lender': 'Only', 'rate': 9, 'outstanding': 1}]}, onOpen: (_) {})));
    await t.pumpAndSettle();
    expect(find.text('PAY OFF FIRST'), findsNothing);
  });

  testWidgets('prepay planner shows what a prepayment saves', (t) async {
    String? mode;
    await t.pumpWidget(_host(PrepayPlanner(load: (m, n) async {
      mode = m;
      return {'interest_saved': 486000, 'months_saved': 43, 'months_after': 89};
    })));
    await t.enterText(find.byKey(const ValueKey('prepay-amount')), '500000');
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(mode, 'lump');
    expect(find.text('₹4,86,000 interest saved'), findsOneWidget);
    expect(find.textContaining('3 yr 7 mo earlier'), findsOneWidget);
  });

  testWidgets('best card names the card and says when the statement day is a guess', (t) async {
    await t.pumpWidget(_host(BestCardTip(load: () async => {'cards': [
          {'id': 1, 'bank': 'ICICI', 'last4': '4021', 'days': 48, 'due': '2027-01-25', 'best_day': '2027-01-06', 'estimated': true},
          {'id': 2, 'bank': 'SBI', 'last4': '8810', 'days': 21, 'due': '2026-12-29', 'best_day': '2026-12-16', 'estimated': true},
        ]})));
    await t.pumpAndSettle();
    expect(find.text('Use ICICI ••4021 today'), findsOneWidget);
    expect(find.textContaining('best day to buy'), findsOneWidget);
    expect(find.textContaining('about 20 days before'), findsOneWidget);
  });

  testWidgets('password health lists weak and reused items by name, never a password', (t) async {
    int? opened;
    await t.pumpWidget(_host(PasswordHealthCard(
      load: () async => {
        'score': 50, 'checked': 4, 'weak': 1, 'reused': 2,
        'items': [
          {'id': 1, 'title': 'Netbanking', 'score': 0, 'label': 'Very weak', 'reasons': ['A common password'], 'reused_with': []},
          {'id': 2, 'title': 'Gmail', 'score': 3, 'label': 'Good', 'reasons': [], 'reused_with': [3]},
          {'id': 3, 'title': 'Amazon', 'score': 3, 'label': 'Good', 'reasons': [], 'reused_with': [2]},
          {'id': 4, 'title': 'Wi-Fi', 'score': 4, 'label': 'Strong', 'reasons': [], 'reused_with': []},
        ],
      },
      onOpen: (id) => opened = id,
    )));
    await t.pumpAndSettle();
    expect(find.text('1 of 4 passwords are fine'), findsOneWidget);
    expect(find.text('Same as Amazon'), findsOneWidget);
    expect(find.text('Wi-Fi'), findsNothing); // a fine one is not listed
    await t.tap(find.text('Netbanking'));
    expect(opened, 1);
  });

  testWidgets('plain-words chips show what will be saved', (t) async {
    await t.pumpWidget(_host(const PlainWordChips(parsed: {
      'title': 'Pay rent', 'due_date': '2027-01-05', 'due_time': '10:00', 'recurrence': 'monthly',
      'priority': null, 'found': ['every 5th', '10am'],
    })));
    expect(find.textContaining('10:00 am'), findsOneWidget);
    expect(find.text('↻ Repeats monthly'), findsOneWidget);
    expect(find.textContaining('Saves as “Pay rent”'), findsOneWidget);
  });

  test('strong passwords are long, varied and never repeat', () {
    final a = strongPassword(), b = strongPassword();
    expect(a.length, 16);
    expect(a, isNot(b));
    expect(RegExp(r'[0O1l]').hasMatch(a + b), isFalse);
  });
}
