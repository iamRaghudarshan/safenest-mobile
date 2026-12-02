import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safenest/backup.dart';
import 'package:safenest/widgets/photos_bold.dart';

void main() {
  final now = DateTime(2026, 12, 2, 18, 0);

  group('backupLineText — the one line under "Photos"', () {
    test('backed up, with the count', () {
      expect(
        backupLineText(12480, const BackupProgress(), now.subtract(
          const Duration(minutes: 5)), now: now),
        '12,480 photos · all backed up · 5 min ago',
      );
    });

    test('one photo is "photo"', () {
      expect(
        backupLineText(1, const BackupProgress(), null, now: now),
        '1 photo · not backed up yet',
      );
    });

    test('running says how many are left', () {
      expect(
        backupLineText(
          100,
          const BackupProgress(
              state: BackupState.running, total: 50, done: 10, skipped: 4),
          null,
          now: now,
        ),
        '100 photos · backing up · 36 left',
      );
    });

    test('no count yet still says the backup state', () {
      expect(
        backupLineText(null, const BackupProgress(state: BackupState.failed),
            now, now: now),
        'backup needs attention',
      );
    });
  });

  testWidgets('the options button shows how many filters are on',
      (tester) async {
    var opened = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.blue,
        body: Center(
          child: PhotoHeaderButton(
            tooltip: 'Options',
            icon: Icons.tune,
            badge: 2,
            onTap: () => opened++,
          ),
        ),
      ),
    ));
    expect(find.text('2'), findsOneWidget);
    await tester.tap(find.byTooltip('Options'));
    expect(opened, 1);
  });

  testWidgets('the search box opens focused and the arrow closes it',
      (tester) async {
    final c = TextEditingController(text: 'goa');
    var closed = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.blue,
        body: PhotoSearchField(
          controller: c,
          smart: false,
          onClose: () => closed++,
        ),
      ),
    ));
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.autofocus, isTrue);
    expect(find.byTooltip('Clear search'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('photo-search-close')));
    expect(closed, 1);
  });
}
