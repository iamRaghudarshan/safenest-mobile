// The preview-and-edit sheet a suggestion opens.
//
// "Make it" saved a collage nobody had seen, built from photos nobody had
// chosen. The sheet's rules are [SuggestionDraft], pinned here without a
// widget; the sheet itself is then drawn at a phone's width and driven.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:safenest/screens/suggestion_editor.dart';
import 'package:safenest/session.dart';
import 'package:safenest/theme.dart';

const _out =
    r'C:\Users\Pro-TEAM\AppData\Local\Temp\claude\f4cd6b974c3ee9c2\4dda9227-6269-4d42-aac1-051ae3b25e79\scratchpad';

Future<void> _useRealFont() async {
  for (final path in [
    r'C:\Windows\Fonts\segoeui.ttf',
    r'C:\Windows\Fonts\arial.ttf',
  ]) {
    final f = File(path);
    if (!f.existsSync()) continue;
    final bytes = f.readAsBytesSync();
    for (final family in ['Roboto', 'packages/safenest/Roboto', '.SF UI Text']) {
      await (FontLoader(family)
            ..addFont(Future.value(ByteData.view(bytes.buffer))))
          .load();
    }
    return;
  }
}

/// 24 photos of one day: taken in order 1..24, ranked best-first 24..1, and
/// the server's own pick the first nine taken.
final _pool = [for (var i = 1; i <= 24; i++) i];
final _ranked = _pool.reversed.toList();

Map<String, dynamic> _suggestion({String kind = 'collage'}) => {
      'kind': kind,
      'key': 'day-2026-11-29',
      'title': 'A collage from 29 November 2026',
      'detail': '24 photos that day',
      'photo_ids': _pool.take(9).toList(),
      'pool': _pool,
      'ranked': _ranked,
      'thumbs': {for (final id in _pool) '$id': '/media/thumb/$id.jpg'},
      'covers': ['/media/thumb/1.jpg'],
    };

void main() {
  group('SuggestionDraft', () {
    test('a highlight of 20 falls back to the best nine as a collage', () {
      final d = SuggestionDraft.from(_suggestion());
      d.switchKind('reel');
      d.best();
      expect(d.chosen.length, 20);
      d.switchKind('collage');
      expect(d.kind, 'collage');
      expect(d.chosen.length, 9);
      // The best nine by rank, in the order taken.
      expect(d.chosen, [16, 17, 18, 19, 20, 21, 22, 23, 24]);
    });

    test('a collage under its limit is left alone when switched', () {
      final d = SuggestionDraft.from(_suggestion());
      d.switchKind('reel');
      d.switchKind('collage');
      expect(d.chosen, _pool.take(9).toList());
    });

    test('toggle refuses a photo beyond the maximum', () {
      final d = SuggestionDraft.from(_suggestion());
      for (final id in [10, 11, 12]) {
        expect(d.toggle(id), isTrue);
      }
      expect(d.chosen.length, SuggestionLimits.collage.max);
      expect(d.toggle(13), isFalse);
      expect(d.picked.contains(13), isFalse);
      // Removing is always allowed.
      expect(d.toggle(1), isTrue);
      expect(d.chosen.length, 11);
    });

    test('chosen stays in the order taken, whatever the tap order', () {
      final d = SuggestionDraft.from({..._suggestion(), 'photo_ids': <int>[]});
      for (final id in [20, 3, 11]) {
        d.toggle(id);
      }
      expect(d.chosen, [3, 11, 20]);
    });

    test('canSave needs a name and enough photos', () {
      final d = SuggestionDraft.from(_suggestion());
      expect(d.canSave('Saturday'), isTrue);
      expect(d.canSave('   '), isFalse);
      d.picked = {1};
      expect(d.tooFew, isTrue);
      expect(d.canSave('Saturday'), isFalse);
      d.switchKind('reel');
      d.picked = {1, 2};
      expect(d.canSave('Saturday'), isFalse);
    });

    test('the body carries the speed', () {
      final d = SuggestionDraft.from(_suggestion(kind: 'reel'));
      d.ms = 600;
      final b = d.body('  Saturday ', 'k');
      expect(b['kind'], 'reel');
      expect(b['ms'], 600);
      expect(b['title'], 'Saturday');
      expect(b['key'], 'k');
      expect(b['photo_ids'], _pool.take(9).toList());
    });

    test('an older server with no pool offers the picked photos', () {
      final d = SuggestionDraft.from(
          {'kind': 'collage', 'photo_ids': [5, 6, 7]});
      expect(d.pool, [5, 6, 7]);
      d.best();
      expect(d.chosen, [5, 6, 7]);
    });

    test('shortSuggestionTitle drops the kind', () {
      expect(shortSuggestionTitle('A moving highlight from 29 Nov 2026'),
          '29 Nov 2026');
      expect(shortSuggestionTitle('A collage from 29 Nov 2026 with Prabha'),
          '29 Nov 2026 with Prabha');
    });

    test('canEditSuggestion needs thumbnails', () {
      expect(canEditSuggestion(_suggestion()), isTrue);
      expect(
          canEditSuggestion({..._suggestion(), 'thumbs': <String, dynamic>{}}),
          isFalse);
      expect(canEditSuggestion({..._suggestion(), 'kind': 'folder'}), isFalse);
    });
  });

  testWidgets('the sheet at a phone width: switch, best, rename, save',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await _useRealFont();

    final sent = <Map<String, dynamic>>[];
    SuggestionAnswer? answer;
    var closed = false;
    final shot = GlobalKey();

    await tester.pumpWidget(ChangeNotifierProvider<Session>(
      create: (_) => Session(),
      child: RepaintBoundary(
        key: shot,
        child: MaterialApp(
          theme:
              buildTheme(const Brand(), Brightness.light, skin: AppSkin.vivid),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () async {
                    answer = await showSuggestionEditor(
                      context,
                      suggestion: _suggestion(),
                      // Port 1 never answers; the test's HttpClient fails
                      // every image at once and the errorBuilders draw.
                      base: 'http://127.0.0.1:1',
                      onSave: (body) async => sent.add(body),
                    );
                    closed = true;
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('sge-preview-collage')), findsOneWidget);
    expect(find.text('9 of 24 photos'), findsOneWidget);
    expect(find.text('29 November 2026'), findsOneWidget);

    await tester.runAsync(() async {
      final b =
          shot.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await b.toImage(pixelRatio: 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (png != null && Directory(_out).existsSync()) {
        File('$_out/phone-sge.png').writeAsBytesSync(png.buffer.asUint8List());
      }
    });

    // A highlight: the speed control appears, and Best picks twenty. The
    // preview steps on a timer, so pump by time rather than settle.
    await tester.tap(find.byKey(const Key('sge-kind-reel')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('sge-preview-reel')), findsOneWidget);
    expect(find.byKey(const Key('sge-speed-600')), findsOneWidget);
    await tester.tap(find.byKey(const Key('sge-best')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('20 of 24 photos'), findsOneWidget);

    // Back to a collage: twenty do not fit, so it falls back to the best nine.
    await tester.tap(find.byKey(const Key('sge-kind-collage')));
    await tester.pumpAndSettle();
    expect(find.text('9 of 24 photos'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // No name, no Save.
    await tester.enterText(find.byKey(const Key('sge-title')), '');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'after clearing');
    FilledButton save() =>
        tester.widget<FilledButton>(find.byKey(const Key('sge-save')));
    expect(save().onPressed, isNull);

    await tester.enterText(find.byKey(const Key('sge-title')), 'Saturday');
    await tester.pumpAndSettle();
    expect(save().onPressed, isNotNull);
    expect(tester.takeException(), isNull, reason: 'after naming');
    await tester.tap(find.byKey(const Key('sge-save')));
    await tester.pumpAndSettle();

    expect(sent, hasLength(1));
    expect(sent.single, {
      'kind': 'collage',
      'photo_ids': [16, 17, 18, 19, 20, 21, 22, 23, 24],
      'title': 'Saturday',
      'key': 'day-2026-11-29',
      'ms': 900,
    });
    expect(closed, isTrue);
    expect(answer?.kind, 'collage');
    expect(answer?.declined, isFalse);
    expect(tester.takeException(), isNull);
  });
}
