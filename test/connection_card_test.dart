// "Connect to your computer" on Home: which line it shows, and the domain it names.
import 'package:flutter_test/flutter_test.dart';

import 'package:safenest/connect_route.dart';
import 'package:safenest/widgets/connection_card.dart';

void main() {
  test('the folded line says how the phone is connected', () {
    expect(connStateOf(direct: true, away: false, offlineMode: false), ConnState.wifi);
    expect(connStateOf(direct: false, away: false, offlineMode: false), ConnState.internet);
    // A failure to reach it outranks the route, and the owner's offline mode outranks both.
    expect(connStateOf(direct: true, away: true, offlineMode: false), ConnState.away);
    expect(connStateOf(direct: false, away: true, offlineMode: true), ConnState.offlineMode);
  });

  test('"through the internet" names the domain, not the app. subdomain', () {
    expect(hostLabel('https://app.safenesthub.in/'), 'safenesthub.in');
    expect(hostLabel('https://safenesthub.in'), 'safenesthub.in');
    expect(hostLabel('https://safenest.raghudarshan.online'), 'safenest.raghudarshan.online');
    expect(hostLabel(null), 'your domain');
  });

  test('Wi-Fi chosen but not connected says why', () {
    expect(wifiMissNote(NetKind.other), contains('mobile data'));
    expect(wifiMissNote(NetKind.local), contains('same Wi-Fi'));
    expect(wifiMissNote(NetKind.none), contains('no connection'));
  });
}
