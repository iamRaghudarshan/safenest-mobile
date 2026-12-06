// The app lock's rules, pure: what a PIN may be, how it is stored, how wrong
// guesses are slowed down, and when coming back to the app asks again.
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';

import 'package:safenest/lock/app_lock.dart';
import 'package:safenest/lock/pin.dart';

const _fast = PinHasher(iterations: 2, useIsolate: false);

class _FakeBio implements BiometricAuth {
  _FakeBio({this.available = true, this.answer = true});
  bool available;
  bool answer;
  int asked = 0;
  @override
  Future<bool> isAvailable() async => available;
  @override
  Future<bool> authenticate(String reason) async {
    asked++;
    return answer;
  }
}

class _Clock {
  DateTime now = DateTime(2026, 12, 6, 10);
  DateTime call() => now;
  void advance(Duration d) => now = now.add(d);
}

Future<AppLock> _lock({
  MemoryLockVault? vault,
  _Clock? clock,
  _FakeBio? bio,
  String pin = '2580',
}) async {
  final l = AppLock(
    vault: vault ?? MemoryLockVault(),
    biometrics: bio ?? _FakeBio(available: false),
    hasher: _fast,
    clock: clock?.call,
  );
  await l.load();
  await l.enable(pin);
  return l;
}

void main() {
  group('what a PIN may be', () {
    test('4 to 6 digits only', () {
      expect(isValidPin('1357'), isTrue);
      expect(isValidPin('135792'), isTrue);
      expect(isValidPin('135'), isFalse);
      expect(isValidPin('1357924'), isFalse);
      expect(isValidPin('13a7'), isFalse);
      expect(isValidPin(' 1357'), isFalse);
    });

    test('the first PINs a stranger tries are refused when setting one', () {
      for (final p in ['0000', '111111', '1234', '123456', '9876', '4321']) {
        expect(isGuessablePin(p), isTrue, reason: p);
        expect(pinProblem(p), isNotNull, reason: p);
      }
      for (final p in ['2580', '1357', '904417', '1243']) {
        expect(isGuessablePin(p), isFalse, reason: p);
        expect(pinProblem(p), isNull, reason: p);
      }
    });
  });

  group('the stored PIN is a salted, iterated hash', () {
    test('verifies the right PIN and not a wrong one', () async {
      final record = await _fast.hash('2580');
      expect(record, startsWith(r'pbkdf2-sha256$2$'));
      expect(record, isNot(contains('2580')));
      expect(await _fast.verify('2580', record), isTrue);
      expect(await _fast.verify('2581', record), isFalse);
      expect(await _fast.verify('25800', record), isFalse);
    });

    test('a fresh salt each time, so the same PIN never stores the same',
        () async {
      expect(await _fast.hash('2580'), isNot(await _fast.hash('2580')));
    });

    test('the iteration count travels with the record', () async {
      // Made at 2 rounds, checked by a hasher configured for 30,000: it must
      // still verify, or raising the count would lock everybody out.
      final record = await _fast.hash('2580');
      const later = PinHasher(iterations: 30000, useIsolate: false);
      expect(await later.verify('2580', record), isTrue);
    });

    test('a malformed record verifies nothing', () async {
      for (final r in ['', 'plain', r'md5$1$a$b', r'pbkdf2-sha256$x$a$b',
          r'pbkdf2-sha256$2$!!$??']) {
        expect(await _fast.verify('2580', r), isFalse, reason: r);
      }
    });

    test('the production default is a real work factor', () {
      expect(const PinHasher().iterations, greaterThanOrEqualTo(30000));
    });
  });

  group('wrong guesses are slowed down', () {
    test('five free, then 30 s, 1 min, 5 min, 15 min, and an hour after', () {
      for (var i = 0; i < 5; i++) {
        expect(lockoutAfter(i), Duration.zero, reason: '$i');
      }
      expect(lockoutAfter(5), const Duration(seconds: 30));
      expect(lockoutAfter(6), const Duration(minutes: 1));
      expect(lockoutAfter(7), const Duration(minutes: 5));
      expect(lockoutAfter(8), const Duration(minutes: 15));
      expect(lockoutAfter(9), const Duration(hours: 1));
      expect(lockoutAfter(40), const Duration(hours: 1));
    });

    test('the fifth wrong PIN locks entry, even for the right PIN', () async {
      final clock = _Clock();
      final lock = await _lock(clock: clock);
      for (var i = 1; i <= 4; i++) {
        final r = await lock.submitPin('0001');
        expect(r.result, PinCheck.wrong);
        expect(r.triesLeft, 5 - i);
      }
      final fifth = await lock.submitPin('0001');
      expect(fifth.result, PinCheck.lockedOut);
      expect(fifth.wait, const Duration(seconds: 30));

      final right = await lock.submitPin('2580');
      expect(right.result, PinCheck.lockedOut,
          reason: 'during a lockout the PIN is not even checked');

      clock.advance(const Duration(seconds: 31));
      expect((await lock.submitPin('2580')).result, PinCheck.ok);
      expect(lock.failures, 0);
    });

    test('the delay grows with each wrong PIN after the lockout', () async {
      final clock = _Clock();
      final lock = await _lock(clock: clock);
      for (var i = 0; i < 5; i++) {
        await lock.submitPin('0001');
      }
      clock.advance(const Duration(seconds: 31));
      final sixth = await lock.submitPin('0001');
      expect(sixth.result, PinCheck.lockedOut);
      expect(sixth.wait, const Duration(minutes: 1));
    });

    test('restarting the app does not reset the count', () async {
      final clock = _Clock();
      final vault = MemoryLockVault();
      final lock = await _lock(vault: vault, clock: clock);
      for (var i = 0; i < 5; i++) {
        await lock.submitPin('0001');
      }
      final restarted = AppLock(
          vault: vault,
          biometrics: _FakeBio(available: false),
          hasher: _fast,
          clock: clock.call);
      await restarted.load();
      expect(restarted.locked, isTrue);
      expect(restarted.failures, 5);
      expect(restarted.lockoutRemaining(), greaterThan(Duration.zero));
      expect((await restarted.submitPin('2580')).result, PinCheck.lockedOut);
    });
  });

  group('coming back to the app', () {
    test('the grace rule', () {
      final t = DateTime(2026, 12, 6, 10);
      const g = Duration(seconds: 30);
      expect(shouldRelock(leftAt: null, now: t, grace: g), isFalse);
      expect(
          shouldRelock(leftAt: t, now: t.add(const Duration(seconds: 29)), grace: g),
          isFalse);
      expect(
          shouldRelock(leftAt: t, now: t.add(const Duration(seconds: 30)), grace: g),
          isTrue);
      expect(shouldRelock(leftAt: t, now: t, grace: Duration.zero), isTrue);
      // A clock set backwards is not a way round the lock.
      expect(
          shouldRelock(
              leftAt: t, now: t.subtract(const Duration(hours: 1)), grace: g),
          isTrue);
    });

    test('a cold start with the lock on starts locked', () async {
      final vault = MemoryLockVault();
      await _lock(vault: vault);
      final next = AppLock(
          vault: vault, biometrics: _FakeBio(available: false), hasher: _fast);
      await next.load();
      expect(next.enabled, isTrue);
      expect(next.locked, isTrue);
    });

    test('leaving shields at once; locks only after the grace period',
        () async {
      final clock = _Clock();
      final lock = await _lock(clock: clock);
      expect(lock.grace, const Duration(seconds: 30));

      lock.lifecycle(AppLifecycleState.inactive);
      expect(lock.shielded, isTrue, reason: 'Recents must not see content');
      lock.lifecycle(AppLifecycleState.paused);
      clock.advance(const Duration(seconds: 10));
      lock.lifecycle(AppLifecycleState.resumed);
      expect(lock.shielded, isFalse);
      expect(lock.locked, isFalse, reason: 'back within the grace period');

      lock.lifecycle(AppLifecycleState.paused);
      clock.advance(const Duration(seconds: 31));
      lock.lifecycle(AppLifecycleState.resumed);
      expect(lock.locked, isTrue);
    });

    test('a notification shade (inactive only) is not leaving', () async {
      final clock = _Clock();
      final lock = await _lock(clock: clock);
      await lock.setGrace(Duration.zero);
      lock.lifecycle(AppLifecycleState.inactive);
      clock.advance(const Duration(minutes: 5));
      lock.lifecycle(AppLifecycleState.resumed);
      expect(lock.locked, isFalse);
    });

    test('the biometric prompt itself does not relock', () async {
      final clock = _Clock();
      final bio = _FakeBio();
      final lock = await _lock(clock: clock, bio: bio);
      await lock.setGrace(Duration.zero);
      lock.lockNow();
      final ok = lock.unlockWithBiometrics();
      // The system prompt takes the app through these while it is up.
      lock.lifecycle(AppLifecycleState.inactive);
      lock.lifecycle(AppLifecycleState.paused);
      expect(await ok, isFalse, reason: 'biometrics were never switched on');

      expect(await lock.setBiometrics(true), isTrue);
      lock.lockNow();
      expect(await lock.unlockWithBiometrics(), isTrue);
      lock.lifecycle(AppLifecycleState.paused);
      lock.lifecycle(AppLifecycleState.resumed);
      expect(lock.locked, isFalse);
    });

    test('turning biometrics on asks for one first', () async {
      final bio = _FakeBio(answer: false);
      final lock = await _lock(bio: bio);
      expect(await lock.setBiometrics(true), isFalse);
      expect(lock.useBiometrics, isFalse);
      bio.answer = true;
      expect(await lock.setBiometrics(true), isTrue);
      expect(lock.useBiometrics, isTrue);
      expect(bio.asked, 2);
    });

    test('nothing happens while the lock is off', () async {
      final lock = AppLock(
          vault: MemoryLockVault(),
          biometrics: _FakeBio(available: false),
          hasher: _fast);
      await lock.load();
      lock.lifecycle(AppLifecycleState.paused);
      lock.lifecycle(AppLifecycleState.resumed);
      expect(lock.locked, isFalse);
      expect(lock.shielded, isFalse);
    });
  });

  group('turning it off and forgetting it', () {
    test('reset forgets the PIN, the settings and the lockout', () async {
      final vault = MemoryLockVault();
      final lock = await _lock(vault: vault);
      for (var i = 0; i < 5; i++) {
        await lock.submitPin('0001');
      }
      await lock.reset();
      expect(lock.enabled, isFalse);
      expect(lock.locked, isFalse);
      expect(vault.data, isEmpty);
    });

    test('a changed PIN replaces the old one', () async {
      final lock = await _lock();
      await lock.changePin('904417');
      expect(lock.pinLength, 6);
      expect((await lock.submitPin('2580')).result, PinCheck.wrong);
      expect((await lock.submitPin('904417')).result, PinCheck.ok);
    });
  });
}
