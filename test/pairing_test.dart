// The QR code from the computer's "Connect my phone" window (lib/pairing.dart).
//
// A camera reads whatever QR code it is pointed at, so this parser is the one
// place that decides whether a code is ours and which addresses the one-time
// sign-in may be sent to. Every refusal below is a way a code could otherwise
// send that sign-in somewhere it should not go.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:safenest/pairing.dart';

const _code = 'Zx9_kQ-3vT0bN8mLp2Ys7aWc4Hd1Ef6G'; // 32 chars, like token_urlsafe(24)

String _qr({Object? sn = 1, Object? c = _code, Object? l, Object? p}) => jsonEncode({
      'sn': sn,
      'c': c,
      'l': ?l,
      'p': ?p,
    });

void main() {
  group('a real code', () {
    test('both addresses: the web address is tried first', () {
      final pair = parsePairPayload(_qr(l: 'http://192.168.0.170:8080', p: 'https://asha-home.safenesthub.in'))!;
      expect(pair.code, _code);
      expect(pair.lan, 'http://192.168.0.170:8080');
      expect(pair.public, 'https://asha-home.safenesthub.in');
      expect(pair.routes, ['https://asha-home.safenesthub.in', 'http://192.168.0.170:8080']);
    });

    test('home Wi-Fi only', () {
      final pair = parsePairPayload(_qr(l: 'http://10.0.0.5:8080'))!;
      expect(pair.public, '');
      expect(pair.routes, ['http://10.0.0.5:8080']);
    });

    test('web address only', () {
      final pair = parsePairPayload(_qr(p: 'https://photos.example.com'))!;
      expect(pair.lan, '');
      expect(pair.routes, ['https://photos.example.com']);
    });

    test('path and query are dropped, the port is kept, case is folded', () {
      final pair = parsePairPayload(_qr(
        l: 'http://192.168.1.9:8080/app/login?next=/',
        p: 'https://Photos.Example.COM:8443/x?y=1',
      ))!;
      expect(pair.lan, 'http://192.168.1.9:8080');
      expect(pair.public, 'https://photos.example.com:8443');
    });

    test('whitespace around the text is ignored', () {
      expect(parsePairPayload('  ${_qr(l: 'http://192.168.0.2:8080')}\n'), isNotNull);
    });

    test('a .local name and the whole 172.16/12 block count as home', () {
      expect(parsePairPayload(_qr(l: 'http://asha-pc.local:8080'))!.lan, 'http://asha-pc.local:8080');
      expect(parsePairPayload(_qr(l: 'http://172.31.4.2:8080'))!.lan, 'http://172.31.4.2:8080');
    });
  });

  group('not ours', () {
    test('nothing, or some other QR code', () {
      expect(parsePairPayload(null), isNull);
      expect(parsePairPayload(''), isNull);
      expect(parsePairPayload('https://example.com/menu'), isNull);
      expect(parsePairPayload('WIFI:S:Home;T:WPA;P:secret;;'), isNull);
      expect(parsePairPayload('{not json'), isNull);
      expect(parsePairPayload('[1,2,3]'), isNull);
    });

    test('another app\'s JSON, or a future version of ours', () {
      expect(parsePairPayload(jsonEncode({'c': _code, 'l': 'http://192.168.0.2:8080'})), isNull);
      expect(parsePairPayload(_qr(sn: 2, l: 'http://192.168.0.2:8080')), isNull);
      expect(parsePairPayload(_qr(sn: '1', l: 'http://192.168.0.2:8080')), isNull);
    });

    test('a code that is not a sign-in code', () {
      for (final bad in ['short', 'has spaces in it but is long enough', 'slash/slash/slash/slash/slash', 'plus+plus+plus+plus+plus+', 123456789012345678]) {
        expect(parsePairPayload(_qr(c: bad, l: 'http://192.168.0.2:8080')), isNull, reason: '$bad');
      }
      expect(parsePairPayload(_qr(c: 'a' * 129, l: 'http://192.168.0.2:8080')), isNull);
    });

    test('something huge', () {
      final huge = _qr(l: 'http://192.168.0.2:8080').replaceFirst('{', '{"pad":"${'x' * 2100}",');
      expect(parsePairPayload(huge), isNull);
    });

    test('no address at all', () {
      expect(parsePairPayload(_qr()), isNull);
      expect(parsePairPayload(_qr(l: '', p: '')), isNull);
      expect(parsePairPayload(_qr(l: 5, p: true)), isNull);
    });
  });

  group('addresses it must not send the code to', () {
    test('an internet host posing as the home address', () {
      expect(parsePairPayload(_qr(l: 'http://203.0.113.7:8080')), isNull);
      expect(parsePairPayload(_qr(l: 'http://evil.example.com')), isNull);
      expect(parsePairPayload(_qr(l: 'http://172.32.0.1:8080')), isNull, reason: 'outside 172.16/12');
    });

    test('the phone itself', () {
      expect(parsePairPayload(_qr(l: 'http://127.0.0.1:8080')), isNull);
      expect(parsePairPayload(_qr(l: 'http://localhost:8080')), isNull);
    });

    test('a web address without https', () {
      expect(parsePairPayload(_qr(p: 'http://photos.example.com')), isNull);
    });

    test('a home address in the web slot', () {
      expect(parsePairPayload(_qr(p: 'https://192.168.0.170:8080')), isNull);
    });

    test('a link hiding where it goes behind user@', () {
      expect(parsePairPayload(_qr(p: 'https://photos.example.com@evil.example.net')), isNull);
      expect(parsePairPayload(_qr(l: 'http://me:pw@192.168.0.2:8080')), isNull);
    });

    test('other schemes and oversized addresses', () {
      expect(parsePairPayload(_qr(l: 'ftp://192.168.0.2')), isNull);
      expect(parsePairPayload(_qr(p: 'javascript:alert(1)')), isNull);
      expect(parsePairPayload(_qr(p: 'https://${'a' * 300}.example.com')), isNull);
    });

    test('one bad address does not throw away a good one', () {
      final pair = parsePairPayload(_qr(l: 'http://203.0.113.7:8080', p: 'https://photos.example.com'))!;
      expect(pair.lan, '');
      expect(pair.routes, ['https://photos.example.com']);
    });
  });
}
