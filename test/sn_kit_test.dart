// The shared SafeNest kit (lib/widgets/sn_*.dart): each widget pumped and
// driven the way a person would — a day tapped, a name typed, a bin item
// confirmed away.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safenest/widgets/sn_banner.dart';
import 'package:safenest/widgets/sn_bin.dart';
import 'package:safenest/widgets/sn_menu.dart';
import 'package:safenest/widgets/sn_name_dialog.dart';
import 'package:safenest/widgets/sn_pickers.dart';
import 'package:safenest/widgets/sn_selection_bar.dart';

/// A button that runs [open] and records what it returned.
Widget _host(Future<Object?> Function(BuildContext) open, void Function(Object?) done) => MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(onPressed: () async => done(await open(context)), child: const Text('open')),
          ),
        ),
      ),
    );

void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(400, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  group('date picker', () {
    testWidgets('tapping a day returns that day', (t) async {
      _phone(t);
      Object? got = 'unset';
      await t.pumpWidget(_host(
        (c) => showSnDatePicker(c, initial: DateTime(2026, 3, 10), first: DateTime(2020), last: DateTime(2030)),
        (v) => got = v,
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.text('March 2026'), findsOneWidget);
      expect(find.text('Tue, 10 Mar 2026'), findsOneWidget);
      await t.tap(find.text('15'));
      await t.pumpAndSettle();
      expect(got, DateTime(2026, 3, 15));
      expect(find.text('March 2026'), findsNothing);
    });

    testWidgets('arrows change month; out-of-range days do nothing', (t) async {
      _phone(t);
      Object? got = 'unset';
      await t.pumpWidget(_host(
        (c) => showSnDatePicker(c, initial: DateTime(2026, 3, 10), first: DateTime(2026, 3, 5), last: DateTime(2026, 4, 30)),
        (v) => got = v,
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.tap(find.text('2').first); // 2 March (2 April is also on the grid): before `first`
      await t.pumpAndSettle();
      expect(got, 'unset');
      await t.tap(find.byTooltip('Next month'));
      await t.pumpAndSettle();
      expect(find.text('April 2026'), findsOneWidget);
      await t.tap(find.text('20'));
      await t.pumpAndSettle();
      expect(got, DateTime(2026, 4, 20));
    });

    testWidgets('dismissing returns null', (t) async {
      _phone(t);
      Object? got = 'unset';
      await t.pumpWidget(_host((c) => showSnDatePicker(c), (v) => got = v));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Close'));
      await t.pumpAndSettle();
      expect(got, isNull);
    });
  });

  testWidgets('time picker: hour, minute, PM, Done', (t) async {
    _phone(t);
    Object? got = 'unset';
    await t.pumpWidget(_host((c) => showSnTimePicker(c, initial: const TimeOfDay(hour: 9, minute: 0)), (v) => got = v));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.text('3'));
    await t.tap(find.text(':30'));
    await t.tap(find.text('PM'));
    await t.pump();
    expect(find.text('3:30 PM'), findsOneWidget);
    await t.tap(find.byTooltip('One minute later'));
    await t.pump();
    expect(find.text('3:31 PM'), findsOneWidget);
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    expect(got, const TimeOfDay(hour: 15, minute: 31));
  });

  testWidgets('time picker: a quick chip returns at once', (t) async {
    _phone(t);
    Object? got = 'unset';
    await t.pumpWidget(_host((c) => showSnTimePicker(c), (v) => got = v));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('Evening'));
    await t.pumpAndSettle();
    expect(got, const TimeOfDay(hour: 18, minute: 0));
  });

  testWidgets('date field shows the day in words and clears', (t) async {
    DateTime? v = DateTime(2026, 12, 5);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, set) => SnDateField(value: v, onChanged: (d) => set(() => v = d)),
        ),
      ),
    ));
    expect(find.text('Sat, 5 Dec 2026'), findsOneWidget);
    await t.tap(find.byTooltip('Clear'));
    await t.pump();
    expect(v, isNull);
    expect(find.text('Pick a date'), findsOneWidget);
  });

  group('name dialog', () {
    testWidgets('returns the trimmed name', (t) async {
      Object? got = 'unset';
      await t.pumpWidget(_host(
        (c) => showSnNameDialog(c, title: 'New folder', cta: 'Create', icon: SnNameKind.folder.icon),
        (v) => got = v,
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.text('New folder'), findsOneWidget);
      await t.enterText(find.byType(TextField), '  Tax 2026  ');
      await t.pump();
      await t.tap(find.text('Create'));
      await t.pumpAndSettle();
      expect(got, 'Tax 2026');
    });

    testWidgets('rename cannot save an unchanged name', (t) async {
      Object? got = 'unset';
      await t.pumpWidget(_host((c) => showSnNameDialog(c, title: 'Rename', initial: 'Bills', cta: 'Rename'), (v) => got = v));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      final btn = find.widgetWithText(FilledButton, 'Rename');
      expect(t.widget<FilledButton>(btn).onPressed, isNull);
      await t.enterText(find.byType(TextField), 'Bills 2');
      await t.pump();
      expect(t.widget<FilledButton>(btn).onPressed, isNotNull);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(got, isNull);
    });
  });

  group('bin', () {
    Widget bin({
      required List<SnBinItem<int>> items,
      required List<String> log,
    }) =>
        MaterialApp(
          home: Scaffold(
            body: SnBinView<int>(
              items: items,
              noun: 'file',
              onRestore: (id) async => log.add('restore $id'),
              onDeleteForever: (id) async => log.add('destroy $id'),
              onRestoreAll: () async => log.add('restore all'),
              onEmpty: () async => log.add('empty'),
            ),
          ),
        );

    final items = [
      SnBinItem(id: 1, title: 'Tax.pdf', subtitle: 'Documents', size: '2 MB', deletedAt: DateTime.now()),
      SnBinItem(id: 2, title: 'Rent.xlsx', deletedLabel: 'Deleted 3 days ago'),
    ];

    testWidgets('delete forever asks first, cancel keeps it', (t) async {
      _phone(t);
      final log = <String>[];
      await t.pumpWidget(bin(items: items, log: log));
      expect(find.text('2 files'), findsOneWidget);
      await t.tap(find.byTooltip('Delete forever').first);
      await t.pumpAndSettle();
      expect(find.text('Delete forever?'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(log, isEmpty);

      await t.tap(find.byTooltip('Delete forever').first);
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Delete forever'));
      await t.pumpAndSettle();
      expect(log, ['destroy 1']);
    });

    testWidgets('restore, restore all and empty bin', (t) async {
      _phone(t);
      final log = <String>[];
      await t.pumpWidget(bin(items: items, log: log));
      await t.tap(find.text('Restore').first);
      await t.pumpAndSettle();
      await t.tap(find.text('Restore all'));
      await t.pumpAndSettle();
      await t.tap(find.text('Empty bin'));
      await t.pumpAndSettle();
      expect(find.text('Empty the bin?'), findsOneWidget);
      await t.tap(find.text('Delete all 2'));
      await t.pumpAndSettle();
      expect(log, ['restore 1', 'restore all', 'empty']);
    });

    testWidgets('empty state', (t) async {
      _phone(t);
      await t.pumpWidget(bin(items: const [], log: []));
      expect(find.text('The bin is empty'), findsOneWidget);
      expect(find.text('Empty bin'), findsNothing);
    });
  });

  testWidgets('banner: search, New and stats', (t) async {
    _phone(t);
    var added = 0;
    String? q;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          SnModuleBanner(
            title: 'Loans',
            icon: Icons.account_balance_outlined,
            subtitle: '3 loans',
            colours: SnBannerColours.fromTone(const Color(0xFF4F46E5)),
            onNew: () => added++,
            newLabel: 'Add loan',
            onSearchChanged: (v) => q = v,
            stats: const [
              SnBannerStat(label: 'Outstanding', value: '₹12.5L'),
              SnBannerStat(label: 'Due soon', value: '2', tone: SnStatTone.warn),
            ],
          ),
          SnChipRow(children: [
            SnChip(label: 'All', count: 3, selected: true, onTap: () {}),
            const SnChip(label: 'Home', count: 0, colour: Colors.teal),
          ]),
        ]),
      ),
    ));
    expect(find.text('OUTSTANDING'), findsOneWidget);
    await t.tap(find.text('Add loan'));
    expect(added, 1);
    await t.enterText(find.byType(TextField), 'car');
    expect(q, 'car');
    expect(find.text('Home'), findsOneWidget);
  });

  testWidgets('selection bar: count, actions, close', (t) async {
    _phone(t);
    final log = <String>[];
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: const SizedBox.expand(),
        bottomNavigationBar: SnSelectionBar(
          count: 3,
          onClose: () => log.add('close'),
          onSelectAll: () => log.add('all'),
          actions: [
            SnSelAction(icon: SnActIcons.share, label: 'Share', onTap: () => log.add('share')),
            SnSelAction(icon: SnActIcons.move, label: 'Move', onTap: () => log.add('move')),
            SnSelAction(icon: SnActIcons.trash, label: 'Delete', danger: true, onTap: () => log.add('delete')),
          ],
        ),
      ),
    ));
    expect(find.text('3 selected'), findsOneWidget);
    await t.tap(find.text('Delete'));
    await t.tap(find.text('Select all'));
    await t.tap(find.byTooltip('Clear selection'));
    expect(log, ['delete', 'all', 'close']);
  });

  testWidgets('menu: returns the value and runs onTap after closing', (t) async {
    _phone(t);
    var ran = false;
    Object? got = 'unset';
    await t.pumpWidget(_host(
      (c) => showSnMenu<String>(c, title: 'Tax.pdf', items: [
        const SnMenuItem(label: 'Rename', icon: SnActIcons.rename, value: 'rename'),
        null,
        SnMenuItem(label: 'Delete', icon: SnActIcons.trash, value: 'delete', danger: true, onTap: () => ran = true),
      ]),
      (v) => got = v,
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);
    await t.tap(find.text('Delete'));
    await t.pumpAndSettle();
    expect(got, 'delete');
    expect(ran, isTrue);
  });
}
