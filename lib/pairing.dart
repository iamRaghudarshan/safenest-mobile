/// The QR code the computer's "Connect my phone" window shows.
///
/// The desktop side is frontend/src/screens/ConnectPhone.tsx; the code inside
/// it comes from backend/app/routers/auth.py `/api/auth/pair`. It reads:
///
///     {"sn":1,"c":"<one-time code>","l":"http://192.168.0.170:8080","p":"https://asha-home.example.in"}
///
/// `c` signs this phone in once, for two minutes, with no password; `l` is the
/// computer on the home Wi-Fi and `p` its web address. Either address may be
/// missing, never both.
///
/// The same four fields may also arrive written as a link, so that a phone's
/// own camera can open the code before the app is even installed (the
/// computer's side does not make these yet; this app reads both from now on,
/// so that it can start to):
///
///     https://asha-home.example.in/connect#sn=1&c=<code>&l=http%3A%2F%2F192.168.0.170%3A8080&p=https%3A%2F%2Fasha-home.example.in
///     safenest://connect?sn=1&c=<code>&l=...&p=...
///
/// A link is only another spelling. Where the link itself points is never
/// used and never trusted: the code is sent to `l` and `p` alone, and they
/// pass exactly the same rules as in the first form.
///
/// Pure, so every rule below is pinned by a test (test/pairing_test.dart): a
/// camera reads whatever QR code it is pointed at, and this is the one place
/// that decides whether that was ours.
library;

import 'dart:convert';

import 'lan_bridge.dart' show isPrivateHost;

class PairPayload {
  const PairPayload({required this.code, this.lan = '', this.public = ''});

  /// The one-time sign-in code. Never shown and never stored.
  final String code;

  /// `http://192.168.x.x:port`, or empty.
  final String lan;

  /// `https://name.example.in`, or empty.
  final String public;

  /// Where to send the code, best first.
  ///
  /// The web address leads. It is https, so the code reaches only the
  /// computer holding that certificate. The Wi-Fi address is plain http, and
  /// 192.168.0.170 is a different device on every other network, so it is
  /// tried only when there is no web address or that one cannot be reached.
  /// Once signed in, connect_route.dart has the computer PROVE its Wi-Fi
  /// address before the session is ever sent there.
  List<String> get routes => [
        if (public.isNotEmpty) public,
        if (lan.isNotEmpty) lan,
      ];
}

/// The code inside, or null when [raw] is not a SafeNest pairing code: some
/// other QR code, a damaged one, or one naming an address it must not.
PairPayload? parsePairPayload(String? raw) {
  if (raw == null) return null;
  final text = raw.trim();
  // A real one is about 130 characters, or 200 as a link; anything huge is
  // not ours.
  if (text.isEmpty || text.length > 2048) return null;
  final data = text.startsWith('{') ? _fromJson(text) : _fromLink(text);
  if (data == null) return null;
  final code = data['c'];
  // secrets.token_urlsafe(24) on the server: 32 characters of this alphabet.
  if (code is! String || !RegExp(r'^[A-Za-z0-9_-]{20,128}$').hasMatch(code)) {
    return null;
  }
  final lan = _homeAddress(data['l']);
  final public = _webAddress(data['p']);
  if (lan.isEmpty && public.isEmpty) return null;
  return PairPayload(code: code, lan: lan, public: public);
}

/// The first spelling: `{"sn":1,"c":…,"l":…,"p":…}`.
Map<Object?, Object?>? _fromJson(String text) {
  Object? data;
  try {
    data = jsonDecode(text);
  } catch (_) {
    return null;
  }
  return data is Map && data['sn'] == 1 ? data : null;
}

/// The link spelling: the fields of the first one after a `#` (or a `?`), on
/// an address ending in `/connect`, or on `safenest://connect`, which is how
/// the page that link opens hands them to this app.
///
/// Only the fields are read. The address the link is on decides nothing.
Map<Object?, Object?>? _fromLink(String text) {
  final u = Uri.tryParse(text);
  // user:pass@host is how a link hides where it really goes.
  if (u == null || u.userInfo.isNotEmpty) return null;
  final page = (u.scheme == 'https' || u.scheme == 'http') &&
      u.host.isNotEmpty &&
      (u.path == '/connect' || u.path == '/connect/');
  final app = u.scheme == 'safenest' && u.host == 'connect' && (u.path.isEmpty || u.path == '/');
  if (!page && !app) return null;
  final Map<String, String> fields;
  try {
    // After the `#` wins: that part is never sent to a server, so it is where
    // the computer's side puts them.
    fields = {...Uri.splitQueryString(u.query), ...Uri.splitQueryString(u.fragment)};
  } catch (_) {
    return null; // a broken %-escape
  }
  return fields['sn'] == '1' ? fields : null;
}

/// The Wi-Fi address: http or https, and only ever a private one. A public
/// host here would be an internet address dressed as a home one, and the code
/// would then travel to it in the clear. Loopback is refused too: on the phone
/// it means the phone itself, which a real computer never offers.
String _homeAddress(Object? v) {
  final u = _parse(v);
  if (u == null || (u.scheme != 'http' && u.scheme != 'https')) return '';
  final loopback = u.host == 'localhost' || u.host.startsWith('127.');
  return isPrivateHost(u.host) && !loopback ? _origin(u) : '';
}

/// The web address: https only, and not a private host (that is `l`'s job).
String _webAddress(Object? v) {
  final u = _parse(v);
  if (u == null || u.scheme != 'https') return '';
  return isPrivateHost(u.host) ? '' : _origin(u);
}

Uri? _parse(Object? v) {
  if (v is! String || v.length > 300) return null;
  final u = Uri.tryParse(v.trim().toLowerCase());
  // user:pass@host is how a link hides where it really goes.
  if (u == null || u.host.isEmpty || u.userInfo.isNotEmpty) return null;
  return u;
}

/// Scheme, host and port only: the same shape a typed address normalises to,
/// so the remembered-address list does not grow a second entry for it.
String _origin(Uri u) =>
    u.hasPort ? '${u.scheme}://${u.host}:${u.port}' : '${u.scheme}://${u.host}';
