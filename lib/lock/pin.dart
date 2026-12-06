/// The rules of the app-lock PIN, kept pure so every one of them has a test.
///
/// NOT A SECURITY BOUNDARY ON ITS OWN, and worth saying so where the hashing
/// lives. A 4–6 digit PIN has at most a million values; no hash makes guessing
/// a million values slow for somebody who already holds the stored record. What
/// keeps the record away from them is the Keychain / Android Keystore it is
/// stored in (flutter_secure_storage), and what keeps guessing slow on the
/// phone itself is the escalating lockout below. The salted, iterated hash is
/// there so the record is not the PIN — people reuse PINs, and the phone's
/// unlock code is the likeliest one to be reused.
library;

import 'dart:convert';
import 'dart:math' show Random, min;

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show compute;

import '../offline/payload_crypto.dart' show constantTimeEquals;

const kPinMinLength = 4;
const kPinMaxLength = 6;

/// Wrong PINs allowed before the first lockout.
const kPinFreeAttempts = 5;

/// 4–6 digits, nothing else.
bool isValidPin(String pin) =>
    pin.length >= kPinMinLength &&
    pin.length <= kPinMaxLength &&
    RegExp(r'^\d+$').hasMatch(pin);

/// The PINs a stranger tries first: one digit repeated (0000, 111111) and a
/// straight run up or down (1234, 987654). Refused when SETTING a PIN — not
/// when entering one, which would lock out somebody whose old PIN predates
/// the rule.
bool isGuessablePin(String pin) {
  if (pin.isEmpty) return false;
  if (pin.split('').toSet().length == 1) return true;
  var up = true, down = true;
  for (var i = 1; i < pin.length; i++) {
    final d = pin.codeUnitAt(i) - pin.codeUnitAt(i - 1);
    if (d != 1) up = false;
    if (d != -1) down = false;
  }
  return up || down;
}

/// Why a PIN cannot be used, or null when it can.
String? pinProblem(String pin) {
  if (!isValidPin(pin)) return 'Use 4 to 6 digits.';
  if (isGuessablePin(pin)) {
    return 'That one is too easy to guess. Try a less obvious PIN.';
  }
  return null;
}

/// How long to wait after this many consecutive wrong PINs.
///
/// Five free tries, then 30 s, 1 min, 5 min, 15 min, and an hour for every
/// wrong PIN after that. Escalating rather than a hard wipe: a child with the
/// phone should be slowed down, not able to delete the owner's data by
/// tapping.
Duration lockoutAfter(int failures) {
  if (failures < kPinFreeAttempts) return Duration.zero;
  const steps = [
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 5),
    Duration(minutes: 15),
    Duration(hours: 1),
  ];
  return steps[min(failures - kPinFreeAttempts, steps.length - 1)];
}

/// Whether coming back to the app should ask for the PIN again.
///
/// [leftAt] is when the app went to the background; null means it never did
/// (a notification shade or a permission dialog makes it inactive, not
/// backgrounded, and that is not leaving). A clock that has gone BACKWARDS is
/// treated as long enough — otherwise setting the date back would be a way
/// round the lock.
bool shouldRelock({
  required DateTime? leftAt,
  required DateTime now,
  required Duration grace,
}) {
  if (leftAt == null) return false;
  final away = now.difference(leftAt);
  if (away.isNegative) return true;
  return away >= grace;
}

/// The grace periods offered in Settings, in the order shown.
const kGraceChoices = <Duration>[
  Duration.zero,
  Duration(seconds: 30),
  Duration(minutes: 1),
  Duration(minutes: 5),
];

String graceLabel(Duration d) {
  if (d == Duration.zero) return 'Immediately';
  if (d.inMinutes >= 1) {
    return d.inMinutes == 1 ? 'After 1 minute' : 'After ${d.inMinutes} minutes';
  }
  return 'After ${d.inSeconds} seconds';
}

/// PBKDF2-HMAC-SHA256 over the PIN with a random salt.
///
/// The record carries its own algorithm, iteration count and salt —
/// `pbkdf2-sha256$<iterations>$<salt>$<hash>` — so the count can be raised in a
/// later release without invalidating anybody's PIN: an old record still
/// verifies with the count it was made with.
///
/// 30,000 iterations: measured at ~230 ms on a desktop in AOT Dart, which is
/// roughly a second on a mid-range phone. Run off the UI thread ([useIsolate])
/// so the keypad does not freeze while it works.
class PinHasher {
  const PinHasher({this.iterations = 30000, this.useIsolate = true});

  final int iterations;

  /// False in widget tests, whose fake clock cannot wait for an isolate.
  final bool useIsolate;

  static const _scheme = 'pbkdf2-sha256';

  Future<String> hash(String pin, {List<int>? salt}) async {
    final s = salt ?? _randomSalt();
    final out = await _derive(pin, s, iterations);
    return '$_scheme\$$iterations\$${base64Encode(s)}\$${base64Encode(out)}';
  }

  Future<bool> verify(String pin, String record) async {
    final parts = record.split(r'$');
    if (parts.length != 4 || parts[0] != _scheme) return false;
    final rounds = int.tryParse(parts[1]);
    if (rounds == null || rounds < 1) return false;
    final List<int> salt, want;
    try {
      salt = base64Decode(parts[2]);
      want = base64Decode(parts[3]);
    } on FormatException {
      return false;
    }
    final got = await _derive(pin, salt, rounds);
    return constantTimeEquals(got, want);
  }

  Future<List<int>> _derive(String pin, List<int> salt, int rounds) {
    final job = (pin: pin, salt: salt, rounds: rounds);
    // compute() rather than Isolate.run: it is a background isolate on the
    // phones and runs in place on the web harness, which has no isolates.
    return useIsolate ? compute(_pbkdf2, job) : _pbkdf2(job);
  }

  static List<int> _randomSalt() {
    final r = Random.secure();
    return List<int>.generate(16, (_) => r.nextInt(256));
  }
}

Future<List<int>> _pbkdf2(({String pin, List<int> salt, int rounds}) job) async {
  final key = await Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: job.rounds,
    bits: 256,
  ).deriveKey(secretKey: SecretKey(utf8.encode(job.pin)), nonce: job.salt);
  return key.extractBytes();
}
