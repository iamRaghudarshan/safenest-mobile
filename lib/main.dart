/// SafeNest for phones.
///
/// A companion to the copy running on the owner's own computer — not a service.
/// There is no cloud here and no account with us: the app is told an address, it
/// signs in to that machine, and everything it shows comes from there. If the
/// computer is off, the app is honest about it rather than showing a stale copy
/// and calling it a backup.
///
/// WHY THIS EXISTS AT ALL, given the web app already works on a phone:
/// a web page cannot read the photo library. That is not a gap to be coded
/// around — it is the platform refusing, deliberately, and it means the one
/// feature people most want on a phone (back up my whole gallery) could not be
/// built there. Everything else in this app is here to keep that one thing
/// company.
library;

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'alarms.dart';
import 'api.dart';
import 'error_report.dart';
import 'connect_route.dart';
import 'customize.dart';
import 'widgets/direct_connect_sheet.dart';
import 'lock/app_lock.dart';
import 'lock/lock_screen.dart';
import 'memory/reminders.dart';
import 'offline/autosync.dart';
import 'track/recorder.dart';
import 'offline/mode.dart';
import 'offline/records.dart';
import 'offline/store.dart';
import 'offline/sync.dart';
import 'device_name.dart';
import 'pair_link.dart';
import 'screens/pair_link_screen.dart';
import 'session.dart';
import 'temp_files.dart';
import 'theme.dart';
import 'screens/sign_in_screen.dart';
import 'background.dart';
import 'screens/home_screen.dart';
import 'widgets/licence_notice.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Every error nothing caught goes to the computer's errors.log, and a
  // widget that fails to build shows a calm card instead of the grey box.
  ErrorReport.install();
  _watchFrames(); // Profile builds only. See below.
  // Load the person's appearance choices before the first frame, so a saved
  // "plain background" shows immediately rather than flashing the nature scene.
  await Customize.ensureLoaded();
  // Claims the background entry point. Cheap, schedules nothing on its own —
  // a phone with automatic backup switched off registers a callback the OS
  // never calls. Before runApp because iOS requires every BGTask identifier to
  // be registered during launch, not after the first frame.
  await BackgroundBackup.initialise();
  // The phone's model and app version, for the User-Agent every request
  // carries, so the computer's Signed-in devices list can name this phone.
  // Before the first request goes out; bounded, so it cannot hold launch.
  await DeviceName.init();
  // Decrypted copies left behind by "open" and "share" (see temp_files.dart).
  unawaited(sweepPrivateTemp(olderThan: const Duration(days: 1)));
  runApp(const SafeNestApp());
}

class SafeNestApp extends StatefulWidget {
  const SafeNestApp({super.key, this.appLock});

  /// Injected by tests; the app makes its own.
  final AppLock? appLock;

  @override
  State<SafeNestApp> createState() => _SafeNestAppState();
}

class _SafeNestAppState extends State<SafeNestApp> {
  final _session = Session();

  /// The PIN / biometric lock over the whole app — see lock/app_lock.dart.
  late final AppLock _appLock = widget.appLock ?? AppLock();
  bool _wasSignedIn = false;

  /// Signing out forgets the lock: the next person to sign in on this phone
  /// sets their own PIN, and must not be asked for the previous one's.
  void _onSession() {
    final now = _session.signedIn;
    if (_wasSignedIn && !now) {
      unawaited(_appLock.reset());
      // Back to the sign-in screen, not just under whatever was pushed: `home`
      // swaps to SignInScreen, but routes pushed over the old home would stay
      // on top of it — a signed-out app still showing a records screen.
      _navigator.currentState?.popUntil((r) => r.isFirst);
      final notice = _session.takeSignOutNotice();
      if (notice != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _messenger.currentState
              ?.showSnackBar(SnackBar(content: Text(notice)));
        });
      }
    }
    _wasSignedIn = now;
    // A link that opened the app before the saved session had been read.
    if (!_session.loading && _waitingLink != null) {
      final raw = _waitingLink!;
      _waitingLink = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _openPairLink(raw));
    }
  }

  /// A link opened the app and asks it to connect to a computer (the page the
  /// phone's camera opens from the computer's QR code). See pair_link.dart for
  /// the rule: a link only ever opens a screen. It never connects by itself
  /// and never moves a phone that is already connected.
  late final _pairLinks = PairLinks(_onPairLink);
  String? _waitingLink;

  void _onPairLink(String raw) {
    // Until the saved session is read, "is this phone connected?" has no
    // answer, and that answer decides which screen the link gets.
    if (_session.loading) {
      _waitingLink = raw;
      return;
    }
    _openPairLink(raw);
  }

  void _openPairLink(String raw) {
    final nav = _navigator.currentState;
    if (nav == null || !mounted) return;
    final decision = decidePairLink(raw,
        signedIn: _session.signedIn, currentAddress: _session.homeAddress);
    switch (decision) {
      case PairLinkIgnore():
        return;
      case PairLinkBroken():
        _messenger.currentState?.showSnackBar(const SnackBar(
            content: Text('That link is not complete. On your computer, click '
                'Connect my phone and scan the code again.')));
      case PairLinkAsk():
        nav.push(MaterialPageRoute<void>(
            builder: (_) => PairLinkAskScreen(
                brand: _brand, ask: decision, onSignedIn: _loadBrand)));
      case PairLinkKeep():
        nav.push(MaterialPageRoute<void>(
            builder: (_) => PairLinkKeepScreen(brand: _brand, keep: decision)));
    }
  }

  final _navigator = GlobalKey<NavigatorState>();
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  /// Renews the session token when the app comes back to the front, if it is
  /// more than a day old (Session.refreshIfStale). Launch is covered by
  /// Session.restore.
  late final AppLifecycleListener _resumeListener;

  /// "Forgot PIN" on the lock screen. The PIN cannot be recovered, so the
  /// answer is the SafeNest password: sign out, and sign in again.
  ///
  /// Whoever tapped this has not proved they own the phone, so what the phone
  /// holds offline is deleted rather than left for the next sign-in — after
  /// one attempt to send anything still queued, because that work belongs to
  /// the owner and the computer is where it is safe.
  Future<void> _forgotPin() async {
    try {
      await _sync.run().timeout(const Duration(seconds: 15));
    } catch (e) {
      debugPrint('[applock] last sync before reset failed: $e');
    }
    try {
      await _store.wipeAll();
    } catch (e) {
      debugPrint('[applock] could not clear the offline store: $e');
    }
    // signOut clears the photo snapshot, thumbnails and decrypted temp files.
    await _appLock.reset();
    await _session.signOut();
  }

  /// Where records live while the computer is asleep, and the thing that pushes
  /// them back. Made once here and handed down, so every screen reads and
  /// writes the same queue -- two stores would mean two queues, and work
  /// entered on one screen would be invisible to the Sync button on another.
  late final _store = OfflineStore();
  late final _mode = OfflineMode();
  late final _records = OfflineRecords(store: _store, mode: _mode);
  late final _sync = SyncService(
      store: _store, api: () => _session.api, records: _records);

  /// Sends what the phone is holding without being asked — on resume, shortly
  /// after something is queued, and on a backed-off retry. Before this there
  /// was no automatic sync at all: anything typed with the computer away sat in
  /// the queue until somebody opened the Sync screen and pressed the button.
  /// Track Me. Constructed always, recording never — the switch is off in a
  /// fresh install and `restore()` only resumes what the person had already
  /// turned on. Nothing here asks for a permission: a location prompt at launch,
  /// before anybody has seen what the app does, is the one most often refused,
  /// and this app says so in three other places already.
  late final _recorder = Recorder(store: _store);

  late final _autoSync = AutoSync(
      sync: _sync, store: _store, mode: _mode,
      signedIn: () => _session.signedIn);
  Brand _brand = const Brand();

  /// Light, dark, or follow the phone. Remembered — a theme that resets on every
  /// launch is one nobody bothers to set. Not a secret, so SharedPreferences
  /// rather than the secure store.
  // Light by default (the blue Bold+ look), at the owner's request on
  // 5 Dec 2026. Dark stays one tap away in Profile, and a choice already
  // saved is kept.
  ThemeMode _themeMode = ThemeMode.light;

  Future<void> _loadThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('theme.mode');
    if (!mounted) return;
    setState(() => _themeMode = ThemeMode.values.firstWhere(
          (m) => m.name == saved,
          orElse: () => ThemeMode.light,
        ));
  }

  Future<void> _setThemeMode(ThemeMode mode) async {
    setState(() => _themeMode = mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('theme.mode', mode.name);
  }

  @override
  void initState() {
    super.initState();
    _loadThemeMode();
    // Read before anything signed-in can be drawn: until it has been, the lock
    // layer covers the app rather than guessing the lock is off.
    _appLock.load();
    _session.addListener(_onSession);
    // Before the first frame: it must hear an opened link ahead of the app's
    // own Navigator, which has no page for one.
    _pairLinks.start();
    _resumeListener = AppLifecycleListener(
      onResume: () {
        unawaited(_session.refreshIfStale());
        // Back from the pocket: the phone may have walked in or out of the
        // house. Re-check which way to reach the computer.
        unawaited(_session.fetchConnectInfo());
        _routeCheckSoon(const Duration(milliseconds: 300));
      },
    );
    _session.askDirect = _askDirect;
    _watchNetwork();
    // The saved choice, and how much is waiting. Both read before the first
    // screen so the offline banner is right on the first frame rather than
    // appearing a second later.
    _mode.load();
    // The session decides whether the first screen is sign-in or the app, so it
    // stays on the launch path. The pending count only feeds a banner, and
    // reading it opens the database — which is the single most expensive thing
    // a cold start can do before it has drawn anything.
    _session.restore().then((_) => _loadBrand());
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _sync.refreshPending());

    // LIFE MEMORY'S WARRANTY WARNINGS, put back every launch.
    //
    // Two reasons it has to happen here and not where a memory is saved. An
    // alarm set two years out does not survive the phone being replaced, a
    // system update or a force-stop, so something has to re-assert it; and
    // `Alarms.syncFrom` — which the Reminders screen calls — cancels every
    // alarm in the app before re-scheduling the server's, which would silently
    // take these with it. The hook is how it puts them back in the same breath.
    // Ids are stable, so re-scheduling moves a warning and never duplicates it.
    _autoSync.start();
    Alarms.instance.alsoSchedule = () => scheduleMemoryReminders(_store);
    _afterTheAppIsUp();
  }

  /// Everything that does not have to happen before the first frame.
  ///
  /// IT ALL USED TO RUN IN initState, and between them these cost most of a
  /// cold start. Scheduling the warranty warnings alone parses the whole
  /// timezone database, initialises the notification plugin, opens the SQLite
  /// file and then crosses the platform channel once per alarm — none of which
  /// anybody is waiting for, and all of which was happening while the person
  /// stared at a blank screen.
  ///
  /// A post-frame callback AND a short delay, not just the callback. The first
  /// frame is the splash; the frame that matters is the one with the home
  /// screen's own content on it, and that is still being built when the
  /// post-frame callback fires. Two seconds is past it on a slow phone and
  /// unnoticeable on a fast one — nothing here is time-critical, and an alarm
  /// set two seconds later than it might have been is set two years early
  /// either way.
  Timer? _settling;

  void _afterTheAppIsUp() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // HELD AND CANCELLED, not a bare Future.delayed. A timer that outlives
      // the widget fires into a disposed state — the same fault NetworkService
      // and BatteryService carry a note about — and a test tears the tree down
      // long before two seconds have passed, which is how this was caught.
      _settling = Timer(const Duration(seconds: 2), () {
        if (!mounted) return;
        unawaited(_recorder.restore());
        unawaited(scheduleMemoryReminders(_store).catchError((e) {
          debugPrint('[memory] launch scheduling failed: $e');
          return 0;
        }));
      });
    });
  }

  // --- direct on home Wi-Fi (connect_route.dart) ---------------------------

  StreamSubscription<List<ConnectivityResult>>? _network;
  Timer? _routeTimer;

  /// Joining or leaving a network re-decides the route. Debounced: one
  /// network change arrives as a burst of events, and a Wi-Fi that has only
  /// just associated may not have an address yet, so probing on the first
  /// event would fail and wrongly settle on the internet.
  void _watchNetwork() {
    try {
      _network = Connectivity().onConnectivityChanged.listen(
        (_) => _routeCheckSoon(const Duration(milliseconds: 1500)),
        onError: (Object e) => debugPrint('[connect] network watch: $e'),
      );
    } catch (e) {
      // No plugin (a test, the web harness): the resume check still runs.
      debugPrint('[connect] network watch unavailable: $e');
    }
  }

  void _routeCheckSoon(Duration after) {
    _routeTimer?.cancel();
    _routeTimer = Timer(after, () {
      if (mounted && _session.signedIn) unawaited(_session.reevaluateRoute());
    });
  }

  /// Puts the "Connect directly?" question on screen. Null when there is no
  /// screen to put it on (still starting) — the session then simply stays on
  /// the internet and asks next time, rather than taking that as a "no".
  Future<DirectAnswer?> _askDirect() async {
    for (var i = 0; i < 20 && _navigator.currentContext == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    final ctx = _navigator.currentContext;
    if (!mounted || ctx == null || !ctx.mounted || !_session.signedIn) {
      return null;
    }
    return showDirectConnectSheet(ctx);
  }

  /// The name and colour come from the customer's own server, because SafeNest
  /// can be renamed and recoloured from its Administration screen. An app that
  /// hard-coded them would show one name on the laptop and another in the hand.
  /// It never blocks startup: a branding lookup that fails must not cost anyone
  /// their app.
  Future<void> _loadBrand() async {
    final url = _session.baseUrl;
    if (url == null) return;
    try {
      final j = await Api(baseUrl: url).get('/api/branding');
      if (j is Map && mounted) {
        setState(() => _brand = Brand.fromJson(Map<String, dynamic>.from(j)));
      }
    } catch (_) {
      // Keep the fallback. Not worth a message; the name is not the point.
    }
  }

  @override
  void dispose() {
    // The timer and the lifecycle observer both outlive this object otherwise,
    // and the observer would keep firing into a disposed state.
    _settling?.cancel();
    _routeTimer?.cancel();
    _network?.cancel();
    _session.askDirect = null;
    _session.removeListener(_onSession);
    _pairLinks.stop();
    _resumeListener.dispose();
    _autoSync.dispose();
    _recorder.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // ABOVE MaterialApp on purpose — see LockLifecycleGuard.
    return LockLifecycleGuard(
      lock: _appLock,
      active: () => _session.signedIn,
      child: MultiProvider(
      providers: [
        ChangeNotifierProvider<Session>.value(value: _session),
        ChangeNotifierProvider<AppLock>.value(value: _appLock),
        Provider<OfflineStore>.value(value: _store),
        ChangeNotifierProvider<SyncService>.value(value: _sync),
        ChangeNotifierProvider<OfflineMode>.value(value: _mode),
        // So a screen that has just queued something can say so, and the retry
        // starts from twenty seconds rather than wherever the backoff had got
        // to. A queue that waits five minutes because the phone was idle
        // beforehand is the shape of "it did not sync".
        Provider<AutoSync>.value(value: _autoSync),
        ChangeNotifierProvider<Recorder>.value(value: _recorder),
        Provider<OfflineRecords>.value(value: _records),
      ],
      child: Consumer<Session>(
        // THE SKIN IS PART OF THE THEME, so the listener has to be ABOVE the
        // MaterialApp rather than inside its `builder`.
        //
        // There was already a ValueListenableBuilder on the same revision
        // down in `builder:` below, and it would not have worked for this:
        // `builder` wraps the app's CHILD, so it rebuilds the backdrop and
        // leaves `theme:` exactly as it was. Switching skins would have
        // repainted the wallpaper and nothing else — which looks like a
        // setting that half works, the worst kind to ship.
        builder: (context, session, _) => ValueListenableBuilder<int>(
          valueListenable: Customize.revision,
          builder: (context, _, _) {
            // ONE LOOK. Bold+ since 2 Dec 2026, at the owner's request —
            // Classic and Colourful were removed, not hidden behind a
            // setting. Whatever an older build saved under the skin
            // preference is simply no longer read.
            const skin = AppSkin.bold;
            return MaterialApp(
          navigatorKey: _navigator,
          scaffoldMessengerKey: _messenger,
          title: _brand.name,
          debugShowCheckedModeBanner: false,
          theme: buildTheme(_brand, Brightness.light, skin: skin),
          darkTheme: buildTheme(_brand, Brightness.dark, skin: skin),
          themeMode: _themeMode,
          // An opaque page behind every route. The nature scene and the
          // photo background belonged to the old looks and went with them:
          // Bold+ paints its own cool grey page, and a picture behind its
          // coloured headers fought every one of them.
          //
          // The lock layer wraps the Navigator (`child`), so every pushed
          // route is under the lock screen and the privacy cover.
          builder: (context, child) => Stack(
            children: [
              Positioned.fill(
                child: ColoredBox(
                    color: Theme.of(context).scaffoldBackgroundColor),
              ),
              if (child != null)
                Positioned.fill(
                  child: LockLayer(
                    lock: _appLock,
                    active: session.signedIn && !session.loading,
                    onForgot: _forgotPin,
                    child: child,
                  ),
                ),
            ],
          ),
          home: session.loading
              ? const _Splash()
              // A blocked licence takes over the whole app rather than failing
              // screen by screen, because that is how the server treats it: the
              // gate is middleware over everything.
              : session.licenceBlock != null
                  ? Scaffold(
                      appBar: AppBar(title: Text(_brand.name)),
                      body: LicenceNotice(
                        error: session.licenceBlock!,
                        onRetry: () {
                          session.clearLicenceBlock();
                          _loadBrand();
                        },
                      ),
                    )
                  : session.signedIn
                      ? HomeScreen(
                          brand: _brand,
                          themeMode: _themeMode,
                          onThemeChanged: _setThemeMode,
                        )
                      : SignInScreen(brand: _brand, onSignedIn: _loadBrand),
            );
          },
        ),
      ),
      ),
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();
  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}


/// Frame timings, printed to logcat, so smoothness can be ARGUED ABOUT WITH
/// NUMBERS instead of adjectives.
///
///     flutter build apk --profile
///     adb logcat | grep "\[frames\]"
///
/// WHY THIS EXISTS AT ALL: `adb shell dumpsys gfxinfo` reports nothing for a
/// Flutter app. It counts Android View frames, and Flutter draws into its own
/// surface, so it answers "Total frames rendered: 0" however hard you scroll —
/// which reads as a broken command rather than the wrong tool. Flutter's own
/// timings are the only real source.
///
/// Read it as two separate numbers. BUILD is the app's own work: laying out
/// and building widgets, the part this code controls. RASTER is turning that
/// into pixels, which is the GPU. A build time over a few milliseconds is
/// ours to fix; a raster time that is high while build is near zero is the
/// device, and no amount of Dart will move it.
///
/// Measured on 19 October against 28 photos on the x86_64 emulator: build p50
/// 0ms, p99 1ms, on the photo grid AND on a plain list with no images at all;
/// raster pinned at ~16ms on both. Identical numbers on a screen with no
/// photographs is what proves the 16ms is the emulator's software GPU and not
/// the grid. There was no smoothness defect to find there — which is worth
/// knowing before anybody optimises the grid again.
///
/// Profile mode only: in debug the numbers are meaningless (no AOT, asserts
/// on every build) and in release this must not exist at all.
void _watchFrames() {
  if (!kProfileMode) return;
  final build = <int>[];
  final raster = <int>[];
  SchedulerBinding.instance.addTimingsCallback((timings) {
    for (final t in timings) {
      build.add(t.buildDuration.inMicroseconds);
      raster.add(t.rasterDuration.inMicroseconds);
    }
    if (build.length < 120) return;
    int pct(List<int> xs, double p) {
      final sorted = [...xs]..sort();
      return sorted[(sorted.length * p).clamp(0, sorted.length - 1).toInt()];
    }
    // 16667us is one frame at 60Hz. Anything over it is a dropped frame.
    final janky = [
      for (var i = 0; i < build.length; i++)
        if (build[i] + raster[i] > 16667) i
    ].length;
    debugPrint('[frames] n=${build.length} '
        'janky=$janky (${(janky * 100 / build.length).toStringAsFixed(1)}%) '
        'build p50=${pct(build, .5) ~/ 1000}ms p90=${pct(build, .9) ~/ 1000}ms '
        'p99=${pct(build, .99) ~/ 1000}ms '
        'raster p50=${pct(raster, .5) ~/ 1000}ms p90=${pct(raster, .9) ~/ 1000}ms '
        'p99=${pct(raster, .99) ~/ 1000}ms');
    build.clear();
    raster.clear();
  });
}
