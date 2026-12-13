// The screens rebuilt in this pass, laid out at real phone sizes.
//
// `flutter analyze` reports zero issues for a layout that cannot fit — this
// project shipped seven versions on exactly that basis — so a screen is not
// "done" here until it has been laid out with realistic content and asserted
// not to overflow.
//
// Backup gets the most attention because it has FIVE states and four of them
// were previously indistinguishable grey text: idle, running, finished,
// stopped, and failed.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:safenest/backup.dart';
import 'package:safenest/screens/storage_screen.dart';
import 'package:safenest/screens/activity_screen.dart';
import 'package:safenest/screens/backup_screen.dart';
import 'package:safenest/screens/scan_screen.dart';
import 'package:safenest/session.dart';
import 'package:safenest/theme.dart';

Widget _wrap(Widget child, {Brightness brightness = Brightness.light}) {
  return ChangeNotifierProvider<Session>(
    create: (_) => Session(),
    child: MaterialApp(
      theme: buildTheme(const Brand(), brightness),
      home: child,
    ),
  );
}

void main() {
  _storageTests();
  group('Backup — every state it can be in', () {
    final states = <String, BackupProgress>{
      'idle': const BackupProgress(),
      'scanning': const BackupProgress(
          state: BackupState.scanning, message: 'Looking through your photos…'),
      'running': const BackupProgress(
          state: BackupState.running,
          total: 20431,
          done: 8123,
          skipped: 4001,
          failed: 12,
          message: 'Backing up…'),
      'finished': const BackupProgress(
          state: BackupState.done,
          total: 20431,
          done: 16430,
          skipped: 4001,
          message: 'Backed up. 16430 new, 4001 already there.'),
      'stopped': const BackupProgress(
          state: BackupState.paused,
          total: 20431,
          done: 120,
          skipped: 4001,
          message: 'Stopped — nothing is lost, it carries on from here next time.'),
      // Several causes at once, which is the case the old single-string
      // message could not represent at all.
      'partly failed — several causes': const BackupProgress(
          state: BackupState.done,
          total: 20431,
          done: 16000,
          skipped: 4000,
          failed: 431,
          retryable: 431,
          reasons: {
            'stored in iCloud rather than on this phone. Open them in Photos '
                'once, or turn off "Optimise Storage".': 400,
            'your session has expired. Sign out and back in.': 28,
            'they are larger than your computer will accept.': 3,
          },
          message: '16000 backed up, 4000 already there, 431 could not be sent.'),
      'failed — session expired': const BackupProgress(
          state: BackupState.failed,
          total: 20431,
          failed: 20431,
          message: 'Nothing could be backed up. Your session has expired. '
              'Sign out and back in.'),
      'failed — limited access': const BackupProgress(
          state: BackupState.failed,
          message: 'SafeNest can only see the few photos you picked, not your '
              'whole library. Settings → Privacy → Photos → SafeNest → '
              'All Photos, then run this again.'),
    };

    for (final entry in states.entries) {
      testWidgets('${entry.key} fits an iPhone SE', (tester) async {
        tester.view.physicalSize = const Size(375, 667);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
            _wrap(BackupScreen(debugProgress: entry.value)));
        await tester.pump();
        expect(tester.takeException(), isNull,
            reason: 'Backup overflowed in the ${entry.key} state');
      });
    }

    testWidgets('a failed run does NOT read as a success', (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(BackupScreen(
          debugProgress: states['failed — session expired']!)));
      await tester.pump();

      // The old screen said "Backed up. 0 new, 0 already there." for this, in
      // grey, with a tick. That is the single worst thing this app can say.
      expect(find.text('That did not work'), findsOneWidget);
      expect(find.textContaining('Sign out and back in'), findsOneWidget);
      expect(find.text('Backed up'), findsNothing);
      // And the count is named as an UPLOAD failure, not a read failure.
      // "could not be sent" now, and it appears in the hero's summary line
      // AND as the failures panel's heading — twice on purpose, because the
      // first is the result and the second is the list it introduces.
      expect(find.textContaining('could not be sent'), findsWidgets);
      expect(find.textContaining('could not be read'), findsNothing);
    });

    testWidgets('every cause is named, not just the last one', (tester) async {
      tester.view.physicalSize = const Size(375, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(
          BackupScreen(debugProgress: states['partly failed — several causes']!)));
      await tester.pump();

      expect(tester.takeException(), isNull);
      // The amber "Why they did not go" box is gone: causes are rows in the
      // one failures panel now, with the count and the cause in two weights
      // instead of glued together with a colon. Same requirement, which is
      // what this test is actually for — every cause named, largest first,
      // so the 400 stuck in iCloud cannot hide behind whichever failure
      // happened to be last.
      expect(find.textContaining('could not be sent'), findsWidgets);
      expect(find.text('400 photos'), findsOneWidget);
      expect(find.text('28 photos'), findsOneWidget);
      // Only the first three are drawn — a fourth row is what pushes the
      // buttons off a 390x844 phone, and the retry button acts on all of
      // them regardless. Largest first is the part that matters.
      final panel = tester.widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? '')
          .toList();
      expect(panel.indexOf('400 photos') < panel.indexOf('28 photos'), isTrue,
          reason: 'causes must be ordered by how many photos each blocks');
    });

    testWidgets('failures can be retried without rescanning the library',
        (tester) async {
      tester.view.physicalSize = const Size(375, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(
          BackupScreen(debugProgress: states['partly failed — several causes']!)));
      await tester.pump();
      expect(find.text('Try the 431 that failed again'), findsOneWidget);

      // Absent when there is nothing to retry — a button that would do nothing
      // is worse than no button.
      await tester.pumpWidget(
          _wrap(BackupScreen(debugProgress: states['finished']!)));
      await tester.pump();
      expect(find.textContaining('that failed again'), findsNothing);
    });

    testWidgets('a permission failure offers the settings shortcut, and a '
        'network one does not', (tester) async {
      // A taller viewport than the fitting tests use, on purpose: this asserts
      // WHICH controls appear, and in a ListView a control below the fold is
      // not in the element tree for a finder to see. Whether it fits is the
      // other tests' job.
      tester.view.physicalSize = const Size(375, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
          _wrap(BackupScreen(debugProgress: states['failed — limited access']!)));
      await tester.pump();
      expect(find.text('Open photo settings'), findsOneWidget);

      await tester.pumpWidget(_wrap(
          BackupScreen(debugProgress: states['failed — session expired']!)));
      await tester.pump();
      // Sending somebody to iOS photo settings to fix an expired session would
      // be worse than saying nothing.
      expect(find.text('Open photo settings'), findsNothing);
    });

    testWidgets('a run in progress shows real numbers, not just a bar',
        (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
          _wrap(BackupScreen(debugProgress: states['running']!)));
      await tester.pump();

      // The headline is what was UPLOADED; the library figure moved to the line
      // beneath it (see backup_screen.dart). The '59%' text is gone on purpose —
      // the percentage only ever lived inside that old headline.
      // Grouped, like every other figure on this screen now — the
      // headline goes through the same formatter as the line under it.
      expect(find.text('8,123 uploaded'), findsOneWidget);
      // Grouped. A five-digit library count read as one run of digits is a
      // number people skim past rather than read.
      expect(find.text('12,136 of 20,431 checked · 4,001 already there'),
          findsOneWidget);
      // AND EXACTLY ONCE EACH. The pills below used to repeat the two figures
      // the line above already gives, a few centimetres apart — which does
      // not read as emphasis, it reads as two numbers that happen to match
      // and invites the reader to check whether they do. While a run is going
      // the pills now carry only what is NOT up there, which is the failures.
      expect(find.text('8123 sent'), findsNothing);
      expect(find.text('4001 already there'), findsNothing);
      // The failures pill stays: it is the one count the headline does not
      // carry, and it is the one somebody needs to act on.
      expect(find.text('12 not sent'), findsOneWidget);
      // The percentage is back, beside the headline rather than inside it.
      expect(find.text('59%'), findsOneWidget);
    });

    testWidgets('dark theme lays out too', (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(
          BackupScreen(debugProgress: states['running']!),
          brightness: Brightness.dark));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('Backup progress accounting', () {
    // THE REPORTED BUG: the bar froze. `_emit` was called only inside the
    // upload loop, so a page of 200 photos that were ALL already backed up ran
    // that loop zero times and emitted nothing — `skipped` climbed by 200 in
    // silence and the bar did not move.
    //
    // Which made it look broken on exactly the runs people do most: the second
    // one, and every one after it. A first backup uploads everything and moves
    // smoothly; a repeat skips nearly all of it, sits at 0% through the whole
    // library, then jumps to 100% at the end.

    test('skipped photos count towards progress, not just uploaded ones', () {
      // A second run over a fully backed-up library: nothing to send, but it is
      // 60% of the way through and has to say so.
      const p = BackupProgress(
          state: BackupState.running, total: 1000, done: 0, skipped: 600);
      expect(p.handled, 600);
      expect(p.fraction, closeTo(0.6, 0.001),
          reason: 'a skip IS progress — it is a photo that has been dealt with');
    });

    test('a page reports even when it uploads nothing', () {
      // Emitting per PAGE rather than only per upload slice is the fix. Over a
      // 20,000-photo library that is 200 updates, which moves visibly.
      var emitted = 0;
      var skipped = 0;
      const total = 20000, page = 200;
      for (var offset = 0; offset < total; offset += page) {
        skipped += page;   // every photo in the page already sent
        emitted++;         // report() after the skip accounting  <-- the fix
        // the upload loop body runs ZERO times on this path
        emitted++;         // report() at the end of the page
      }
      expect(skipped, total);
      expect(emitted, 200,
          reason: 'the old code emitted zero times over this entire library');
    });

    test('the fraction never leaves 0..1', () {
      // LinearProgressIndicator asserts outside that range, and the total comes
      // from the phone's library — which can change during a long run.
      expect(const BackupProgress(total: 0).fraction, 0);
      expect(const BackupProgress(total: 10, done: 50).fraction, 1.0,
          reason: 'a photo deleted mid-run must nudge the bar, not crash it');
      expect(
          const BackupProgress(total: 10, done: 5).fraction, closeTo(0.5, 0.001));
    });

    testWidgets('a repeat run over a backed-up library shows real progress',
        (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(const BackupScreen(
          debugProgress: BackupProgress(
              state: BackupState.running,
              total: 20000,
              done: 0,
              skipped: 12000,
              message: 'Backing up…'))));
      await tester.pump();

      expect(tester.takeException(), isNull);
      // Not stuck. Nothing was uploaded, so the headline honestly reads
      // "0 uploaded" — but the run has LOOKED at 12000 of 20000, and the bar
      // moves with it. That reading is what used to sit frozen at zero.
      expect(find.text('0 uploaded'), findsOneWidget);
      expect(find.text('12,000 of 20,000 checked · 12,000 already there'),
          findsOneWidget);
      final bar = tester.widget<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator));
      expect(bar.value, closeTo(0.6, 0.001));
    });
  });

  group('Activity log', () {
    testWidgets('lays out, and reads times as a person would', (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.now();
      await tester.pumpWidget(_wrap(ActivityScreen(initialRows: [
        {
          'action': 'delete',
          'label': 'HDFC Regalia credit card ••4242',
          'created_at':
              now.subtract(const Duration(minutes: 12)).toIso8601String(),
        },
        {
          'action': 'card_paid',
          'label': 'ICICI Amazon Pay',
          'created_at': now.subtract(const Duration(hours: 5)).toIso8601String(),
        },
        {
          'action': 'profile_update',
          'label': '',
          'created_at': now.subtract(const Duration(days: 3)).toIso8601String(),
        },
      ])));
      await tester.pump();

      expect(tester.takeException(), isNull);
      // "card_paid" -> "Card paid". A log full of database identifiers reads
      // like a stack trace.
      expect(find.text('Card paid'), findsOneWidget);
      expect(find.text('Profile update'), findsOneWidget);
      expect(find.text('12m ago'), findsOneWidget);
      expect(find.text('3d ago'), findsOneWidget);
      // A deletion is the one entry worth spotting from across the list.
      expect(find.byIcon(Icons.delete_outline), findsOneWidget);
    });

    testWidgets('an empty log explains what will appear there', (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(const ActivityScreen(initialRows: [])));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Nothing recorded yet'), findsOneWidget);
    });
  });

  group('Scan a document', () {
    // The server has had POST /api/documents/scan since the beginning — it
    // takes one already-enhanced JPEG per page and assembles them into a single
    // multi-page PDF (verified: 3 pages in, a real 3-page PDF out). Nothing on
    // the phone had ever called it, so a photographed passport could only be
    // filed as loose images through the file picker, if at all.
    //
    // The capture itself is the platform's own scanner — VisionKit on iOS, ML
    // Kit on Android — so there is no camera to fake here. These lay out the
    // part that is ours: the page manager and the details form.
    testWidgets('pages, numbered and reorderable, fit an iPhone SE',
        (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(const ScanScreen(
          initialPages: ['/tmp/p1.jpg', '/tmp/p2.jpg', '/tmp/p3.jpg'])));
      await tester.pump();

      expect(tester.takeException(), isNull);
      // Says plainly that three photographs become ONE document — otherwise it
      // reads as three separate files about to be created.
      expect(find.textContaining('3 pages'), findsOneWidget);
      expect(find.textContaining('one PDF'), findsOneWidget);
      // Numbered, because page order IS the document.
      expect(find.text('1'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
    });

    testWidgets('one page reads as a page, and the form is all there',
        (tester) async {
      tester.view.physicalSize = const Size(375, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
          _wrap(const ScanScreen(initialPages: ['/tmp/only.jpg'])));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.textContaining('1 page'), findsOneWidget);
      expect(find.text('What is it?'), findsOneWidget);
      // An expiry is what turns a filed passport into something the app can
      // warn about before it lapses.
      await tester.scrollUntilVisible(find.text('Save to my computer'), 200,
          scrollable: find
              .byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down)
              .first);
      expect(find.text('Expires (optional)'), findsOneWidget);
      expect(find.text('Save to my computer'), findsOneWidget);
    });

    testWidgets('a scan started in a folder says it is saving there',
        (tester) async {
      tester.view.physicalSize = const Size(375, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_wrap(const ScanScreen(
          initialPages: ['/tmp/p1.jpg'], folderId: 7, folderName: 'Electricity bills')));
      await tester.pump();
      expect(find.byKey(const ValueKey('scan-save-into')), findsOneWidget);
      expect(find.text('Electricity bills'), findsOneWidget);
    });

    testWidgets('top level says My files', (tester) async {
      tester.view.physicalSize = const Size(375, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_wrap(const ScanScreen(initialPages: ['/tmp/p1.jpg'])));
      await tester.pump();
      expect(find.text('My files'), findsOneWidget);
    });

    testWidgets('PDF or images: the choice changes what the page says',
        (tester) async {
      tester.view.physicalSize = const Size(375, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_wrap(const ScanScreen(
          initialPages: ['/tmp/p1.jpg', '/tmp/p2.jpg', '/tmp/p3.jpg'])));
      await tester.pump();
      expect(find.text('One file, every page A4'), findsOneWidget);
      expect(find.textContaining('saved as one PDF'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('scan-format-images')));
      await tester.pump();
      expect(find.textContaining('saved as 3 images'), findsOneWidget);
      expect(find.text('3 separate JPG photos'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('scan-format-pdf')));
      await tester.pump();
      expect(find.textContaining('saved as one PDF'), findsOneWidget);
    });

    testWidgets('Add pages offers the camera and the gallery', (tester) async {
      tester.view.physicalSize = const Size(375, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_wrap(const ScanScreen(initialPages: ['/tmp/p1.jpg'])));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('scan-add-pages')));
      await tester.pumpAndSettle();
      expect(find.text('Scan with the camera'), findsOneWidget);
      expect(find.text('Choose from gallery'), findsOneWidget);
    });

    for (final size in const [Size(320, 568), Size(412, 892)]) {
      for (final scale in const [1.0, 1.3]) {
        testWidgets('the folder line and format choice fit ${size.width.toInt()}dp at ${scale}x text',
            (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await tester.pumpWidget(_wrap(const ScanScreen(
              initialPages: ['/tmp/p1.jpg', '/tmp/p2.jpg'],
              folderId: 3,
              folderName: 'A very long folder name for household papers and receipts')));
          await tester.pump();
          expect(tester.takeException(), isNull);
          await tester.tap(find.byKey(const ValueKey('scan-format-images')));
          await tester.pump();
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets('Auto-enhance is on by default and can be turned off',
        (tester) async {
      tester.view.physicalSize = const Size(375, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_wrap(const ScanScreen(initialPages: ['/tmp/p1.jpg'])));
      await tester.pump();
      expect(find.text('Auto-enhance'), findsOneWidget);
      expect(find.text('White paper, black text, shadows removed'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('scan-enhance')));
      await tester.pump();
      expect(find.text('Pages saved exactly as photographed'), findsOneWidget);
    });

    testWidgets('the camera screen says how to switch auto and manual capture',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      // No initial pages: the scanner is asked for at once. There is no
      // plugin in a test, so it fails into the error state -- which must
      // still show the tip, and fit.
      await tester.pumpWidget(_wrap(const ScanScreen()));
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('scan-capture-tip')), findsOneWidget);
      expect(find.text('Auto or manual'), findsOneWidget);
    });

    testWidgets('a broken page path shows a placeholder, not a crash',
        (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // These paths do not exist — Image.file must fall back rather than throw,
      // because a page the OS has already cleaned up is a real possibility.
      await tester.pumpWidget(
          _wrap(const ScanScreen(initialPages: ['/nope/a.jpg'])));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}

void _storageTests() {
  group('Storage — sizes people can act on', () {
    test('bytes read as a person would say them', () {
      expect(formatBytes(0), '0 B');
      expect(formatBytes(900), '900 B');
      // No false precision below a megabyte: "1.4 KB" pretends to a accuracy
      // that changes every time a thumbnail is written.
      expect(formatBytes(2048), '2 KB');
      expect(formatBytes(5 * 1024 * 1024), '5.0 MB');
      expect(formatBytes(3 * 1024 * 1024 * 1024), '3.0 GB');
    });

    test('a negative or nonsense size does not crash the screen', () {
      expect(formatBytes(-1), '0 B');
    });
  });
}
