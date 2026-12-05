// Days / Months / Years — the Media timeline's grouping (media_group.dart),
// the phone half of the web's GroupSwitch + PhotoTimeline `group` prop.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:safenest/offline/store.dart';
import 'package:safenest/screens/gallery_screen.dart';
import 'package:safenest/screens/photos_home.dart';
import 'package:safenest/session.dart';
import 'package:safenest/theme.dart';
import 'package:safenest/widgets/media_group.dart';
import 'package:safenest/widgets/photos_bold.dart';

typedef _It = ({int id, DateTime? at});

final _items = <_It>[
  (id: 1, at: DateTime(2026, 12, 5, 9)),
  (id: 2, at: DateTime(2026, 12, 5, 8)),
  (id: 3, at: DateTime(2026, 12, 1)),
  (id: 4, at: DateTime(2026, 10, 20)),
  (id: 5, at: DateTime(2025, 3, 2)),
  (id: 6, at: null),
];

List<List<int>> _ids(List<MediaBucket<_It>> b) =>
    [for (final g in b) [for (final i in g.items) i.id]];

void main() {
  group('groupByDate', () {
    test('days: one bucket per calendar day, newest first, undated last', () {
      final b = groupByDate<_It>(_items, (i) => i.at, MediaGroup.day);
      expect(_ids(b), [[1, 2], [3], [4], [5], [6]]);
      expect(b.last.undated, isTrue);
    });

    test('months merge the days of one month', () {
      final b = groupByDate<_It>(_items, (i) => i.at, MediaGroup.month);
      expect(_ids(b), [[1, 2, 3], [4], [5], [6]]);
      expect(b.first.key, DateTime(2026, 12));
    });

    test('years merge the months of one year', () {
      final b = groupByDate<_It>(_items, (i) => i.at, MediaGroup.year);
      expect(_ids(b), [[1, 2, 3, 4], [5], [6]]);
    });

    test('oldest first reverses the buckets, undated first', () {
      final b = groupByDate<_It>(_items, (i) => i.at, MediaGroup.year,
          oldestFirst: true);
      expect(_ids(b), [[6], [5], [1, 2, 3, 4]]);
    });

    test('nothing is dropped, whatever the grouping', () {
      for (final g in MediaGroup.values) {
        final b = groupByDate<_It>(_items, (i) => i.at, g);
        expect(b.fold<int>(0, (n, x) => n + x.items.length), _items.length);
      }
    });
  });

  group('labels, worded as the web words them', () {
    final now = DateTime(2026, 12, 5, 18);
    test('days', () {
      expect(mediaGroupLabel(DateTime(2026, 12, 5), MediaGroup.day, now: now), 'Today');
      expect(mediaGroupLabel(DateTime(2026, 12, 4), MediaGroup.day, now: now), 'Yesterday');
      expect(mediaGroupLabel(DateTime(2026, 12, 1), MediaGroup.day, now: now), 'Tue, 1 December');
      expect(mediaGroupLabel(DateTime(2025, 3, 2), MediaGroup.day, now: now), 'Sun, 2 March 2025');
    });
    test('months and years', () {
      expect(mediaGroupLabel(DateTime(2026, 12), MediaGroup.month, now: now), 'December · this month');
      expect(mediaGroupLabel(DateTime(2026, 10), MediaGroup.month, now: now), 'October 2026');
      expect(mediaGroupLabel(DateTime(2026), MediaGroup.year, now: now), '2026 · this year');
      expect(mediaGroupLabel(DateTime(2025), MediaGroup.year, now: now), '2025');
      expect(mediaGroupLabel(DateTime.fromMillisecondsSinceEpoch(0), MediaGroup.year, now: now), 'No date');
    });
    test('the photo / video mix', () {
      expect(mediaMixLabel(1312, 14), '1,312 photos · 14 videos');
      expect(mediaMixLabel(1, 0), '1 photo');
      expect(mediaMixLabel(0, 1), '1 video');
    });
    test('the banner count line', () {
      expect(mediaCountLine(null, null), isNull);
      expect(mediaCountLine(0, 0), 'No photos yet');
      expect(mediaCountLine(1290, 56), '1,234 photos · 56 videos');
    });
  });

  group('the choice is remembered', () {
    test('under the web key, and unknown values fall back to days', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await MediaGroupPref.load(), MediaGroup.day);
      await MediaGroupPref.save(MediaGroup.year);
      final p = await SharedPreferences.getInstance();
      expect(p.getString('gallery.group'), 'year');
      expect(await MediaGroupPref.load(), MediaGroup.year);
      expect(MediaGroupPref.parse('weeks'), MediaGroup.day);
    });
  });

  group('the Media screen in Bold+', () {
    for (final w in [320.0, 360.0, 412.0]) {
      testWidgets('the banner, switch and grid lay out at ${w.toInt()}pt',
          (tester) async {
        SharedPreferences.setMockInitialValues({'gallery.group': 'month'});
        tester.view.physicalSize = Size(w, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MultiProvider(
          providers: [
            ChangeNotifierProvider<Session>(create: (_) => Session()),
            Provider<OfflineStore>(create: (_) => OfflineStore()),
          ],
          child: MaterialApp(
            theme: buildTheme(const Brand(), Brightness.light,
                skin: AppSkin.bold),
            home: const PhotosHome(),
          ),
        ));
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('media-banner')), findsOneWidget);
        expect(find.byTooltip('Bin'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('photo-search')));
        await tester.pump();
        expect(find.byKey(const ValueKey('photo-search-close')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('the widgets', () {
    Widget wrap(Widget w) => MaterialApp(
        theme: buildTheme(const Brand(), Brightness.light),
        home: Scaffold(body: Center(child: w)));

    testWidgets('the switch reports the tapped grouping', (tester) async {
      MediaGroup? got;
      await tester.pumpWidget(wrap(MediaGroupSwitch(
          value: MediaGroup.day, onChanged: (g) => got = g)));
      expect(find.text('Days'), findsOneWidget);
      await tester.tap(find.text('Years'));
      expect(got, MediaGroup.year);
    });

    testWidgets('a heading selects its whole group, then offers Deselect',
        (tester) async {
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(const Brand(), Brightness.light),
        home: Scaffold(
          body: CustomScrollView(slivers: [
            SliverPersistentHeader(
              pinned: true,
              delegate: GalleryStickyHeader(
                day: DateTime(2025),
                group: MediaGroup.year,
                count: 214,
                videos: 4,
                allSelected: false,
                onToggle: () => taps++,
              ),
            ),
          ]),
        ),
      ));
      expect(find.text('2025'), findsOneWidget);
      expect(find.text('210 photos · 4 videos'), findsOneWidget);
      await tester.tap(find.text('Select all 214'));
      expect(taps, 1);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(wrap(SizedBox(
        width: 360,
        child: MediaGroupHeader(
          label: '2025',
          group: MediaGroup.year,
          count: 214,
          allSelected: true,
          onToggle: () {},
        ),
      )));
      expect(find.text('Deselect'), findsOneWidget);
    });
  });
}
