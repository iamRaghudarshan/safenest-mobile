/// Plain http to the computer on the home Wi-Fi, for the two parts of the app
/// that Android's network security config governs: the spreadsheet web view
/// and the video player.
///
/// THE PROBLEM. A SafeNest at home is `http://192.168.1.5:8080` — no
/// certificate, and none to be had for a private address. Dart's own HTTP
/// client ignores network_security_config.xml, so the API, photos and
/// thumbnails have always worked over LAN http. WebView and ExoPlayer do NOT
/// ignore it, and that file cannot say "any private address": a `<domain>` is
/// matched as an exact host name (or a name suffix), never as an IP range, so
/// `192.168.1.0 includeSubdomains` matches nothing at all. Listing addresses
/// cannot cover somebody else's router, and permitting cleartext in
/// base-config would let anything in the process — any plugin, any page the
/// web view reaches — speak plain http to the whole internet.
///
/// THE ANSWER. A tiny HTTP relay bound to 127.0.0.1, the ONE address the
/// config permits in the clear. The web view and the player are pointed at
/// it; it forwards to the computer over Dart's own client, byte for byte.
///
/// WHY THIS IS SAFE:
///   * it only exists for an upstream that is http AND private — the same
///     rule Session.normaliseAddress enforces for sign-in — so it can never be
///     a cleartext path to the internet;
///   * it listens on loopback only, nothing off the phone can reach it;
///   * it adds no credentials: a request carries whatever the web view or the
///     player put in it (a signed URL, a page's own bearer token), so another
///     app on the phone that found the port gets exactly what it would get by
///     talking to the computer directly, which it can already do on the Wi-Fi;
///   * it refuses a request whose Host is not itself, which stops a web page in
///     some other browser using DNS rebinding to ride it.
///
/// iOS does not need it: NSAllowsLocalNetworking in Info.plist already permits
/// http to local addresses for every stack, and ATS cannot be relaxed per IP
/// either way. So the relay is Android-only, and [route] is a no-op elsewhere.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// The RFC 1918 ranges, loopback, and mDNS names — what "home network" means
/// for the cleartext rule. One definition, shared with Session.
bool isPrivateHost(String host) {
  final h = host.toLowerCase();
  return h == 'localhost' ||
      h.endsWith('.local') ||
      RegExp(r'^10\.').hasMatch(h) ||
      RegExp(r'^192\.168\.').hasMatch(h) ||
      RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(h) ||
      RegExp(r'^127\.').hasMatch(h);
}

bool _isLoopback(String host) =>
    host == 'localhost' || RegExp(r'^127\.').hasMatch(host);

/// Whether [url] has to go through the relay to load in a web view or player.
@visibleForTesting
bool needsLanBridge(Uri url, {required bool android}) =>
    android &&
    url.scheme == 'http' &&
    isPrivateHost(url.host) &&
    // The emulator's host alias and loopback are listed in the config already.
    !_isLoopback(url.host) &&
    url.host != '10.0.2.2';

class LanBridge {
  LanBridge._();
  static final instance = LanBridge._();

  /// Tried first so the web view keeps one origin across launches — its
  /// localStorage is per origin, and a fresh random port every launch would
  /// leave an old session token behind under every port it ever used.
  static const _preferredPort = 47613;

  HttpServer? _server;
  Future<HttpServer>? _starting;
  Uri? _upstream;
  final HttpClient _client = HttpClient()
    // Pass compressed bodies through untouched; the far end decodes them.
    ..autoUncompress = false
    ..connectionTimeout = const Duration(seconds: 15);

  /// The address to hand a web view or player for [url]: unchanged unless it
  /// is plain http to a private address on Android, in which case it is the
  /// same path and query on the loopback relay.
  Future<Uri> route(Uri url) async {
    if (kIsWeb || !needsLanBridge(url, android: Platform.isAndroid)) return url;
    return relayTo(url);
  }

  /// [route] without the platform and address checks, so a test on a desktop
  /// can drive the relay against a server on loopback. The app calls [route].
  @visibleForTesting
  Future<Uri> relayTo(Uri url) async {
    _upstream = Uri(scheme: url.scheme, host: url.host, port: url.port);
    final s = await _ensure();
    return url.replace(host: '127.0.0.1', port: s.port);
  }

  /// The origin the relay serves [url]'s server under, for checks that a
  /// navigation stays on the owner's computer.
  Future<String?> originFor(Uri url) async {
    final routed = await route(url);
    return routed == url ? null : '${routed.scheme}://${routed.host}:${routed.port}';
  }

  Future<HttpServer> _ensure() {
    final s = _server;
    if (s != null) return Future.value(s);
    return _starting ??= () async {
      HttpServer server;
      try {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, _preferredPort);
      } on SocketException {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      }
      server.autoCompress = false;
      // The computer's own security headers are passed through as sent; the
      // Dart server's defaults (X-Frame-Options and friends) would otherwise
      // be added on top and could contradict them.
      server.defaultResponseHeaders.clear();
      server.listen(_handle, onError: (Object e) {
        debugPrint('[lan-bridge] listener error: $e');
      });
      _server = server;
      _starting = null;
      return server;
    }();
  }

  static const _hopByHop = {
    'connection', 'keep-alive', 'proxy-authenticate', 'proxy-authorization',
    'te', 'trailer', 'transfer-encoding', 'upgrade', 'host',
  };

  Future<void> _handle(HttpRequest req) async {
    final up = _upstream;
    final me = _server;
    final res = req.response;
    try {
      final host = req.headers.host;
      if (up == null || me == null ||
          (host != '127.0.0.1' && host != 'localhost') ||
          (req.headers.port != me.port)) {
        res.statusCode = HttpStatus.forbidden;
        await res.close();
        return;
      }
      final self = 'http://127.0.0.1:${me.port}';
      final there = '${up.scheme}://${up.host}:${up.port}';
      final target = up.replace(
          path: req.uri.path, query: req.uri.hasQuery ? req.uri.query : null);

      final out = await _client.openUrl(req.method, target);
      out.followRedirects = false;
      out.persistentConnection = true;
      req.headers.forEach((name, values) {
        if (_hopByHop.contains(name)) return;
        for (final v in values) {
          // The server sees its own origin, as it would without the relay —
          // a CSRF or CORS check comparing Origin to Host must not fail just
          // because the request came the long way round.
          out.headers.add(
              name,
              (name == 'origin' || name == 'referer')
                  ? v.replaceFirst(self, there)
                  : v);
        }
      });
      out.headers.host = up.host;
      out.headers.port = up.port;
      // Framing is set explicitly: the incoming Transfer-Encoding is a
      // hop-by-hop header and is not copied, and a client request with
      // neither a length nor chunking leaves the far end waiting for a body
      // that never ends.
      if (req.contentLength >= 0) {
        out.contentLength = req.contentLength;
      } else if (req.headers.chunkedTransferEncoding) {
        out.headers.chunkedTransferEncoding = true;
      } else {
        out.contentLength = 0;
      }
      await out.addStream(req);
      final back = await out.close();

      res.statusCode = back.statusCode;
      res.reasonPhrase = back.reasonPhrase;
      // NOT res.headers.clear(): that also drops the response's chunked
      // framing, and a body with neither a length nor chunking leaves the
      // web view waiting on a response that never ends.
      back.headers.forEach((name, values) {
        if (_hopByHop.contains(name)) return;
        for (final v in values) {
          res.headers.add(
              name, name == 'location' ? v.replaceFirst(there, self) : v);
        }
      });
      await res.addStream(back);
      await res.close();
    } catch (e) {
      debugPrint('[lan-bridge] ${req.method} ${req.uri.path} failed: $e');
      try {
        res.statusCode = HttpStatus.badGateway;
        await res.close();
      } catch (_) {
        // Headers already sent; the client sees a cut-off response, which is
        // what a dropped connection to the computer looks like anyway.
      }
    }
  }

  @visibleForTesting
  Future<void> close() async {
    await _server?.close(force: true);
    _server = null;
    _starting = null;
    _upstream = null;
  }
}
