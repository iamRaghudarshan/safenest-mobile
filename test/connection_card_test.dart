// "Connect to your computer" on Home: which line it shows, the domain it names,
// and — when "Directly through Wi-Fi" does not connect — the reason it finds
// and the alert that explains it.
import 'package:flutter/material.dart';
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

  group('the line names the connection actually in use', () {
    // Reported 14 Dec 2026: "Connected through the internet · Using
    // 192.168.0.74". The card named the address signed in with, and right
    // after launch the app really was on that LAN address.
    test('talking to a LAN address is Wi-Fi, whatever the route switch says', () {
      expect(usingDirect(connectedDirectly: false, activeUrl: 'http://192.168.0.74:8080'), isTrue);
      expect(usingDirect(connectedDirectly: true, activeUrl: 'https://app.safenesthub.in'), isTrue);
      expect(usingDirect(connectedDirectly: false, activeUrl: 'https://app.safenesthub.in'), isFalse);
      expect(usingDirect(connectedDirectly: false, activeUrl: null), isFalse);
    });

    test('"through the internet" names the domain, never a 192.168 address', () {
      expect(internetHostLabel(public: 'https://app.safenesthub.in', home: 'http://192.168.0.74:8080'),
          'safenesthub.in');
      expect(internetHostLabel(public: '', home: 'https://app.safenesthub.in'), 'safenesthub.in');
      expect(internetHostLabel(public: '', home: 'http://192.168.0.74:8080'), 'your domain');
      expect(internetHostLabel(), 'your domain');
    });
  });

  group('why Wi-Fi did not connect', () {
    test('the phone\'s own network decides first', () {
      for (final lan in LanCheck.values) {
        expect(diagnoseWifi(net: NetKind.other, lan: lan), WifiMiss.mobileData);
        expect(diagnoseWifi(net: NetKind.none, lan: lan), WifiMiss.noConnection);
      }
    });

    test('on Wi-Fi, what happened at the computer\'s address decides', () {
      expect(diagnoseWifi(net: NetKind.local, lan: LanCheck.unreachable), WifiMiss.unreachable);
      expect(diagnoseWifi(net: NetKind.local, lan: LanCheck.notThisComputer),
          WifiMiss.notThisComputer);
      expect(diagnoseWifi(net: NetKind.local, lan: LanCheck.noAddress), WifiMiss.noAddress);
    });

    test('every reason has a title, a why and at least one step', () {
      for (final m in WifiMiss.values) {
        final a = wifiAdvice(m, computerWifi: 'PTSPL_WAP', lanUrl: 'http://192.168.0.74:8080');
        expect(a.title, isNotEmpty, reason: '$m');
        expect(a.why, isNotEmpty, reason: '$m');
        expect(a.steps, isNotEmpty, reason: '$m');
      }
    });

    test('the advice names the computer\'s Wi-Fi and address when known', () {
      final a = wifiAdvice(WifiMiss.unreachable,
          computerWifi: 'PTSPL_WAP', lanUrl: 'http://192.168.0.74:8080');
      expect(a.steps.first, contains('“PTSPL_WAP”'));
      expect(a.why, contains('192.168.0.74:8080'));
      expect(a.why, isNot(contains('http://')));
      expect(wifiAdvice(WifiMiss.mobileData, computerWifi: 'PTSPL_WAP').steps.first,
          contains('“PTSPL_WAP”'));
      // Unknown name: still a sentence a person can follow.
      expect(wifiAdvice(WifiMiss.unreachable).steps.first,
          contains('the same Wi-Fi as your computer'));
    });

    test('office and guest Wi-Fi that keeps devices apart is named as a cause', () {
      expect(wifiAdvice(WifiMiss.unreachable).steps.join(' '), contains('guest Wi-Fi'));
    });
  });

  group('connectThroughWifi', () {
    late List<String> calls;
    late bool isConnected;

    Future<WifiMiss?> run({
      NetKind net = NetKind.local,
      LanCheck lan = LanCheck.unreachable,
      bool connectsOnChoose = false,
      bool connectsAfterRefresh = false,
      bool connectsAfterCheck = false,
    }) {
      return connectThroughWifi(
        chooseWifi: () async {
          calls.add('choose');
          isConnected = connectsOnChoose;
        },
        connected: () => isConnected,
        refreshAddresses: () async {
          calls.add('refresh');
          if (connectsAfterRefresh) isConnected = true;
        },
        reevaluate: () async {
          calls.add('reevaluate');
          if (connectsAfterCheck && calls.contains('check')) isConnected = true;
        },
        netKind: () async => net,
        checkComputer: () async {
          calls.add('check');
          return lan;
        },
      );
    }

    setUp(() {
      calls = [];
      isConnected = false;
    });

    test('connected straight away: no alert, nothing else tried', () async {
      expect(await run(connectsOnChoose: true), isNull);
      expect(calls, ['choose']);
    });

    test('a changed address is fetched again before any alert', () async {
      expect(await run(connectsAfterRefresh: true), isNull);
      expect(calls, ['choose', 'refresh', 'reevaluate']);
    });

    test('a slow answer on the second look connects instead of alerting', () async {
      expect(await run(lan: LanCheck.ok, connectsAfterCheck: true), isNull);
      expect(calls.last, 'reevaluate');
    });

    test('on Wi-Fi and the computer silent: unreachable', () async {
      expect(await run(), WifiMiss.unreachable);
      expect(calls, ['choose', 'refresh', 'reevaluate', 'check']);
    });

    test('something else at that address: notThisComputer', () async {
      expect(await run(lan: LanCheck.notThisComputer), WifiMiss.notThisComputer);
    });

    test('on mobile data: says so, and does not probe the Wi-Fi address', () async {
      expect(await run(net: NetKind.other), WifiMiss.mobileData);
      expect(calls, ['choose']);
    });

    test('no network at all: noConnection', () async {
      expect(await run(net: NetKind.none), WifiMiss.noConnection);
    });
  });

  group('the alert', () {
    Future<WifiAlertChoice?> open(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      WifiAlertChoice? result;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  result = await showWifiAlert(
                    context,
                    wifiAdvice(WifiMiss.unreachable,
                        computerWifi: 'PTSPL_WAP', lanUrl: 'http://192.168.0.74:8080'),
                    computerWifi: 'PTSPL_WAP',
                    computerAddress: 'http://192.168.0.74:8080',
                  );
                },
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('shows the reason, the steps and the computer', (tester) async {
      await open(tester, const Size(412, 892));
      expect(find.byKey(const ValueKey('wifi-alert')), findsOneWidget);
      expect(find.text("Couldn't find your computer on this Wi-Fi"), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('Wi-Fi: PTSPL_WAP'), findsOneWidget);
      expect(find.text('Address: 192.168.0.74:8080'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('fits a small phone with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, const Size(320, 568));
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byKey(const ValueKey('wifi-alert-retry')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('wifi-alert-retry')).hitTestable(), findsOneWidget);
    });

    for (final (key, choice) in [
      ('wifi-alert-retry', WifiAlertChoice.retry),
      ('wifi-alert-internet', WifiAlertChoice.internet),
    ]) {
      testWidgets('$key answers $choice', (tester) async {
        WifiAlertChoice? got;
        tester.view.physicalSize = const Size(412, 892) * 3;
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => got = await showWifiAlert(
                    context, wifiAdvice(WifiMiss.mobileData)),
                child: const Text('go'),
              ),
            ),
          ),
        ));
        await tester.tap(find.text('go'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
        expect(got, choice);
        expect(find.byKey(const ValueKey('wifi-alert')), findsNothing);
      });
    }
  });
}
