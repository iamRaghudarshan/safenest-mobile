import 'package:flutter_test/flutter_test.dart';
import 'package:safenest/screens/sheets_screen.dart';

void main() {
  final now = DateTime(2026, 12, 3, 12, 0);

  test('sheetAgo talks like a file list', () {
    expect(sheetAgo(now.subtract(const Duration(seconds: 20)).toIso8601String(),
        now: now), 'just now');
    expect(sheetAgo(now.subtract(const Duration(minutes: 5)).toIso8601String(),
        now: now), '5 min ago');
    expect(sheetAgo(now.subtract(const Duration(hours: 3)).toIso8601String(),
        now: now), '3 h ago');
    expect(sheetAgo(now.subtract(const Duration(hours: 30)).toIso8601String(),
        now: now), 'yesterday');
    expect(sheetAgo(DateTime(2026, 11, 12, 9).toIso8601String(), now: now),
        '12 Nov');
    expect(sheetAgo(null, now: now), '');
    expect(sheetAgo('not a date', now: now), '');
  });

  test('sheetWhyNot names the fix for each format', () {
    expect(sheetWhyNot('XLS'), contains('.xlsx'));
    expect(sheetWhyNot('ods'), contains('export'));
    expect(sheetWhyNot('pdf'), 'Can be opened from Drive');
  });
}
