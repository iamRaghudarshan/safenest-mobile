// The lock over the whole app: covers every pushed route, shows the privacy
// cover the moment the app leaves the foreground, asks for the PIN on return
// after the grace period, and does not let the back button reach the screens
// underneath while it is up.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:safenest/lock/app_lock.dart';
import 'package:safenest/lock/lock_screen.dart';
import 'package:safenest/lock/pin.dart';
import 'package:safenest/session.dart';

class _NoBio implements BiometricAuth {
  @override
  Future<bool> isAvailable() async => false;
  @override
  Future<bool> authenticate(String reason) async => false;
}

class _Clock {
  DateTime now = DateTime(2026, 12, 6, 10);
  DateTime call() => now;
}

Widget _app(AppLock lock, Session session, GlobalKey<NavigatorState> nav) {
  return LockLifecycleGuard(
    lock: lock,
    active: () => true,
    child: ChangeNotifierProvider<Session>.value(
      value: session,
      child: MaterialApp(
        navigatorKey: nav,
        builder: (context, child) => LockLayer(
          lock: lock,
          active: true,
          onForgot: () async {},
          child: child!,
        ),
        home: const Scaffold(body: Center(child: Text('HOME RECORDS'))),
      ),
    ),
  );
}

Future<void> _type(WidgetTester tester, String pin) async {
  for (final d in pin.split('')) {
    await tester.tap(find.byKey(ValueKey('pin-key-$d')));
    await tester.pump();
  }
  // PBKDF2 runs as real async work; let it finish, then settle the frame.
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await tester.pumpAndSettle();
}

void main() {
  late _Clock clock;
  late AppLock lock;
  late Session session;
  late GlobalKey<NavigatorState> nav;

  setUp(() {
    clock = _Clock();
    // An empty address keeps BrandLogo on the bundled icon (no network).
    session = Session()..debugSignedIn('', 't');
    nav = GlobalKey<NavigatorState>();
  });

  Future<void> start(WidgetTester tester) async {
    await tester.runAsync(() async {
      lock = AppLock(
        vault: MemoryLockVault(),
        biometrics: _NoBio(),
        hasher: const PinHasher(iterations: 2, useIsolate: false),
        clock: clock.call,
      );
      await lock.load();
      await lock.enable('2580');
    });
    await tester.pumpWidget(_app(lock, session, nav));
    await tester.pump();
  }

  testWidgets('leaving shows the privacy cover; back after the grace asks '
      'for the PIN; the right PIN opens it', (tester) async {
    await start(tester);
    expect(find.text('HOME RECORDS'), findsOneWidget);
    expect(find.byKey(const ValueKey('lock-screen')), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.byKey(const ValueKey('privacy-shield')), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    clock.now = clock.now.add(const Duration(seconds: 45));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();

    expect(find.byKey(const ValueKey('lock-screen')), findsOneWidget);
    expect(find.byKey(const ValueKey('privacy-shield')), findsNothing);

    await _type(tester, '1357');
    expect(find.byKey(const ValueKey('lock-screen')), findsOneWidget);
    expect(find.textContaining('Wrong PIN'), findsOneWidget);

    await _type(tester, '2580');
    expect(find.byKey(const ValueKey('lock-screen')), findsNothing);
    expect(find.text('HOME RECORDS'), findsOneWidget);
  });

  testWidgets('back within the grace period does not ask', (tester) async {
    await start(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    clock.now = clock.now.add(const Duration(seconds: 10));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byKey(const ValueKey('lock-screen')), findsNothing);
    expect(find.byKey(const ValueKey('privacy-shield')), findsNothing);
  });

  testWidgets('pushed routes are under the lock, and back cannot pop them',
      (tester) async {
    await start(tester);
    nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('VAULT PAGE'))));
    await tester.pumpAndSettle();
    expect(find.text('VAULT PAGE'), findsOneWidget);

    lock.lockNow();
    await tester.pump();
    expect(find.byKey(const ValueKey('lock-screen')), findsOneWidget);

    final handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(handled, isTrue);
    expect(nav.currentState!.canPop(), isTrue,
        reason: 'the page underneath was not popped by the back button');

    await _type(tester, '2580');
    expect(find.text('VAULT PAGE'), findsOneWidget);
  });

  testWidgets('five wrong PINs pause the keypad', (tester) async {
    await start(tester);
    lock.lockNow();
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      await _type(tester, '1357');
    }
    expect(find.textContaining('Too many wrong PINs'), findsOneWidget);
    // Keys are inert during the pause.
    await tester.tap(find.byKey(const ValueKey('pin-key-2')));
    await tester.pump();
    expect(lock.failures, 5);
    // Let the countdown's timer go.
    clock.now = clock.now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(seconds: 2));
  });
}
