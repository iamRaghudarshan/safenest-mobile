/// Who is signed in, and to WHICH SafeNest.
///
/// The second half is not a detail. Every customer runs their own copy on their
/// own machine, so there is no such thing as "the server" — the address is
/// something this app is told and must never assume. There is deliberately no
/// default and no fallback: a hard-coded address was a real bug in the desktop
/// product, where every customer's screen ended up advertising the publisher's
/// own domain as though it were theirs.
///
/// The token lives in the Keychain on iOS and the Keystore on Android, not in
/// SharedPreferences — that is a plain XML file, readable by anything with root,
/// and this token opens somebody's financial records.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dart:async';

import 'api.dart';
import 'grid_snapshot.dart';
import 'push.dart';
import 'masters.dart';
import 'temp_files.dart';
import 'thumb_cache.dart';

/// The password was right, and the account wants a code as well.
///
/// Thrown by [Session.signIn] rather than returned, so that every existing
/// caller keeps its shape and a caller that has NOT been taught about codes
/// fails loudly instead of silently treating half a sign-in as a whole one.
/// It carries the address because the second step has to go to the same server
/// the first one did, and threading it through beats stashing it on the
/// session where nothing says when it stops being valid.
class TwoFactorRequired implements Exception {
  TwoFactorRequired({
    required this.url,
    required this.challenge,
    required this.methods,
  });

  final String url;
  final String challenge;

  /// What the server will accept — `totp`, `recovery`, or both. Named so the
  /// screen can say so: somebody who has lost their phone should not have to
  /// guess that a recovery code goes in the same box.
  final List<String> methods;

  bool get acceptsRecovery => methods.contains('recovery');

  @override
  String toString() => 'TwoFactorRequired($url)';
}

class Session extends ChangeNotifier {
  static const _store = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );
  static const _kUrl = 'server.url';
  static const _kToken = 'server.token';
  /// Every address that has actually WORKED, most recent first.
  ///
  /// In plain preferences rather than the secure store: these are addresses,
  /// not credentials, and the token beside them is what needs protecting. Kept
  /// because one computer usually has two — a home address and a domain — and
  /// which one works depends on where the phone is.
  static const _kKnown = 'server.known';

  /// EVERY address becomes this one, when it is set.
  ///
  /// Set ONLY by `web_main.dart`, the browser harness, and never in a shipped
  /// build. A Flutter web page has to reach its server through the origin it
  /// was served from — anything else is a cross-origin request the browser
  /// refuses — so the harness serves the app and proxies the API from one
  /// address. Typing the real domain into the sign-in box therefore fails with
  /// "Cannot reach your SafeNest", which is a true sentence about a situation
  /// nobody should have to understand to look at a screen.
  ///
  /// It belongs here rather than in `Api` because `baseUrl` is not only used
  /// for API calls: a dozen screens build photo and document URLs from it
  /// directly, and overriding only the API client would leave every image
  /// going cross-origin while the JSON worked.
  static String? forcedAddress;

  String? _baseUrl;
  String? _token;
  Map<String, dynamic>? _user;
  bool _loading = true;

  String? get baseUrl => _baseUrl;
  Map<String, dynamic>? get user => _user;
  bool get loading => _loading;
  bool get signedIn => _token != null && _baseUrl != null;

  /// Set when the customer's copy refuses on licence grounds. The app shows one
  /// notice rather than each screen reporting it as its own failure.
  ApiError? _licence;
  ApiError? get licenceBlock => _licence;

  void clearLicenceBlock() {
    if (_licence == null) return;
    _licence = null;
    notifyListeners();
  }

  Api get api => Api(
        baseUrl: _baseUrl ?? '',
        token: _token,
        onLicenceBlocked: (e) {
          if (_licence?.message == e.message) return;   // do not loop on repeats
          _licence = e;
          notifyListeners();
        },
      );

  /// The user's category and bank lists, fetched once per run.
  ///
  /// Lives on the Session rather than in each screen because a record sheet and
  /// the Masters screen must agree: editing a category there has to change what
  /// the sheet offers here, and two independent caches would drift until the
  /// app was restarted.
  ///
  /// `() => api`, not `api` — see MasterCache. And cleared on sign-out below,
  /// because these lists are per USER: a household member signing in after
  /// somebody else would otherwise be offered the previous person's categories.
  late final MasterCache masters = MasterCache(() => api);

  /// Addresses that have signed in successfully before.
  static Future<List<String>> knownAddresses() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_kKnown) ?? const [];
  }

  /// Remember one, newest first, without duplicates.
  ///
  /// Recorded only AFTER a sign-in succeeds. Remembering what was typed would
  /// fill the list with the typos and half-guesses somebody made on the way to
  /// the address that worked.
  static Future<void> _remember(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_kKnown) ?? <String>[];
    list.remove(url);
    list.insert(0, url);
    // Three is enough for home, away, and one more; a longer list is a wall of
    // chips nobody reads.
    await prefs.setStringList(_kKnown, list.take(3).toList());
  }

  Future<void> restore() async {
    _baseUrl = forcedAddress ?? await _store.read(key: _kUrl);
    _token = await _store.read(key: _kToken);
    if (signedIn) {
      // Confirm the token is still good rather than assuming. Changing the
      // password bumps users.token_version on the server, which kills every
      // existing token — so a stored one can be perfectly well-formed and dead.
      try {
        final me = await api.get('/api/auth/me');
        _user = (me is Map && me['user'] is Map)
            ? Map<String, dynamic>.from(me['user'] as Map)
            : (me is Map ? Map<String, dynamic>.from(me) : null);
      } on ApiError catch (e) {
        // Only a refusal clears it. Being unable to REACH the computer is not a
        // reason to sign somebody out — the laptop is asleep, not hostile, and
        // making them type their password again for that would be its own bug.
        if (e.status == 401) await signOut();
      }

      // REGISTER FOR PUSH HERE TOO, not only in signIn().
      //
      // signIn() runs once, the first time somebody uses this phone. Every
      // launch after that restores the saved session and never goes near it —
      // so an existing user who UPDATED to a build with push would never
      // register, and push would appear broken for exactly the people who
      // already had the app. Which is everybody, after the first release.
      //
      // Safe to call repeatedly: Push.start() returns early once started, and
      // the server upserts on the token rather than inserting.
      if (signedIn) {
        unawaited(Push.instance.start(api).catchError((_) => false));
      }
    }
    _loading = false;
    notifyListeners();
  }

  /// `address` is whatever the person typed: safenest.example.com,
  /// https://SafeNest.Example.com/, or a LAN address with a port.
  Future<void> signIn(String address, String email, String password) async {
    final url = normaliseAddress(address);
    final probe = Api(baseUrl: url);

    // Confirm this address is a SafeNest before sending a password to it. A
    // domain that resolves to somebody else's site answers 200 perfectly
    // happily; the desktop app checks the same marker for the same reason.
    try {
      final health = await probe.get('/api/health');
      if (health is! Map || health['service'] != 'finmate-api') {
        throw ApiError(0,
            'That address answered, but it is not a SafeNest. Check it and try again.');
      }
    } on ApiError {
      rethrow;
    }

    final out = await probe.post('/api/auth/login', {
      'email': email.trim(),
      'password': password,
    });
    // THE ACCOUNT ASKED FOR A CODE. The server withholds the session here and
    // hands back a short-lived challenge instead, which is the right shape: a
    // token issued before the second factor is checked would make the second
    // factor decorative.
    //
    // This used to be a dead end — the app said "not supported in the phone
    // app yet" and stopped, which meant that turning on two-step sign-in
    // anywhere locked you out of the phone entirely, including the owner's own
    // account. It is not an error condition; it is half of a sign-in, and the
    // caller is told so rather than being handed a sentence to display.
    if (out is Map && out['two_factor'] == true) {
      final challenge = out['challenge'];
      if (challenge is! String || challenge.isEmpty) {
        throw ApiError(0, 'That account needs a code, but none was offered.');
      }
      throw TwoFactorRequired(
        url: url,
        challenge: challenge,
        methods: [
          for (final m in (out['methods'] as List? ?? const ['totp']))
            m.toString(),
        ],
      );
    }

    await _adopt(url, out);
  }

  /// Finish a sign-in that asked for a code.
  ///
  /// `challenge` comes from the [TwoFactorRequired] thrown by [signIn]. The
  /// code is either the six digits from the authenticator or one of the
  /// recovery codes, and the server decides which — the app does not try to
  /// tell them apart, because a recovery code that looks wrong to a regex here
  /// is a person locked out by a guess this end.
  Future<void> completeTwoFactor({
    required String url,
    required String challenge,
    required String code,
  }) async {
    final probe = Api(baseUrl: url);
    final out = await probe.post('/api/auth/login/2fa', {
      'challenge': challenge,
      'code': code.trim(),
    });
    await _adopt(url, out);
  }

  /// Everything that happens once a token exists, whichever door it came
  /// through. Shared rather than duplicated: a sign-in that skipped `_remember`
  /// or the profile fetch would look like it worked and then behave subtly
  /// differently for the rest of the session.
  Future<void> _adopt(String url, dynamic out) async {
    final token = (out is Map) ? (out['token'] ?? out['access_token']) : null;
    if (token is! String || token.isEmpty) {
      throw ApiError(0, 'Signed in, but no session came back.');
    }

    _baseUrl = url;
    _token = token;
    await _store.write(key: _kUrl, value: url);
    await _store.write(key: _kToken, value: token);
    await _remember(url);

    final me = await api.get('/api/auth/me');
    _user = (me is Map && me['user'] is Map)
        ? Map<String, dynamic>.from(me['user'] as Map)
        : (me is Map ? Map<String, dynamic>.from(me) : null);
    notifyListeners();

    // Register for push, if this build was compiled with a Firebase project.
    // Deliberately after the session exists and deliberately not awaited: it
    // is a convenience on top of notifications the server already records, and
    // nobody should watch a spinner for it.
    unawaited(Push.instance.start(api).catchError((_) => false));
  }

  /// Re-read the signed-in user. Called after editing a profile so the name on
  /// screen matches what was just saved, rather than waiting for a restart.
  Future<void> refreshUser() async {
    try {
      final me = await api.get('/api/auth/me');
      _user = (me is Map && me['user'] is Map)
          ? Map<String, dynamic>.from(me['user'] as Map)
          : (me is Map ? Map<String, dynamic>.from(me) : null);
      notifyListeners();
    } on ApiError {
      // Not worth surfacing: the save already succeeded, and the name will be
      // right at the next launch regardless.
    }
  }

  /// Point the app at a different address for the SAME computer.
  ///
  /// Needed because the address is not one thing for ever: at home the phone
  /// should use 192.168.x.x and talk to the machine directly, and away from home
  /// it needs the domain. Before this, changing it meant signing out — which
  /// discarded a perfectly good session over what is only a different way of
  /// reaching the same server.
  ///
  /// The existing token is TESTED against the new address rather than assumed.
  /// If it still works this is the same computer and the session stands; if it
  /// does not, the address points somewhere else and signing in again is the
  /// honest outcome. Nothing is written until one of those is known.
  Future<bool> changeAddress(String address) async {
    final url = normaliseAddress(address);
    final probe = Api(baseUrl: url, token: _token);

    final health = await probe.get('/api/health');
    if (health is! Map || health['service'] != 'finmate-api') {
      throw ApiError(0,
          'That address answered, but it is not a SafeNest. Check it and try again.');
    }

    var stillSignedIn = true;
    try {
      await probe.get('/api/auth/me');
    } on ApiError catch (e) {
      if (e.status == 401) {
        stillSignedIn = false;
      } else {
        rethrow;   // unreachable, or a licence block — not a reason to sign out
      }
    }

    _baseUrl = url;
    await _store.write(key: _kUrl, value: url);
    if (stillSignedIn) await _remember(url);
    if (!stillSignedIn) {
      _token = null;
      _user = null;
      await _store.delete(key: _kToken);
    }
    notifyListeners();
    return stillSignedIn;
  }

  Future<void> signOut() async {
    // Unregister BEFORE the token goes — the call needs the session it is
    // about to end. A handset that signs out without this keeps receiving the
    // previous account's reminders, which on a shared family phone means one
    // person's records announcing themselves to another.
    await Push.instance.forget(api);
    _token = null;
    _user = null;
    // Whoever signs in next has their OWN categories and banks — masters are
    // per-user rows. Keeping them would show one household member the previous
    // one's lists, which is both wrong and a small leak of what they file.
    masters.forget();
    // The saved photo timeline and thumbnails are this person's pictures;
    // the next person to sign in on this phone must not see them.
    unawaited(GridSnapshot.clearAll());
    unawaited(ThumbStore.instance.clear());
    // Documents opened and photos shared are decrypted copies on disk.
    unawaited(sweepPrivateTemp());
    // The address is deliberately KEPT. Signing out is not forgetting which
    // computer is yours, and making somebody retype it every time is friction
    // with nothing behind it.
    await _store.delete(key: _kToken);
    notifyListeners();
  }

  /// Accepts what a person would actually type; always returns a real base URL.
  ///
  /// http is allowed ONLY for a private address. Over the internet it would send
  /// the password in the clear; on a home network, insisting on https would make
  /// the app unusable for someone who has not set up a domain, which is most
  /// people on the day they install it.
  static String normaliseAddress(String raw) {
    // The harness answers for every address, including an empty one.
    if (forcedAddress != null) return forcedAddress!;
    // Lower case, because host names are case-insensitive and the remembered
    // address list is not: without this, "SafeNest.example.com" and
    // "safenest.example.com" are the same computer and two separate chips on
    // the sign-in screen.
    var s = raw.trim().toLowerCase().replaceAll(RegExp(r'/+$'), '');
    if (s.isEmpty) throw ApiError(0, 'Type the address of your SafeNest.');
    if (s.startsWith('http://')) {
      // AN EXPLICIT http:// IS STILL ONLY FOR HOME. This used to be passed
      // through as typed, so "http://my-domain.com" sent the password over the
      // internet in the clear on Android (dart:io does not apply the network
      // security config) while iOS refused it with an unexplained failure.
      final host = Uri.tryParse(s)?.host ?? '';
      if (!_isPrivateHost(host)) {
        throw ApiError(0,
            'Plain http:// only works for a computer on your own Wi-Fi. Over '
            'the internet use https:// so your password is not sent in the clear.');
      }
      return s;
    }
    if (!s.startsWith('https://')) {
      final host = s.split(':').first.split('/').first;
      s = '${_isPrivateHost(host) ? 'http' : 'https'}://$s';
    }
    return s;
  }

  static bool _isPrivateHost(String host) =>
      host == 'localhost' ||
      host.endsWith('.local') ||
      RegExp(r'^10\.').hasMatch(host) ||
      RegExp(r'^192\.168\.').hasMatch(host) ||
      RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(host) ||
      RegExp(r'^127\.').hasMatch(host);
}
