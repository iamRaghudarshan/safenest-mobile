// The loopback relay that lets Android's web view and video player reach a
// computer on the home Wi-Fi over plain http — without the network security
// config permitting cleartext anywhere but 127.0.0.1.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:safenest/lan_bridge.dart';

void main() {
  group('what goes through the relay', () {
    test('plain http to a home address, on Android only', () {
      for (final u in [
        'http://192.168.1.5:8080/x',
        'http://10.0.0.7/',
        'http://172.20.1.1:8000/',
        'http://safenest.local:8080/',
      ]) {
        expect(needsLanBridge(Uri.parse(u), android: true), isTrue, reason: u);
        expect(needsLanBridge(Uri.parse(u), android: false), isFalse,
            reason: 'iOS uses NSAllowsLocalNetworking: $u');
      }
    });

    test('never https, never the internet, never what the config allows '
        'already', () {
      for (final u in [
        'https://192.168.1.5:8080/',
        'http://safenest.example.com/',
        'http://8.8.8.8/',
        'http://172.32.0.1/', // just outside 172.16/12
        'http://127.0.0.1:8080/',
        'http://localhost:8080/',
        'http://10.0.2.2:8080/',
      ]) {
        expect(needsLanBridge(Uri.parse(u), android: true), isFalse, reason: u);
      }
    });

    test('the private-address rule', () {
      expect(isPrivateHost('192.168.0.1'), isTrue);
      expect(isPrivateHost('172.31.255.1'), isTrue);
      expect(isPrivateHost('172.15.0.1'), isFalse);
      expect(isPrivateHost('my.example.com'), isFalse);
      expect(isPrivateHost('evil192.168.1.1.example.com'), isFalse);
    });
  });

  group('the relay itself', () {
    late HttpServer upstream;
    final client = HttpClient();

    setUp(() async {
      upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((req) async {
        final body = await utf8.decodeStream(req);
        if (req.uri.path == '/go') {
          req.response.statusCode = 302;
          req.response.headers.set('location',
              'http://127.0.0.1:${upstream.port}/landed');
          await req.response.close();
          return;
        }
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'method': req.method,
          'path': req.uri.path,
          'query': req.uri.query,
          'body': body,
          'host': req.headers.value('host'),
          'origin': req.headers.value('origin'),
          'range': req.headers.value('range'),
        }));
        await req.response.close();
      });
    });

    tearDown(() async {
      await LanBridge.instance.close();
      await upstream.close(force: true);
    });

    test('forwards method, path, query, body and Range; the server sees its '
        'own origin', () async {
      final up = Uri.parse('http://127.0.0.1:${upstream.port}/api/x?a=1');
      final via = await LanBridge.instance.relayTo(up);
      expect(via.host, '127.0.0.1');
      expect(via.port, isNot(upstream.port));
      expect(via.path, '/api/x');
      expect(via.query, 'a=1');

      final req = await client.postUrl(via);
      req.headers.set('origin', 'http://127.0.0.1:${via.port}');
      req.headers.set('range', 'bytes=0-99');
      req.write('hello');
      final res = await req.close();
      final echo = jsonDecode(await utf8.decodeStream(res)) as Map;
      expect(res.statusCode, 200);
      expect(echo['method'], 'POST');
      expect(echo['path'], '/api/x');
      expect(echo['query'], 'a=1');
      expect(echo['body'], 'hello');
      expect(echo['range'], 'bytes=0-99');
      expect(echo['host'], '127.0.0.1:${upstream.port}');
      expect(echo['origin'], 'http://127.0.0.1:${upstream.port}');
    });

    test('redirects point back at the relay, not around it', () async {
      final via = await LanBridge.instance
          .relayTo(Uri.parse('http://127.0.0.1:${upstream.port}/go'));
      final req = await client.getUrl(via)..followRedirects = false;
      final res = await req.close();
      await res.drain<void>();
      expect(res.statusCode, 302);
      expect(res.headers.value('location'),
          'http://127.0.0.1:${via.port}/landed');
    });

    test('a request naming some other Host is refused (DNS rebinding)',
        () async {
      final via = await LanBridge.instance
          .relayTo(Uri.parse('http://127.0.0.1:${upstream.port}/api/x'));
      final req = await client.getUrl(via);
      req.headers.host = 'attacker.example.com';
      final res = await req.close();
      await res.drain<void>();
      expect(res.statusCode, 403);
    });
  });
}
