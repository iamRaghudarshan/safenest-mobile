/// The app lock: a PIN, optionally a fingerprint or face, in front of the
/// whole app and always in front of the vault.
///
/// OPTIONAL BUT ENCOURAGED. A fresh install has it off — a lock nobody asked
/// for, on the first launch, before they have seen the app, is the one most
/// often switched off again in irritation. It is offered where it matters
/// most (the first time the vault is opened) and lives in Profile → App lock.
///
/// WHAT IT COVERS AND WHEN:
///   * cold start, when enabled: locked until the PIN or biometric is given;
///   * leaving the app: the moment it stops being active a privacy shield is
///     drawn over everything, so the Recents thumbnail is the shield and not
///     somebody's records; on return, if it was away longer than the grace
///     period, it locks;
///   * the vault: always asks, lock enabled or not-yet-enabled aside — see
///     VaultScreen.
///
/// Forgetting the PIN is answered by signing out (see LockScreen): the PIN is
/// not recoverable, and the SafeNest password on the owner's computer is the
/// thing that proves who they are.
///
/// Every piece of state that matters — the PIN record, the settings, and the
/// count of wrong guesses with its lockout — is in the Keychain / Keystore,
/// not SharedPreferences. A lockout kept in a plain XML file is one that
/// clearing the app's preferences undoes.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

import '../secure_options.dart';
import 'pin.dart';

/// Where the lock keeps its state. An interface so a test can hold it in a map.
abstract class LockVault {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SecureLockVault implements LockVault {
  const SecureLockVault([this._s = kSecureStorage]);
  final FlutterSecureStorage _s;

  @override
  Future<String?> read(String key) => _s.read(key: key);
  @override
  Future<void> write(String key, String value) =>
      _s.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _s.delete(key: key);
}

class MemoryLockVault implements LockVault {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// Fingerprint / face. An interface for the same reason.
abstract class BiometricAuth {
  Future<bool> isAvailable();
  Future<bool> authenticate(String reason);
}

class PlatformBiometrics implements BiometricAuth {
  PlatformBiometrics();
  final _auth = LocalAuthentication();

  @override
  Future<bool> isAvailable() async {
    if (kIsWeb) return false;
    try {
      if (!await _auth.canCheckBiometrics) return false;
      return (await _auth.getAvailableBiometrics()).isNotEmpty;
    } catch (e) {
      debugPrint('[applock] biometrics unavailable: $e');
      return false;
    }
  }

  @override
  Future<bool> authenticate(String reason) async {
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        // The app's own PIN is the fallback, not the phone's: allowing the
        // device passcode here would make the app PIN optional for anyone who
        // knows how to unlock the phone, which is the person most likely to
        // be holding it.
        biometricOnly: true,
        persistAcrossBackgrounding: true,
      );
    } catch (e) {
      // Cancelled, locked out by the OS, no sensor, nothing enrolled: every
      // one of them means "use the PIN", so they collapse to false here and
      // the reason is logged rather than spread through the UI.
      debugPrint('[applock] biometric prompt failed: $e');
      return false;
    }
  }
}

enum PinCheck { ok, wrong, lockedOut }

@immutable
class PinAttempt {
  const PinAttempt(this.result, {this.wait = Duration.zero, this.triesLeft = 0});
  final PinCheck result;

  /// For [PinCheck.lockedOut]: how long until another try is accepted.
  final Duration wait;

  /// For [PinCheck.wrong]: tries left before the next lockout.
  final int triesLeft;
}

class AppLock extends ChangeNotifier {
  AppLock({
    LockVault? vault,
    BiometricAuth? biometrics,
    PinHasher? hasher,
    DateTime Function()? clock,
  })  : _vault = vault ?? const SecureLockVault(),
        _bio = biometrics ?? PlatformBiometrics(),
        _hasher = hasher ?? const PinHasher(),
        _now = clock ?? DateTime.now;

  static const _kConfig = 'applock.config';
  static const _kFailures = 'applock.failures';
  static const _kUntil = 'applock.until';

  final LockVault _vault;
  final BiometricAuth _bio;
  final PinHasher _hasher;
  final DateTime Function() _now;

  bool _loaded = false;
  bool _enabled = false;
  bool _useBiometrics = false;
  bool _biometricAvailable = false;
  Duration _grace = const Duration(seconds: 30);
  int _pinLength = kPinMinLength;
  String? _pinRecord;

  bool _locked = false;
  bool _shielded = false;
  int _failures = 0;
  DateTime? _until;
  DateTime? _leftAt;
  DateTime? _lastAuth;
  bool _authenticating = false;
  DateTime? _ignoreLifecycleUntil;

  bool get loaded => _loaded;
  bool get enabled => _enabled;
  bool get useBiometrics => _useBiometrics && _biometricAvailable;
  bool get biometricAvailable => _biometricAvailable;
  Duration get grace => _grace;
  int get pinLength => _pinLength;

  /// The lock screen is up.
  bool get locked => _enabled && _locked;

  /// The privacy cover is up (the app is not in the foreground).
  bool get shielded => _enabled && _shielded;

  /// Wrong PINs since the last right one.
  int get failures => _failures;

  /// Read the saved settings. Locks immediately when the lock is on, because
  /// this runs at launch and a cold start is the plainest case of "returning".
  Future<void> load() async {
    try {
      final raw = await _vault.read(_kConfig);
      if (raw != null) {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        _pinRecord = j['pin'] as String?;
        _enabled = j['enabled'] == true && _pinRecord != null;
        _useBiometrics = j['bio'] == true;
        _grace = Duration(seconds: (j['grace'] as num?)?.toInt() ?? 30);
        _pinLength = (j['len'] as num?)?.toInt() ?? kPinMinLength;
      }
      _failures = int.tryParse(await _vault.read(_kFailures) ?? '') ?? 0;
      final until = int.tryParse(await _vault.read(_kUntil) ?? '');
      _until = until == null ? null : DateTime.fromMillisecondsSinceEpoch(until);
    } catch (e) {
      // A Keystore that throws cannot tell us whether a lock was ever set, so
      // there is no PIN to check against either way; this opens rather than
      // presenting a lock screen nothing could satisfy. Logged, because it
      // would mean the platform's secure storage is broken on this phone —
      // in which case the session token beside it is unreadable too, and the
      // app is at the sign-in screen regardless.
      debugPrint('[applock] could not read settings: $e');
    }
    _biometricAvailable = await _bio.isAvailable();
    _locked = _enabled;
    _loaded = true;
    notifyListeners();
  }

  Future<void> _saveConfig() => _vault.write(
        _kConfig,
        jsonEncode({
          'enabled': _enabled,
          'pin': _pinRecord,
          'bio': _useBiometrics,
          'grace': _grace.inSeconds,
          'len': _pinLength,
        }),
      );

  /// Turn the lock on with a new PIN. The caller has already had it typed
  /// twice and checked with [pinProblem].
  Future<void> enable(String pin, {bool biometrics = false}) async {
    assert(isValidPin(pin));
    _pinRecord = await _hasher.hash(pin);
    _pinLength = pin.length;
    _enabled = true;
    _useBiometrics = biometrics;
    _locked = false;
    _lastAuth = _now();
    await _resetFailures();
    await _saveConfig();
    notifyListeners();
  }

  Future<void> changePin(String pin) async {
    assert(isValidPin(pin));
    _pinRecord = await _hasher.hash(pin);
    _pinLength = pin.length;
    await _saveConfig();
    notifyListeners();
  }

  Future<void> disable() async {
    _enabled = false;
    _locked = false;
    _shielded = false;
    _pinRecord = null;
    _useBiometrics = false;
    await _resetFailures();
    await _vault.delete(_kConfig);
    notifyListeners();
  }

  /// Turning biometrics ON asks for one first, so it is never enabled for a
  /// face or finger the phone does not actually recognise. Returns whether
  /// the setting is now what was asked for.
  Future<bool> setBiometrics(bool on) async {
    if (on) {
      if (!_biometricAvailable) return false;
      if (!await _runBiometric('Confirm it is you to use this for SafeNest')) {
        return false;
      }
    }
    _useBiometrics = on;
    await _saveConfig();
    notifyListeners();
    return true;
  }

  Future<void> setGrace(Duration d) async {
    _grace = d;
    await _saveConfig();
    notifyListeners();
  }

  /// Forget the lock entirely — on sign-out, and on "I forgot my PIN". The
  /// next person to sign in on this phone sets their own.
  Future<void> reset() async {
    _enabled = false;
    _locked = false;
    _shielded = false;
    _pinRecord = null;
    _useBiometrics = false;
    _grace = const Duration(seconds: 30);
    _lastAuth = null;
    _failures = 0;
    _until = null;
    for (final k in const [_kConfig, _kFailures, _kUntil]) {
      try {
        await _vault.delete(k);
      } catch (e) {
        debugPrint('[applock] could not clear $k: $e');
      }
    }
    notifyListeners();
  }

  /// How long until a PIN will be accepted again; zero when it will now.
  Duration lockoutRemaining() {
    final u = _until;
    if (u == null) return Duration.zero;
    final left = u.difference(_now());
    return left.isNegative ? Duration.zero : left;
  }

  /// Check a PIN — for the lock screen and for the vault alike, so a wrong
  /// guess at either counts towards the same lockout.
  Future<PinAttempt> submitPin(String pin) async {
    final wait = lockoutRemaining();
    if (wait > Duration.zero) return PinAttempt(PinCheck.lockedOut, wait: wait);
    final record = _pinRecord;
    final ok = record != null && await _hasher.verify(pin, record);
    if (ok) {
      await _resetFailures();
      _unlocked();
      return const PinAttempt(PinCheck.ok);
    }
    _failures++;
    final lockout = lockoutAfter(_failures);
    _until = lockout > Duration.zero ? _now().add(lockout) : null;
    await _vault.write(_kFailures, '$_failures');
    if (_until != null) {
      await _vault.write(_kUntil, '${_until!.millisecondsSinceEpoch}');
    }
    notifyListeners();
    if (lockout > Duration.zero) {
      return PinAttempt(PinCheck.lockedOut, wait: lockout);
    }
    return PinAttempt(PinCheck.wrong,
        triesLeft: kPinFreeAttempts - _failures);
  }

  /// Ask for a fingerprint or face. True when it matched.
  Future<bool> unlockWithBiometrics(
      {String reason = 'Unlock SafeNest'}) async {
    if (!useBiometrics) return false;
    if (lockoutRemaining() > Duration.zero) return false;
    final ok = await _runBiometric(reason);
    if (ok) {
      await _resetFailures();
      _unlocked();
    }
    return ok;
  }

  Future<bool> _runBiometric(String reason) async {
    _authenticating = true;
    try {
      return await _bio.authenticate(reason);
    } finally {
      _authenticating = false;
      // The system prompt takes the app through inactive (and on some phones
      // paused) and back. Those transitions are the prompt, not the person
      // leaving, and treating them as leaving would lock again the instant
      // the lock opened.
      _ignoreLifecycleUntil = _now().add(const Duration(seconds: 2));
      _leftAt = null;
    }
  }

  /// Proved who they are within [window] — used by the vault so that opening
  /// it straight after unlocking the app does not ask twice in a row.
  bool authenticatedWithin(Duration window) {
    final t = _lastAuth;
    if (t == null) return false;
    final d = _now().difference(t);
    return !d.isNegative && d <= window;
  }

  void lockNow() {
    if (!_enabled) return;
    _locked = true;
    notifyListeners();
  }

  void _unlocked() {
    _locked = false;
    _shielded = false;
    _lastAuth = _now();
    notifyListeners();
  }

  Future<void> _resetFailures() async {
    if (_failures == 0 && _until == null) return;
    _failures = 0;
    _until = null;
    await _vault.delete(_kFailures);
    await _vault.delete(_kUntil);
  }

  /// Fed every lifecycle change by LockLifecycleGuard.
  void lifecycle(AppLifecycleState state) {
    if (!_enabled) return;
    final now = _now();
    final ignoring = _authenticating ||
        (_ignoreLifecycleUntil != null && now.isBefore(_ignoreLifecycleUntil!));
    switch (state) {
      case AppLifecycleState.inactive:
        if (ignoring) return;
        if (!_shielded) {
          _shielded = true;
          notifyListeners();
        }
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        if (ignoring) return;
        _leftAt ??= now;
        if (!_shielded) {
          _shielded = true;
          notifyListeners();
        }
      case AppLifecycleState.resumed:
        if (!ignoring &&
            shouldRelock(leftAt: _leftAt, now: now, grace: _grace)) {
          _locked = true;
        }
        _leftAt = null;
        _shielded = false;
        notifyListeners();
      case AppLifecycleState.detached:
        break;
    }
  }
}
