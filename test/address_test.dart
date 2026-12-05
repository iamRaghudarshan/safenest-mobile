/// Home and away are two addresses for one computer, and both must work.
///
/// A LAN address must be accepted over http — insisting on https would make the
/// app unusable at home for anyone without a domain, which is everybody on the
/// day they install it. A PUBLIC address must not be, or the password goes over
/// the internet in the clear.
///
/// That single distinction is the whole of normaliseAddress, and it is the sort
/// of rule that is quietly relaxed by a later edit.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:safenest/session.dart';

void main() {
  group('what a person might type', () {
    test('a bare domain becomes https', () {
      expect(Session.normaliseAddress('safenest.example.com'),
          'https://safenest.example.com');
    });

    test('a home IP with a port stays http', () {
      // The case this whole feature exists for.
      expect(Session.normaliseAddress('192.168.0.170:8080'),
          'http://192.168.0.170:8080');
    });

    test('every private range is treated as home', () {
      for (final ip in ['192.168.1.5:8080', '10.0.0.4:8080',
                        '172.16.3.9:8080', '172.31.255.1:8080',
                        'localhost:8080', '127.0.0.1:8080']) {
        expect(Session.normaliseAddress(ip), startsWith('http://'),
            reason: '$ip is a private address and must not be forced to https');
      }
    });

    test('a PUBLIC address is forced to https', () {
      // 172.32 is outside the private range - one digit from 172.31, and the
      // reason the check is a range rather than a "starts with 172".
      expect(Session.normaliseAddress('172.32.0.1:8080'), startsWith('https://'));
      expect(Session.normaliseAddress('8.8.8.8'), startsWith('https://'));
      expect(Session.normaliseAddress('example.com'), startsWith('https://'));
    });

    test('trailing slashes and capitals are tidied', () {
      expect(Session.normaliseAddress('https://SafeNest.Example.com/'),
          'https://safenest.example.com');
      expect(Session.normaliseAddress('  safenest.example.com//  '),
          'https://safenest.example.com');
    });

    test('an explicit scheme is respected for a home address', () {
      expect(Session.normaliseAddress('http://192.168.0.170:8080'),
          'http://192.168.0.170:8080');
      expect(Session.normaliseAddress('https://192.168.0.170:8443'),
          'https://192.168.0.170:8443');
    });

    test('an explicit http:// to a PUBLIC host is refused', () {
      // Typing the scheme used to be a way round the rule above: the password
      // then crossed the internet in the clear on Android.
      expect(() => Session.normaliseAddress('http://safenest.example.com'),
          throwsA(isA<Object>()));
      expect(() => Session.normaliseAddress('http://8.8.8.8:8080'),
          throwsA(isA<Object>()));
    });
  });

  group('the browser harness override', () {
    tearDown(() => Session.forcedAddress = null);

    test('is off unless something sets it', () {
      // THE POINT OF THIS TEST. `forcedAddress` is set by web_main.dart, which
      // no phone build imports — but it is a mutable static on a class every
      // screen touches, and if it ever came to be set in a shipped build the
      // app would silently ignore the address the person typed and send their
      // password somewhere else. It is the kind of switch that is invisible
      // until it is catastrophic, so its default is pinned.
      expect(Session.forcedAddress, isNull);
      expect(Session.normaliseAddress('safenest.example.com'),
          'https://safenest.example.com');
    });

    test('when set, it answers for every address — including a real domain', () {
      // Which is the whole reason it exists: a browser cannot reach another
      // origin, so the harness has to route everything back through the page
      // it was served from.
      Session.forcedAddress = 'http://127.0.0.1:5601';
      expect(Session.normaliseAddress('app.safenesthub.in'),
          'http://127.0.0.1:5601');
      expect(Session.normaliseAddress('192.168.0.170:8080'),
          'http://127.0.0.1:5601');
      expect(Session.normaliseAddress(''), 'http://127.0.0.1:5601');
    });
  });
}
