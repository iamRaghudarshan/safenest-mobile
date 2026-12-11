/// Directly on the home Wi-Fi, over the internet everywhere else.
///
/// THE SHAPE. The phone signs in once — usually to the internet address,
/// https://app.example.com through the tunnel. At home that is a round trip
/// through Cloudflare to reach a computer a few metres away, slower and dead
/// whenever the broadband is. The computer also answers on the LAN, as plain
/// http://192.168.x.y:8080, and the app should use that when it can.
///
/// THE DANGER, and the whole reason this file is more than "try the LAN
/// address". On somebody else's Wi-Fi, 192.168.1.5 is somebody else's device.
/// Sending it our bearer token would hand a stranger the owner's records. So:
///
///   1. Over the trusted route (https, signed in) the phone fetches
///      /api/connect/addresses: the LAN address, the public one, the server's
///      id and a per-install secret, `lan_key`. Kept in the Keychain/Keystore.
///   2. Before ANY request carrying the token goes to a LAN address, the phone
///      sends a fresh random nonce to /api/connect/prove — with no token — and
///      checks the answer is HMAC-SHA256(lan_key, nonce || server_id), in
///      constant time. Only the real computer knows lan_key. The server answers
///      /prove only to LAN callers, so an impostor cannot relay the nonce to it
///      over the internet either (backend/app/routers/connect.py).
///   3. Proven, and the person has agreed (Ask / Always / Never), the active
///      address becomes the LAN one. Unproven, cellular, another Wi-Fi: the
///      internet address, silently.
///
/// Plain http over the internet is never used: a "public" address that is not
/// https, or a "LAN" address that is not private, is discarded on arrival.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'lan_bridge.dart' show isPrivateHost;
import 'secure_options.dart';

/// The Profile setting "Connect directly on home Wi-Fi".
enum DirectMode { ask, always, never }

/// Which way the app is talking to the computer right now.
enum RouteKind { internet, direct }

/// What [chooseRoute] decided.
enum RouteChoice { internet, direct, ask }

/// What kind of network the phone is on. Wi-Fi and ethernet are [local] —
/// the only ones on which the computer could be reachable directly.
enum NetKind { local, other, none }

/// The answer from the "Connect directly?" sheet.
class DirectAnswer {
  const DirectAnswer({required this.connect, this.remember = false});
  final bool connect;
  final bool remember;
}

const kDirectModePref = 'connect.direct.mode';
const kConnectInfoKey = 'server.connect';

/// How long a LAN proof may take. Long enough for a sleepy Wi-Fi radio, short
/// enough that being away from home costs almost nothing.
const kProveTimeout = Duration(milliseconds: 1200);

/// What the computer told us about itself over the trusted route.
@immutable
class ConnectInfo {
  const ConnectInfo({
    required this.lan,
    required this.public,
    required this.serverId,
    required this.lanKey,
    this.wifi = '',
  });

  /// `http://192.168.x.y:port`, or '' — always a PRIVATE address.
  final String lan;

  /// `https://…`, or '' — never plain http.
  final String public;
  final String serverId;
  final List<int> lanKey;

  /// The Wi-Fi network the computer is on ("PTSPL_WAP 2"), or '' — shown in
  /// the "couldn't connect through Wi-Fi" alert. Display only, never trusted.
  final String wifi;

  /// Validates as it parses: anything that could route the token somewhere it
  /// must not go is dropped here, so no later code has to remember to check.
  static ConnectInfo? fromJson(Object? j) {
    if (j is! Map) return null;
    final sid = '${j['server_id'] ?? ''}'.trim();
    List<int> key;
    try {
      key = base64.decode('${j['lan_key'] ?? ''}');
    } catch (_) {
      return null;
    }
    if (sid.isEmpty || key.length < 16) return null;
    return ConnectInfo(
      lan: cleanLanAddress('${j['lan'] ?? ''}'),
      public: cleanPublicAddress('${j['public'] ?? ''}'),
      serverId: sid,
      lanKey: List.unmodifiable(key),
      wifi: '${j['wifi'] ?? ''}'.trim(),
    );
  }

  Map<String, Object> toJson() => {
        'lan': lan,
        'public': public,
        'server_id': serverId,
        'lan_key': base64.encode(lanKey),
        if (wifi.isNotEmpty) 'wifi': wifi,
      };

  @override
  bool operator ==(Object other) =>
      other is ConnectInfo &&
      other.lan == lan &&
      other.public == public &&
      other.serverId == serverId &&
      other.wifi == wifi &&
      listEquals(other.lanKey, lanKey);

  @override
  int get hashCode => Object.hash(lan, public, serverId, wifi, Object.hashAll(lanKey));
}

String _trimSlash(String s) => s.trim().replaceAll(RegExp(r'/+$'), '');

/// A LAN address is accepted only as http(s) to a private host.
String cleanLanAddress(String raw) {
  final s = _trimSlash(raw).toLowerCase();
  final u = Uri.tryParse(s);
  if (u == null || (u.scheme != 'http' && u.scheme != 'https')) return '';
  if (u.host.isEmpty || !isPrivateHost(u.host)) return '';
  return s;
}

/// A public address is accepted only as https to a non-private host.
String cleanPublicAddress(String raw) {
  final s = _trimSlash(raw).toLowerCase();
  final u = Uri.tryParse(s);
  if (u == null || u.scheme != 'https' || u.host.isEmpty) return '';
  if (isPrivateHost(u.host)) return '';
  return s;
}

bool isLanAddress(String url) {
  final u = Uri.tryParse(url);
  return u != null && u.host.isNotEmpty && isPrivateHost(u.host);
}

/// The address to use when the direct route is not available.
///
/// The address signed in with, unless that is itself a LAN address and the
/// computer has published an internet one — then away from home the internet
/// one is the only thing that can work, and the LAN one must not be sent the
/// token until it proves itself.
String internetRouteFor(String home, ConnectInfo? info) {
  if (info != null && isLanAddress(home) && info.public.isNotEmpty) {
    return info.public;
  }
  return home;
}

/// LAN addresses worth proving, best first: what the computer reported, then
/// the address signed in with if that was a LAN one.
List<String> lanCandidates(String home, ConnectInfo info) {
  final out = <String>[];
  if (info.lan.isNotEmpty) out.add(info.lan);
  final h = cleanLanAddress(home);
  if (h.isNotEmpty && !out.contains(h)) out.add(h);
  return out;
}

/// THE RULE. Pure, so every case has a test.
///
/// [proven] means a LAN address answered the proof just now — which can only
/// happen on the same network as the computer. [sessionAnswer] is a "yes" or
/// "no" given without ticking "Remember my choice"; it lasts until the phone
/// leaves that network.
RouteChoice chooseRoute({
  required bool proven,
  required DirectMode mode,
  bool? sessionAnswer,
}) {
  if (!proven) return RouteChoice.internet;
  switch (mode) {
    case DirectMode.never:
      return RouteChoice.internet;
    case DirectMode.always:
      return RouteChoice.direct;
    case DirectMode.ask:
      if (sessionAnswer == true) return RouteChoice.direct;
      if (sessionAnswer == false) return RouteChoice.internet;
      return RouteChoice.ask;
  }
}

NetKind netKindOf(List<ConnectivityResult> r) {
  if (r.contains(ConnectivityResult.wifi) ||
      r.contains(ConnectivityResult.ethernet)) {
    return NetKind.local;
  }
  if (r.isEmpty || r.every((x) => x == ConnectivityResult.none)) {
    return NetKind.none;
  }
  return NetKind.other;
}

/// The phone's network right now. A plugin failure reads as [NetKind.local]:
/// the proof still has to pass, so guessing "maybe Wi-Fi" costs one 1.2 s
/// probe at worst, while guessing "not Wi-Fi" would hide the direct route.
Future<NetKind> currentNetKind() async {
  try {
    return netKindOf(await Connectivity().checkConnectivity());
  } catch (_) {
    return NetKind.local;
  }
}

// --- the proof ------------------------------------------------------------

/// HMAC-SHA256(key, nonce || server_id) — what the computer must answer.
List<int> proofMac(List<int> key, List<int> nonce, String serverId) =>
    Hmac(sha256, key).convert([...nonce, ...utf8.encode(serverId)]).bytes;

/// Compares without stopping at the first difference, so how long a wrong
/// answer takes to reject says nothing about how much of it was right.
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

List<int> freshNonce([Random? rng]) {
  final r = rng ?? Random.secure();
  return List<int>.generate(32, (_) => r.nextInt(256));
}

typedef LanProbe = Future<bool> Function(String lanUrl, ConnectInfo info);

/// Does the computer at [lanUrl] know [info]'s lan_key?
///
/// Sends NO Authorization header — the token is what this protects. Any
/// failure (timeout, refusal, wrong id, wrong MAC, a non-private address) is
/// simply "no". [checkLan] says which failure it was.
Future<bool> proveLan(
  String lanUrl,
  ConnectInfo info, {
  Duration timeout = kProveTimeout,
  http.Client Function()? client,
  List<int>? nonce,
}) async =>
    await checkLan(lanUrl, info, timeout: timeout, client: client, nonce: nonce) ==
    LanCheck.ok;

/// What happened when the phone tried the computer's Wi-Fi address.
enum LanCheck {
  /// It answered, and proved it is this computer.
  ok,

  /// No usable address to try.
  noAddress,

  /// Nothing answered: a different network, Wi-Fi that keeps devices apart,
  /// the computer asleep or off, or its firewall.
  unreachable,

  /// Something answered at that address but it is not this computer — most
  /// often the computer's address changed and another device now has it.
  notThisComputer,
}

/// The same proof as [proveLan], reporting which way it failed so the app can
/// say something more useful than "it did not work".
Future<LanCheck> checkLan(
  String lanUrl,
  ConnectInfo info, {
  Duration timeout = kProveTimeout,
  http.Client Function()? client,
  List<int>? nonce,
}) async {
  final base = cleanLanAddress(lanUrl);
  if (base.isEmpty) return LanCheck.noAddress;
  final n = nonce ?? freshNonce();
  final c = (client ?? http.Client.new)();
  final http.Response res;
  try {
    res = await c
        .post(Uri.parse('$base/api/connect/prove'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'nonce': base64.encode(n)}))
        .timeout(timeout);
  } catch (_) {
    c.close();
    return LanCheck.unreachable;
  }
  c.close();
  try {
    if (res.statusCode != 200) return LanCheck.notThisComputer;
    final j = jsonDecode(res.body);
    if (j is! Map || '${j['server_id']}' != info.serverId) return LanCheck.notThisComputer;
    final mac = base64.decode('${j['mac'] ?? ''}');
    return constantTimeEquals(mac, proofMac(info.lanKey, n, info.serverId))
        ? LanCheck.ok
        : LanCheck.notThisComputer;
  } catch (_) {
    return LanCheck.notThisComputer;
  }
}

// --- why Wi-Fi did not connect --------------------------------------------

/// The reason, decided from facts the phone can observe.
enum WifiMiss {
  /// On mobile data, not Wi-Fi.
  mobileData,

  /// No network at all.
  noConnection,

  /// The computer has not told the phone its Wi-Fi address (an older version
  /// on the computer, or it has no Wi-Fi/LAN address).
  noAddress,

  /// On Wi-Fi, but the computer did not answer there.
  unreachable,

  /// Something else answered at the computer's address.
  notThisComputer,
}

/// Pure, so every branch has a test.
WifiMiss diagnoseWifi({required NetKind net, required LanCheck lan}) {
  if (net == NetKind.none) return WifiMiss.noConnection;
  if (net == NetKind.other) return WifiMiss.mobileData;
  return switch (lan) {
    LanCheck.noAddress => WifiMiss.noAddress,
    LanCheck.notThisComputer => WifiMiss.notThisComputer,
    // `ok` here means it answered on a second look after the route had
    // already given up — treat as the transient "did not answer" case.
    LanCheck.unreachable || LanCheck.ok => WifiMiss.unreachable,
  };
}

/// What the alert says: a title, one sentence of why, and what to do, in order.
@immutable
class WifiAdvice {
  const WifiAdvice(this.title, this.why, this.steps);
  final String title;
  final String why;
  final List<String> steps;
}

/// [computerWifi] is the network name the computer reported, when it did.
WifiAdvice wifiAdvice(WifiMiss miss, {String computerWifi = '', String lanUrl = ''}) {
  final net = computerWifi.isEmpty ? 'the same Wi-Fi as your computer' : '“$computerWifi”';
  final addr = lanUrl.replaceFirst(RegExp(r'^https?://'), '');
  return switch (miss) {
    WifiMiss.mobileData => WifiAdvice(
        'This phone is on mobile data',
        'A direct connection only works when the phone and the computer are on the same Wi-Fi.',
        ['Turn on Wi-Fi on this phone and join $net.', 'Then tap Try again.'],
      ),
    WifiMiss.noConnection => const WifiAdvice(
        'No connection on this phone',
        'The phone is not on Wi-Fi or mobile data right now.',
        ['Turn on Wi-Fi and join the same network as your computer.', 'Then tap Try again.'],
      ),
    WifiMiss.noAddress => const WifiAdvice(
        "Your computer hasn't shared its Wi-Fi address",
        'The phone does not yet know where to find the computer on your Wi-Fi.',
        [
          'Make sure the computer is connected to Wi-Fi or a network cable, not only to a mobile hotspot or VPN.',
          'Update SafeNest on the computer to the latest version, then tap Try again.',
        ],
      ),
    WifiMiss.unreachable => WifiAdvice(
        "Couldn't find your computer on this Wi-Fi",
        addr.isEmpty
            ? 'The phone is on Wi-Fi, but your computer did not answer on it.'
            : 'The phone is on Wi-Fi, but your computer did not answer at $addr.',
        [
          'Join $net on this phone. Many routers have two networks (2.4 GHz and 5 GHz, or a guest network); it must be the same one.',
          'Check the computer is switched on, awake, and SafeNest is running.',
          'Office, hotel and guest Wi-Fi often stop devices seeing each other. There, use the internet instead.',
        ],
      ),
    WifiMiss.notThisComputer => WifiAdvice(
        'A different device answered',
        addr.isEmpty
            ? "Your computer's Wi-Fi address seems to have changed."
            : "Something at $addr answered, but it isn't your computer. Its Wi-Fi address has probably changed.",
        [
          'Tap Try again — the phone will ask the computer for its new address over the internet.',
          'If it keeps happening, give the computer a fixed address in your router settings.',
        ],
      ),
  };
}

/// The first candidate that proves, or null.
Future<String?> firstProven(
    List<String> candidates, ConnectInfo info, LanProbe probe) async {
  for (final c in candidates) {
    if (await probe(c, info)) return c;
  }
  return null;
}

// --- storage --------------------------------------------------------------

Future<ConnectInfo?> readConnectInfo([FlutterSecureStorage? store]) async {
  try {
    final raw = await (store ?? kSecureStorage).read(key: kConnectInfoKey);
    if (raw == null || raw.isEmpty) return null;
    return ConnectInfo.fromJson(jsonDecode(raw));
  } catch (_) {
    return null;
  }
}

Future<void> writeConnectInfo(ConnectInfo? info,
    [FlutterSecureStorage? store]) async {
  final s = store ?? kSecureStorage;
  if (info == null) {
    await s.delete(key: kConnectInfoKey);
  } else {
    await s.write(key: kConnectInfoKey, value: jsonEncode(info.toJson()));
  }
}

Future<DirectMode> readDirectMode() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final v = prefs.getString(kDirectModePref);
    return DirectMode.values.firstWhere((m) => m.name == v,
        orElse: () => DirectMode.ask);
  } catch (_) {
    return DirectMode.ask;
  }
}

Future<void> writeDirectMode(DirectMode m) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(kDirectModePref, m.name);
}

// --- for code with no Session: the background isolate and backup ----------

/// The address a background run should use: a proven LAN address when the
/// setting allows it, the internet route otherwise. Never an unproven LAN.
Future<String> headlessActiveUrl(
  String home, {
  ConnectInfo? info,
  DirectMode? mode,
  LanProbe probe = proveLan,
}) async {
  final i = info ?? await readConnectInfo();
  if (i == null) return home;           // an older server: as it always was
  final m = mode ?? await readDirectMode();
  if (m != DirectMode.never) {
    final lan = await firstProven(lanCandidates(home, i), i, probe);
    if (lan != null) return lan;
  }
  return internetRouteFor(home, i);
}

/// A LAN address PROVEN to be this account's computer, for backup uploads —
/// or null. [extra] supplies more candidates (a Wi-Fi scan) and is only asked
/// if the known address fails, because a scan is a couple of seconds.
///
/// Respects "Never". Ask mode still allows it: the question is about how the
/// app browses, and the upload route was always automatic — what changed is
/// that it now proves the computer before the token goes anywhere.
Future<String?> provenLanForUploads({
  ConnectInfo? info,
  DirectMode? mode,
  LanProbe probe = proveLan,
  Future<List<String>> Function(int port)? extra,
}) async {
  final i = info ?? await readConnectInfo();
  if (i == null || i.lan.isEmpty) return null;
  final m = mode ?? await readDirectMode();
  if (m == DirectMode.never) return null;
  final known = await firstProven([i.lan], i, probe);
  if (known != null) return known;
  if (extra == null) return null;
  final port = Uri.tryParse(i.lan)?.port ?? 8080;
  final more = [
    for (final u in await extra(port))
      if (cleanLanAddress(u).isNotEmpty && cleanLanAddress(u) != i.lan)
        cleanLanAddress(u)
  ];
  return firstProven(more, i, probe);
}
