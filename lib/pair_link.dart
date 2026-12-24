/// A link that opened the app and asks it to connect to a computer.
///
/// The computer's QR code can be read by the phone's own camera, which opens
/// a page on that computer (`/connect`); the page's one button hands the app
///
///     safenest://connect?sn=1&c=<one-time code>&l=<home address>&p=<web address>
///
/// The fields are the same four the in-app scanner reads (pairing.dart). What
/// is different is who chose them. Inside the app, the person points the
/// camera at their own screen. A link can come from anywhere: a message, an
/// email, a web page. One tap on a bad one must not point this phone at a
/// stranger's computer, because photo backup would then go there.
///
/// So the rule, decided in one place and pinned by test/pair_link_test.dart:
///
///   * A link NEVER connects by itself. It can only open a screen that shows
///     where the phone would connect, and waits for a press.
///   * A link NEVER moves a phone that is already connected. That phone is
///     told nothing was changed. To move it: sign out, then scan.
///   * A link that is not ours, or is damaged, connects to nothing.
///
/// [decidePairLink] is pure. [PairLinks] is the small listener that hears a
/// link from the phone's system and passes it on.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'pairing.dart';

/// What to do with a link that opened the app.
sealed class PairLinkDecision {
  const PairLinkDecision();
}

/// Not a connect link at all. Do nothing.
class PairLinkIgnore extends PairLinkDecision {
  const PairLinkIgnore();
}

/// A connect link, but damaged or naming an address it must not. Say so;
/// connect to nothing.
class PairLinkBroken extends PairLinkDecision {
  const PairLinkBroken();
}

/// Show where it would connect, and wait for the person to press Connect.
class PairLinkAsk extends PairLinkDecision {
  const PairLinkAsk(this.pair);
  final PairPayload pair;

  /// Every address the code could be sent to, best first, without the
  /// `https://`. ALL of them are shown: the code goes to the second when the
  /// first cannot be reached, so hiding one would hide where it may go.
  List<String> get shown => pair.routes.map(bareAddress).toList();
}

/// This phone is already connected. Nothing is changed.
class PairLinkKeep extends PairLinkDecision {
  const PairLinkKeep({required this.current, required this.wanted, required this.same});

  /// Where this phone is connected now, without the `https://`.
  final String current;

  /// Where the link wanted it, without the `https://`.
  final String wanted;

  /// The link named the computer this phone is already on.
  final bool same;
}

String bareAddress(String url) => url.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');

/// Is [raw] a link in the app's own scheme? Says nothing about whether it is
/// a good one.
bool isAppLink(String? raw) =>
    raw != null && raw.trimLeft().toLowerCase().startsWith('safenest:');

/// The whole rule. [signedIn] and [currentAddress] describe this phone now.
PairLinkDecision decidePairLink(
  String? raw, {
  required bool signedIn,
  String? currentAddress,
}) {
  if (!isAppLink(raw)) return const PairLinkIgnore();
  final pair = parsePairPayload(raw);
  if (pair == null) return const PairLinkBroken();
  if (signedIn) {
    final current = (currentAddress ?? '').trim().toLowerCase();
    final here = bareAddress(current);
    final same = current.isNotEmpty && pair.routes.any((r) => bareAddress(r) == here);
    return PairLinkKeep(
      current: here,
      wanted: bareAddress(pair.routes.first),
      same: same,
    );
  }
  return PairLinkAsk(pair);
}

/// Hears a link from the phone's system and hands it to [onLink] as text.
///
/// Android: MainActivity passes the link over the `safenest/pair_link`
/// channel (`initial` for the link that started the app, `onLink` after).
/// iPhone: the system hands an opened link to Flutter as a route; it is taken
/// here, before the Navigator sees a route name it has no page for.
///
/// It decides nothing. Everything it hears goes through [decidePairLink].
class PairLinks with WidgetsBindingObserver {
  PairLinks(this.onLink);

  final void Function(String raw) onLink;
  static const _channel = MethodChannel('safenest/pair_link');
  String? _last;
  DateTime? _lastAt;

  /// Call from initState, before the first frame: the observer must be
  /// registered ahead of the app's own, which would otherwise try to open the
  /// link as a page.
  void start() {
    WidgetsBinding.instance.addObserver(this);
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onLink') _hear(call.arguments);
      return null;
    });
    unawaited(_first());
  }

  void stop() {
    WidgetsBinding.instance.removeObserver(this);
    _channel.setMethodCallHandler(null);
  }

  Future<void> _first() async {
    try {
      _hear(await _channel.invokeMethod<String>('initial'));
    } on MissingPluginException {
      // iPhone, tests: no channel. The route below is the way in there.
    } on PlatformException catch (e) {
      debugPrint('[pair_link] could not read the launch link: ${e.message}');
    }
    _hear(_asLink(Uri.tryParse(WidgetsBinding.instance.platformDispatcher.defaultRouteName)));
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) async {
    final link = _asLink(routeInformation.uri);
    if (link == null) return false;
    _hear(link);
    return true; // handled: the Navigator is not asked to find a page for it
  }

  /// The link as text, or null when [u] is an ordinary route.
  ///
  /// Some versions hand over the whole link, some only what follows the
  /// address. Both are put back into the one spelling the reader knows; the
  /// reader then applies every rule it has.
  static String? _asLink(Uri? u) {
    if (u == null) return null;
    if (u.scheme == 'safenest') return u.toString();
    final q = u.queryParameters;
    if (u.scheme.isEmpty && q['sn'] == '1' && q.containsKey('c')) {
      return 'safenest://connect?${u.query}';
    }
    return null;
  }

  void _hear(Object? raw) {
    if (raw is! String || !isAppLink(raw)) return;
    // The same link can arrive twice on one opening (the launch link and the
    // route). Its code works once; asking twice would only show an error.
    final now = DateTime.now();
    if (raw == _last && _lastAt != null && now.difference(_lastAt!) < const Duration(seconds: 5)) {
      return;
    }
    _last = raw;
    _lastAt = now;
    onLink(raw);
  }
}
