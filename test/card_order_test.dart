import 'package:flutter_test/flutter_test.dart';
import 'package:safenest/screens/module_list_screen.dart';

void main() {
  final rows = <Map<String, dynamic>>[
    {'id': 1, 'bank': 'HDFC', 'days_left': 14, 'free_days': 45},
    {'id': 2, 'bank': 'IndusInd', 'days_left': 4, 'free_days': 35},
    {'id': 3, 'bank': 'SBI', 'days_left': 1, 'free_days': 20, 'paid_this_month': true},
  ];
  List<int> ids(List<Map<String, dynamic>> xs) => [for (final x in xs) x['id'] as int];

  test('Due soonest puts the nearest unpaid bill first and paid cards last', () {
    expect(ids(orderCardRows(rows, 'due')), [2, 1, 3]);
  });
  test('Most free days puts the best card to spend on first', () {
    expect(ids(orderCardRows(rows, 'free')), [1, 2, 3]);
  });
  test('ties keep the server order and the input is not changed', () {
    final tie = [
      <String, dynamic>{'id': 1, 'free_days': 30},
      <String, dynamic>{'id': 2, 'free_days': 30},
    ];
    expect(ids(orderCardRows(tie, 'free')), [1, 2]);
    expect(ids(rows), [1, 2, 3]);
  });
}
