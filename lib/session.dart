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

import 'error_report.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dart:async';

import 'api.dart';
import 'connect_route.dart';
import 'grid_snapshot.dart';
import 'lan_bridge.dart';
import 'push.dart';
import 'masters.dart';
import 'pairing.dart';
import 'secure_options.dart';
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
    this.emailHint,
    this.emailUnavailable = false,
  });

  final String url;
  final String challenge;

  /// e.g. "r•••@gmail.com" — where an emailed code would go.
  final String? emailHint;

  /// Email codes are on for the account but the server cannot send mail now.
  final bool emailUnavailable;

  /// What the server will accept — `totp`, `recovery`, or both. Named so the
  /// screen can say so: somebody who has lost their phone should not have to
  /// guess that a recovery code goes in the same box.
  final List<String> methods;

  bool get acceptsRecovery => methods.contains('recovery');

  @override
  String toString() => 'TwoFactorRequired($url)';
}

/// Whether a token issued at [issuedAt] should be swapped for a fresh one.
///
/// Sessions last 30 days on the server and renewal is sliding, so asking once
/// a day is plenty and never lets an app that is opened regularly reach the
/// sign-in screen. Unknown (a token stored before this was recorded) and a
/// clock that has gone backwards both count as stale: the cost of an
/// unnecessary refresh is one request, the cost of a missed one is a sign-in.
bool tokenNeedsRefresh(DateTime? issuedAt, DateTime now,
    {Duration maxAge = const Duration(days: 1)}) {
  if (issuedAt == null) return true;
  final age = now.difference(issuedAt);
  return age.isNegative || age >= maxAge;
}

class Session extends ChangeNotifier {
  /// [store] is for tests; the app uses the shared secure options — see
  /// secure_options.dart for the Android data-loss bug two different sets of
  /// options caused.
  ///
  /// [probe] and [netKind] are for tests too: the LAN proof and "which network
  /// am I on" are the two things a test must be able to decide.
  Session({
    FlutterSecureStorage? store,
    LanProbe? probe,
    Future<NetKind> Function()? netKind,
    @visibleForTesting Api Function(Api real)? wrapApi,
  })  : _store = store ?? kSecureStorage,
        _probe = probe ?? proveLan,
        _netKind = netKind ?? currentNetKind,
        // ignore: prefer_initializing_formals
        _wrapApi = wrapApi {
    // Where an uncaught error is reported: the computer this phone uses now.
    ErrorReport.baseUrl = () => _baseUrl;
  }

  final FlutterSecureStorage _store;

  /// Tests only: lets a widget test stand a fake in for every request this
  /// session makes (sign-in, the second step, and [api]) without a socket.
  final Api Function(Api real)? _wrapApi;
  Api _mk(Api a) => _wrapApi == null ? a : _wrapApi(a);
  final LanProbe _probe;
  final Future<NetKind> Function() _netKind;
  static const _kUrl = 'server.url';
  static const _kToken = 'server.token';

  /// When the stored token was issued (ms since epoch), so [refreshIfStale]
  /// knows whether it is worth renewing.
  static const _kTokenAt = 'server.token.at';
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

  /// The ACTIVE address — what every request and every photo URL uses. Either
  /// the internet route or a LAN address that has proven itself; see
  /// connect_route.dart. Changes when the phone moves between networks.
  String? _baseUrl;

  /// The address signed in with (what is stored). The "home" of the session;
  /// the active address is derived from it and from [_connect].
  String? _home;
  String? _token;
  Map<String, dynamic>? _user;
  bool _loading = true;

  String? get baseUrl => _baseUrl;

  /// The address that was signed in with — shown and edited in Profile, and
  /// the identity of this account's local caches (which must not split in two
  /// when the phone walks in and out of the house).
  String? get homeAddress => _home ?? _baseUrl;

  // --- direct on home Wi-Fi ------------------------------------------------

  ConnectInfo? _connect;
  RouteKind _route = RouteKind.internet;
  DirectMode _mode = DirectMode.ask;

  /// "Connect directly" / "Keep using internet" given WITHOUT "Remember my
  /// choice". Lasts until the phone leaves that network, so walking back in
  /// another day asks again rather than nagging on every resume.
  bool? _sessionAnswer;

  /// Shows the "Connect directly?" sheet. Set by the app shell, which has a
  /// navigator; null in tests that do not care and in a background isolate,
  /// where "ask" therefore means "stay on the internet".
  Future<DirectAnswer?> Function()? askDirect;

  RouteKind get route => _route;
  bool get connectedDirectly => _route == RouteKind.direct;
  DirectMode get directMode => _mode;
  ConnectInfo? get connectInfo => _connect;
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

  Api get api => _mk(Api(
        baseUrl: _baseUrl ?? '',
        token: _token,
        onLicenceBlocked: (e) {
          if (_licence?.message == e.message) return;   // do not loop on repeats
          _licence = e;
          notifyListeners();
        },
        onUnauthorized: _sessionRefused,
        onConnectionFailed: _reroute,
      ));

  /// Swap in a token the server just re-issued for THIS session.
  ///
  /// Turning two-step sign-in on or off, or minting new recovery codes, bumps
  /// the account's token version on the server — every other session dies, and
  /// the one that asked is handed a fresh token (`adopt_token: true`). Not
  /// storing it would sign this phone out a request later, with no reason given.
  Future<void> adoptToken(String? token) async {
    if (token == null || token.isEmpty || !signedIn) return;
    _token = token;
    try {
      await _store.write(key: _kToken, value: token);
      await _store.write(
          key: _kTokenAt, value: '${DateTime.now().millisecondsSinceEpoch}');
    } catch (e) {
      debugPrint('[session] could not store the re-issued token: $e');
    }
    notifyListeners();
  }

  /// Why the last sign-out happened, when it was not the person's own doing —
  /// read once by the app shell so it can say so on the sign-in screen.
  String? _signOutNotice;
  String? takeSignOutNotice() {
    final n = _signOutNotice;
    _signOutNotice = null;
    return n;
  }

  /// THE SERVER REFUSED THIS SESSION — from any screen, not only at launch.
  ///
  /// Before this, a token that died while the app was open (a password change
  /// on the computer, a removal, plain expiry) was noticed only by restore()
  /// and changeAddress(); every other screen showed "Not authenticated" as its
  /// own error and the app stayed half signed in until it was restarted.
  void _sessionRefused() {
    final refusal = lastSessionRefusal;
    lastSessionRefusal = null;
    if (!signedIn || _signingOut != null) return;
    // A refusal of a token this phone has already replaced is old news. A
    // request that left before "Sign out all other devices" or a two-step
    // change handed this phone a new token comes back refused, and must not
    // sign out the very session that asked. If the new token is refused too,
    // that refusal names it, and signs out as before.
    if (refusal != null && refusal.token != _token) return;
    final removed = refusalMeansRemoved(refusal?.detail);
    _removed = removed;
    // A removal is explained on the sign-in screen, in a box beside the way
    // back in, so the passing message is kept for a session that ran out.
    _signOutNotice =
        removed ? null : 'Your session has ended. Sign in again to continue.';
    // Not told to the server: it has just refused this session, and would
    // only refuse the sign-out too.
    unawaited(signOut(tellServer: false));
  }

  /// True once this phone has been signed out because somebody removed it
  /// from the Signed-in devices list on another device. The sign-in screen
  /// says so and points at the QR code. Cleared by the next sign-in.
  bool _removed = false;
  bool get removedFromDevices => _removed;

  DateTime? _lastRefreshTry;

  /// Swap the token for a fresh one if it is more than a day old.
  ///
  /// Called at launch and whenever the app comes back to the front. Every
  /// failure is quiet: offline is the normal case for a home server, an older
  /// server has no /refresh (404), and a refusal (401) is the global handler's
  /// to act on, not this method's. Tried at most once an hour, so a phone that
  /// is resumed constantly while the computer is off does not hammer it.
  Future<void> refreshIfStale({DateTime? now}) async {
    if (!signedIn) return;
    final t = now ?? DateTime.now();
    final last = _lastRefreshTry;
    if (last != null &&
        !t.difference(last).isNegative &&
        t.difference(last) < const Duration(hours: 1)) {
      return;
    }
    final DateTime? issued;
    try {
      final at = int.tryParse(await _store.read(key: _kTokenAt) ?? '');
      issued = at == null ? null : DateTime.fromMillisecondsSinceEpoch(at);
    } catch (_) {
      return;
    }
    if (!tokenNeedsRefresh(issued, t)) return;
    _lastRefreshTry = t;
    final sentWith = _token;
    try {
      final out = await api.post('/api/auth/refresh');
      final fresh = out is Map ? out['token'] : null;
      // Only if nothing changed meanwhile: a sign-out or a new sign-in while
      // this was in flight must not be overwritten by the old session's
      // renewal.
      if (fresh is String && fresh.isNotEmpty && signedIn && _token == sentWith) {
        _token = fresh;
        await _store.write(key: _kToken, value: fresh);
        await _store.write(
            key: _kTokenAt, value: '${t.millisecondsSinceEpoch}');
        // The addresses ride along with the renewal: the computer's LAN
        // address can change (a new router, DHCP) and this is the one moment
        // a day the app is certainly talking to it.
        unawaited(fetchConnectInfo(force: true));
      }
    } on ApiError catch (e) {
      debugPrint('[session] token refresh skipped: ${e.status} ${e.message}');
    }
  }

  /// For tests: a signed-in session without the network round trip.
  @visibleForTesting
  void debugSignedIn(String url, String token,
      {ConnectInfo? connect, DirectMode mode = DirectMode.ask}) {
    _baseUrl = url;
    _home = url;
    _token = token;
    _connect = connect;
    _mode = mode;
    _loading = false;
    if (connect != null) _baseUrl = internetRouteFor(url, connect);
    _route = RouteKind.internet;
  }

  // --- direct on home Wi-Fi: the switching ---------------------------------

  DateTime? _lastConnectFetch;

  /// Ask the computer for its addresses and LAN secret, over the route in use.
  ///
  /// That route is trusted by construction: the internet address (https, or
  /// the address the person typed) or a LAN address that has already proven
  /// itself. A 404 is an older server with no /api/connect — the app then
  /// behaves exactly as it did before this existed.
  Future<void> fetchConnectInfo({bool force = false}) async {
    if (!signedIn) return;
    final now = DateTime.now();
    final last = _lastConnectFetch;
    if (!force && last != null && now.difference(last) < const Duration(hours: 1)) {
      return;
    }
    _lastConnectFetch = now;
    final sentWith = _token;
    try {
      final j = await api.get('/api/connect/addresses');
      final info = ConnectInfo.fromJson(j);
      if (info == null || !signedIn || _token != sentWith) return;
      if (info != _connect) {
        _connect = info;
        await writeConnectInfo(info, _store);
      }
      unawaited(reevaluateRoute());
    } on ApiError catch (e) {
      debugPrint('[connect] addresses not fetched: ${e.status} ${e.message}');
    } catch (e) {
      debugPrint('[connect] addresses not stored: $e');
    }
  }

  /// Change the "Connect directly on home Wi-Fi" setting and act on it now.
  Future<void> setDirectMode(DirectMode m) async {
    _mode = m;
    // A new explicit choice replaces any one-off answer.
    _sessionAnswer = null;
    try {
      await writeDirectMode(m);
    } catch (e) {
      debugPrint('[connect] could not save the setting: $e');
    }
    notifyListeners();
    await reevaluateRoute();
  }

  Future<void>? _evaluating;
  bool _evaluateAgain = false;
  bool _againInteractive = false;
  bool _asking = false;

  /// Work out which way to talk to the computer, and switch if it changed.
  ///
  /// Called when the network changes, when the app comes back to the front,
  /// after the addresses are fetched, and after a request fails to connect.
  /// One run at a time; a call during a run schedules exactly one more, so a
  /// burst of network events does not become a burst of probes.
  ///
  /// [interactive] false never raises the sheet (a retry inside a request has
  /// no business putting a question on screen).
  Future<void> reevaluateRoute({bool interactive = true}) {
    if (_evaluating != null) {
      _evaluateAgain = true;
      if (interactive) _againInteractive = true;
      return _evaluating!;
    }
    final run = () async {
      var i = interactive;
      do {
        _evaluateAgain = false;
        await _evaluateOnce(interactive: i);
        i = _againInteractive;
        _againInteractive = false;
      } while (_evaluateAgain);
    }();
    _evaluating = run.whenComplete(() {
      _evaluating = null;
      notifyListeners();
    });
    notifyListeners();
    return _evaluating!;
  }

  /// True while the route is being decided (a network change, a resume, a
  /// new choice), so a screen can say "Checking…" instead of a stale line.
  bool get checkingRoute => _evaluating != null;

  Future<void> _evaluateOnce({required bool interactive}) async {
    final home = _home;
    final info = _connect;
    if (!signedIn || home == null || info == null) return;
    final sentWith = _token;

    String? proven;
    final net = await _netKind();
    if (net == NetKind.local && _mode != DirectMode.never) {
      proven = await firstProven(lanCandidates(home, info), info, _probe);
    }
    // Signed out, signed in elsewhere, or the addresses changed meanwhile:
    // this answer is about a world that no longer exists.
    if (!signedIn || _token != sentWith || _connect != info || _home != home) {
      return;
    }
    if (proven == null) {
      // Left that network (or it stopped answering): a one-off answer was
      // about that visit, not about the next one.
      _sessionAnswer = null;
      _setActive(internetRouteFor(home, info), RouteKind.internet);
      return;
    }

    var choice =
        chooseRoute(proven: true, mode: _mode, sessionAnswer: _sessionAnswer);
    if (choice == RouteChoice.ask) {
      final ask = askDirect;
      if (!interactive || ask == null || _asking) {
        _setActive(internetRouteFor(home, info), RouteKind.internet);
        return;
      }
      _asking = true;
      DirectAnswer? answer;
      try {
        // Null means the question could not be put (no screen to put it on),
        // NOT that it was declined — the sheet's own x answers "no".
        answer = await ask();
      } catch (e) {
        debugPrint('[connect] could not ask: $e');
      } finally {
        _asking = false;
      }
      if (!signedIn || _token != sentWith || _home != home) return;
      if (answer == null) {
        _setActive(internetRouteFor(home, info), RouteKind.internet);
        return;
      }
      if (answer.remember) {
        _mode = answer.connect ? DirectMode.always : DirectMode.never;
        try {
          await writeDirectMode(_mode);
        } catch (_) {}
      } else {
        _sessionAnswer = answer.connect;
      }
      if (answer.connect) {
        // The sheet may have sat there for minutes. Prove AGAIN before the
        // token goes anywhere — the phone may have changed networks.
        if (!await _probe(proven, info)) {
          _setActive(internetRouteFor(home, info), RouteKind.internet);
          notifyListeners();
          return;
        }
      }
      choice = chooseRoute(
          proven: true, mode: _mode, sessionAnswer: _sessionAnswer);
      notifyListeners();
    }

    if (choice == RouteChoice.direct) {
      _setActive(proven, RouteKind.direct);
    } else {
      _setActive(internetRouteFor(home, info), RouteKind.internet);
    }
  }

  void _setActive(String url, RouteKind kind) {
    if (_baseUrl == url && _route == kind) return;
    debugPrint('[connect] now ${kind.name}: $url');
    _baseUrl = url;
    _route = kind;
    notifyListeners();
  }

  /// A request never reached the computer. Return a route to retry it on, or
  /// null. Only ever the internet route or a PROVEN LAN address.
  Future<String?> _reroute(String failedBase) async {
    if (!signedIn) return null;
    final home = _home;
    final info = _connect;
    if (home == null || info == null) return null;
    // The route already moved while this request was in flight.
    if (failedBase != _baseUrl) return _baseUrl;
    if (_route == RouteKind.direct) {
      // The direct route died (walked out of range, laptop asleep). The
      // internet route needs no proof — fall back now, re-check behind it.
      final net = internetRouteFor(home, info);
      _setActive(net, RouteKind.internet);
      unawaited(reevaluateRoute(interactive: false));
      return net == failedBase ? null : net;
    }
    // The internet route failed: perhaps the broadband is down and the
    // computer is right here. A non-interactive check costs one short probe.
    // Bounded: if a check is already waiting on the "Connect directly?" sheet,
    // this request must not wait for somebody to answer it.
    try {
      await reevaluateRoute(interactive: false)
          .timeout(const Duration(seconds: 3));
    } on TimeoutException {
      return null;
    }
    return _baseUrl != failedBase ? _baseUrl : null;
  }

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
    _home = forcedAddress ?? await _store.read(key: _kUrl);
    _token = await _store.read(key: _kToken);
    // The harness proxies everything through one origin; there is no LAN.
    _connect = forcedAddress != null ? null : await readConnectInfo(_store);
    _mode = await readDirectMode();
    // NEVER start on a LAN address that has not proven itself this run: the
    // phone may have woken up on somebody else's Wi-Fi.
    _baseUrl = _home == null ? null : internetRouteFor(_home!, _connect);
    // With no key yet (an older server, or before the first fetch), a LAN
    // address signed in with is used as it always was — and said so.
    _route = (_baseUrl != null && isLanAddress(_baseUrl!))
        ? RouteKind.direct
        : RouteKind.internet;
    if (signedIn) {
      // At home with the broadband down, the internet route below fails; a
      // quick non-interactive check alongside it lets "Always" switch at once.
      unawaited(reevaluateRoute(interactive: false));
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
        // Sliding renewal: a token used at least once a day never expires.
        unawaited(refreshIfStale());
        unawaited(fetchConnectInfo(force: true));
      }
    }
    _loading = false;
    notifyListeners();
    // Now there is a screen to ask on, if the answer is "ask".
    if (signedIn) unawaited(reevaluateRoute());
  }

  /// `address` is whatever the person typed: safenest.example.com,
  /// https://SafeNest.Example.com/, or a LAN address with a port.
  Future<void> signIn(String address, String email, String password) async {
    final url = normaliseAddress(address);
    final probe = _mk(Api(baseUrl: url));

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
        emailHint: out['email_hint'] as String?,
        emailUnavailable: out['email_unavailable'] == true,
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
    String? method,
  }) async {
    final probe = _mk(Api(baseUrl: url));
    final out = await probe.post('/api/auth/login/2fa', {
      'challenge': challenge,
      'code': code.trim(),
      // "totp" | "email" | "recovery". Omitted, the server tries each method
      // the account has — which is what builds before email codes sent.
      'method': ?method,
    });
    await _adopt(url, out);
  }

  /// Ask the server to email a sign-in code for a pending challenge.
  /// Answers {sent, email_hint, expires_in, resend_in}; refusals are ApiErrors
  /// carrying the server's sentence (401 expired, 423 locked, 409, 429, 424).
  Future<Map<String, dynamic>> sendTwoFactorEmail({
    required String url,
    required String challenge,
  }) async {
    final out = await _mk(Api(baseUrl: url))
        .post('/api/auth/login/2fa/email', {'challenge': challenge});
    return out is Map ? Map<String, dynamic>.from(out) : <String, dynamic>{};
  }

  /// Sign in with the QR code from the computer's "Connect my phone" window
  /// (pairing.dart). No password is typed or sent: the one-time code is the
  /// proof, and the computer accepts it once, for two minutes.
  ///
  /// Routes in [PairPayload.routes] order. One that cannot be reached, or is
  /// not a SafeNest, is skipped for the next. A REFUSAL is final: a code the
  /// computer has refused (used already, or expired) is refused by every
  /// route, and trying the next would only send it somewhere else.
  Future<void> signInWithPairCode(PairPayload pair, {String device = ''}) async {
    ApiError? last;
    var unreachable = false;   // describes the LAST route tried
    for (final url in pair.routes) {
      final probe = _mk(Api(baseUrl: url));
      try {
        final health = await probe.get('/api/health');
        if (health is! Map || health['service'] != 'finmate-api') {
          last = ApiError(0, 'That address answered, but it is not a SafeNest.');
          unreachable = false;
          continue;
        }
      } on ApiError catch (e) {
        if (e.licenceBlocked) rethrow;
        last = e;
        unreachable = e.status == 0 || e.status == kTimedOut || e.offline;
        continue;
      }
      final out = await probe.post('/api/auth/pair/redeem', {
        'code': pair.code,
        if (device.isNotEmpty) 'device': device,
      });
      await _adopt(url, out);
      return;
    }
    if (last == null) {
      throw ApiError(0, 'That code has no address in it. Show a new one on your computer.');
    }
    if (unreachable) {
      throw ApiError(0,
          'Could not reach your computer. Check it is switched on, and that this '
          'phone is on the same Wi-Fi or on the internet.',
          offline: last.offline);
    }
    throw last;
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
    _home = url;
    _token = token;
    _removed = false;
    // A sign-in may be to a different computer; its addresses are fetched
    // fresh below rather than trusting another server's key.
    _connect = null;
    _lastConnectFetch = null;
    // Signing in at a LAN address IS choosing the direct route, for this visit.
    _route = isLanAddress(url) ? RouteKind.direct : RouteKind.internet;
    _sessionAnswer = isLanAddress(url) ? true : null;
    await _store.write(key: _kUrl, value: url);
    await _store.write(key: _kToken, value: token);
    await _store.write(
        key: _kTokenAt, value: '${DateTime.now().millisecondsSinceEpoch}');
    try {
      await writeConnectInfo(null, _store);
    } catch (_) {}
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
    unawaited(fetchConnectInfo(force: true));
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
    // The token is about to be sent to this address. A LAN one must first
    // prove it is THIS computer — on another Wi-Fi the same number is
    // somebody else's device. (An older server with no proof endpoint never
    // gave us a key, and keeps the old behaviour.)
    final info = _connect;
    if (info != null && isLanAddress(url) && !await _probe(url, info)) {
      throw ApiError(0,
          'That address did not answer as your SafeNest computer. Check you '
          'are on the same Wi-Fi as it, and that the address is right.');
    }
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
    _home = url;
    _route = isLanAddress(url) ? RouteKind.direct : RouteKind.internet;
    _sessionAnswer = isLanAddress(url) ? true : null;
    await _store.write(key: _kUrl, value: url);
    if (stillSignedIn) {
      await _remember(url);
      unawaited(fetchConnectInfo(force: true));
    }
    if (!stillSignedIn) {
      _token = null;
      _user = null;
      await _store.delete(key: _kToken);
    }
    notifyListeners();
    return stillSignedIn;
  }

  Future<void>? _signingOut;

  /// One sign-out at a time: the global 401 handler, restore() and a button
  /// can all ask at once, and the second caller waits for the first rather
  /// than starting another (whose own unregister call would 401 again).
  ///
  /// [tellServer] false skips ending the session on the computer, for when
  /// the computer is the one that has just refused it.
  Future<void> signOut({bool tellServer = true}) => _signingOut ??=
      _signOut(tellServer: tellServer).whenComplete(() => _signingOut = null);

  Future<void> _signOut({required bool tellServer}) async {
    // Unregister BEFORE the token goes — the call needs the session it is
    // about to end. A handset that signs out without this keeps receiving the
    // previous account's reminders, which on a shared family phone means one
    // person's records announcing themselves to another.
    await Push.instance.forget(api);
    // Then end this phone's session on the computer, so its Signed-in devices
    // list stops showing the phone as signed in. Best effort and brief:
    // signing out has to work with the computer switched off, and a SafeNest
    // from before 3.48 has no such route (its 404 is ignored like any other
    // failure).
    if (tellServer && signedIn) {
      try {
        await api.post('/api/auth/logout').timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    _token = null;
    _user = null;
    // Back to the address signed in with, so the sign-in screen offers it,
    // and nothing direct survives into the next session unproven.
    _baseUrl = _home ?? _baseUrl;
    _route = RouteKind.internet;
    _sessionAnswer = null;
    _connect = null;
    _lastConnectFetch = null;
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
    try {
      await _store.delete(key: _kToken);
      await _store.delete(key: _kTokenAt);
      await _store.delete(key: kConnectInfoKey);
    } catch (e) {
      // The in-memory session is already gone; a Keystore hiccup here must not
      // leave the app half signed in on screen.
      debugPrint('[session] could not clear the stored token: $e');
    }
    _lastRefreshTry = null;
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

  // One definition, shared with the LAN relay that lets the web view and the
  // video player reach the same addresses (lan_bridge.dart).
  static bool _isPrivateHost(String host) => isPrivateHost(host);
}
