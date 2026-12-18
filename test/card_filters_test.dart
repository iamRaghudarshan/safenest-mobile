// Credit cards: search, filters and group by bank (17 Dec 2026).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:safenest/card_filters.dart';
import 'package:safenest/modules.dart';
import 'package:safenest/screens/module_list_screen.dart';
import 'package:safenest/session.dart';
import 'package:safenest/theme.dart';

Map<String, dynamic> _card(int id, String name, {String? bank, String? net, String last4 = '0000',
        bool paid = false, int days = 10, String? expiry, bool expired = false, bool soon = false, num limit = 100000}) =>
    {
      'id': id, 'bank': name, 'issuer_bank': bank, 'network': net, 'last4': last4, 'paid': paid,
      'days_left': days, 'expiry': expiry, 'expired': expired, 'expires_soon': soon, 'credit_limit': limit,
      'billing_day': 10, 'due_date': '2027-01-01', 'bill_day': 10, 'due_day': 1, 'free_days': 30,
      'to_bill': 5, 'to_pay': 20,
    };

final _cards = [
  _card(1, 'HDFC Swiggy', bank: 'HDFC Bank', net: 'Mastercard', last4: '7103', days: -2),
  _card(2, 'HDFC Tata Neu', bank: 'HDFC Bank', net: 'RuPay', days: 5, expiry: '01/27', soon: true),
  _card(3, 'SBI SimplyClick', bank: 'SBI Card', net: 'Visa', paid: true, expiry: '08/24', expired: true),
  _card(4, 'Old card', days: 20, expiry: '05/30'),
];

List<int> _ids(List<Map<String, dynamic>> r) => [for (final c in r) c['id'] as int];

Widget _wrap(Widget child) => ChangeNotifierProvider<Session>(
      create: (_) => Session(),
      child: MaterialApp(theme: buildTheme(const Brand(), Brightness.light), home: child),
    );

void main() {
  test('card bank list takes the Masters banks it lacks, after its own', () {
    final out = mergeChoices(['HDFC Bank', 'ICICI Bank'], ['slice', 'hdfc bank', ' ', 'Axis Bank', 'Slice']);
    expect(out, ['HDFC Bank', 'ICICI Bank', 'Axis Bank', 'slice']);
  });

  group('filters', () {
    test('bill', () {
      expect(_ids(filterCards(_cards, const CardFilter(bill: 'overdue'))), [1]);
      expect(_ids(filterCards(_cards, const CardFilter(bill: 'week'))), [2]);
      expect(_ids(filterCards(_cards, const CardFilter(bill: 'unpaid'))), [1, 2, 4]);
      expect(_ids(filterCards(_cards, const CardFilter(bill: 'paid'))), [3]);
    });
    test('validity', () {
      expect(_ids(filterCards(_cards, const CardFilter(expiry: 'soon'))), [2]);
      expect(_ids(filterCards(_cards, const CardFilter(expiry: 'expired'))), [3]);
      expect(_ids(filterCards(_cards, const CardFilter(expiry: 'valid'))), [2, 4]);
      expect(_ids(filterCards(_cards, const CardFilter(expiry: 'none'))), [1]);
    });
    test('bank, card type and both together', () {
      expect(_ids(filterCards(_cards, const CardFilter(bank: 'HDFC Bank'))), [1, 2]);
      expect(_ids(filterCards(_cards, const CardFilter(bank: kNoBank))), [4]);
      expect(_ids(filterCards(_cards, const CardFilter(network: kNoNetwork))), [4]);
      expect(_ids(filterCards(_cards, const CardFilter(bank: 'HDFC Bank', network: 'RuPay'))), [2]);
    });
    test('search: every word, across name, bank, type and last 4', () {
      expect(_ids(filterCards(_cards, const CardFilter(query: 'hdfc 7103'))), [1]);
      expect(_ids(filterCards(_cards, const CardFilter(query: 'visa'))), [3]);
      expect(_ids(filterCards(_cards, const CardFilter(query: 'sbi card'))), [3]);
      expect(_ids(filterCards(_cards, const CardFilter(query: 'axis'))), isEmpty);
    });
    test('counts and groups: A to Z, no bank last', () {
      expect(cardCounts(_cards, cardBank, kNoBank), [('HDFC Bank', 2), ('SBI Card', 1), (kNoBank, 1)]);
      final g = groupCardsByBank(_cards);
      expect([for (final x in g) x.bank], ['HDFC Bank', 'SBI Card', kNoBank]);
      expect(g.first.limit, 200000);
      expect(g.first.toPay, 2);
    });
  });

  testWidgets('screen: Filters button, sheet, chips, group by bank, reset', (t) async {
    t.view.physicalSize = const Size(480, 2000);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_wrap(ModuleListScreen(spec: moduleByKey('cards')!, initialRows: _cards)));
    await t.pumpAndSettle();
    expect(find.text('HDFC Swiggy'), findsOneWidget);
    expect(find.text('Old card'), findsOneWidget);
    expect(find.text('Filters'), findsOneWidget);

    Future<void> open() async {
      await t.tap(find.byKey(const ValueKey('cards-filters')));
      await t.pumpAndSettle();
    }

    Future<void> close() async {
      await t.tap(find.byKey(const ValueKey('cards-show')));
      await t.pumpAndSettle();
    }

    Future<void> pick(String menu, String item) async {
      await t.tap(find.byKey(ValueKey('cards-$menu')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(ValueKey('cards-$menu-$item')));
      await t.pumpAndSettle();
    }

    await open();
    expect(find.text('Filter cards'), findsOneWidget);
    for (final h in ['Sort by', 'Bill', 'Bank', 'Card type', 'Valid thru']) {
      expect(find.text(h), findsOneWidget);
    }
    await pick('bill', 'overdue');
    expect(find.text('Show 1 card'), findsOneWidget);
    await close();
    expect(find.text('HDFC Swiggy'), findsOneWidget);
    expect(find.text('Old card'), findsNothing);
    expect(find.text('Filters · 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('cards-tag-Overdue')), findsOneWidget);

    // The chip's × removes that one filter.
    await t.tap(find.descendant(of: find.byKey(const ValueKey('cards-tag-Overdue')), matching: find.byType(Icon)).last);
    await t.pumpAndSettle();
    expect(find.text('Old card'), findsOneWidget);

    await open();
    await pick('bank', 'HDFC Bank');
    await pick('network', 'RuPay');
    await close();
    expect(find.text('HDFC Tata Neu'), findsOneWidget);
    expect(find.text('HDFC Swiggy'), findsNothing);
    expect(find.text('Filters · 2'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('cards-clear')));
    await t.pumpAndSettle();
    expect(find.text('Old card'), findsOneWidget);
    expect(find.text('Filters'), findsOneWidget);

    await open();
    await t.tap(find.byKey(const ValueKey('cards-group')));
    await t.pumpAndSettle();
    await close();
    expect(find.byKey(const ValueKey('cards-group-HDFC Bank')), findsOneWidget);
    expect(find.byKey(const ValueKey('cards-group-$kNoBank')), findsOneWidget);
    final hdfc = t.getTopLeft(find.byKey(const ValueKey('cards-group-HDFC Bank'))).dy;
    final sbi = t.getTopLeft(find.byKey(const ValueKey('cards-group-SBI Card'))).dy;
    final tata = t.getTopLeft(find.text('HDFC Tata Neu')).dy;
    expect(hdfc < tata && tata < sbi, isTrue, reason: 'HDFC cards sit under the HDFC heading');

    // Reset in the sheet clears filters and grouping.
    await open();
    await t.tap(find.byKey(const ValueKey('cards-reset')));
    await t.pumpAndSettle();
    await close();
    expect(find.byKey(const ValueKey('cards-group-HDFC Bank')), findsNothing);
  });
}
