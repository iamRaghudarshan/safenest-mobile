// Direct on home Wi-Fi, over the internet everywhere else — and the token
// never reaches a LAN address that has not proven it is this computer.
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:safenest/api.dart';
import 'package:safenest/connect_route.dart';
import 'package:safenest/session.dart';
import 'package:safenest/widgets/direct_connect_sheet.dart';

class _Mem extends FlutterSecureStorage {
  final data = <String, String>{};

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      data[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value != null) data[key] = value;
  }

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    data.remove(key);
  }
}

const kLan = 'http://192.168.1.5:8080';
const kPublic = 'https://app.example.com';
const kSid = '0123456789abcdef0123456789abcdef';
final kKey = List<int>.generate(32, (i) => i * 7 % 256);
final kInfo = ConnectInfo(lan: kLan, public: kPublic, serverId: kSid, lanKey: kKey);

http.Response _json(int status, Object body) => http.Response(
    jsonEncode(body), status,
    headers: {'content-type': 'application/json'});

/// Two machines behind one mock: the internet address, and whatever answers
/// at the LAN address — the real computer, an impostor, or nothing at all.
class _Net {
  _Net({this.lan = _Lan.real});

  _Lan lan;
  bool internetUp = true;
  final lanAuth = <String?>[];          // Authorization seen at the LAN address
  final lanPaths = <String>[];
  final internetPaths = <String>[];

  MockClient client() => MockClient((req) async {
        final origin = '${req.url.scheme}://${req.url.authority}';
        if (origin == kLan) {
          lanPaths.add(req.url.path);
          lanAuth.add(req.headers['Authorization']);
          switch (lan) {
            case _Lan.off:
              throw const SocketException('No route to host');
            case _Lan.impostor:
              // Answers everything, knows nothing.
              if (req.url.path == '/api/connect/prove') {
                return _json(200, {'server_id': kSid, 'mac': base64.encode(List.filled(32, 1))});
              }
              return _json(200, {'id': 1, 'stolen': true});
            case _Lan.real:
              if (req.url.path == '/api/connect/prove') {
                final n = base64.decode(jsonDecode(req.body)['nonce'] as String);
                return _json(200, {'server_id': kSid, 'mac': base64.encode(proofMac(kKey, n, kSid))});
              }
              return _json(200, {'via': 'lan'});
          }
        }
        if (origin == kPublic) {
          internetPaths.add(req.url.path);
          if (!internetUp) throw const SocketException('Network is unreachable');
          if (req.url.path == '/api/connect/addresses') {
            return _json(200, {...kInfo.toJson()});
          }
          return _json(200, {'via': 'internet'});
        }
        throw StateError('unexpected host $origin');
      });

  bool get tokenLeakedToLan => lanAuth.any((a) => a != null);
}

enum _Lan { real, impostor, off }

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the rule', () {
    test('unproven is always internet, whatever the setting', () {
      for (final m in DirectMode.values) {
        for (final a in [null, true, false]) {
          expect(chooseRoute(proven: false, mode: m, sessionAnswer: a),
              RouteChoice.internet);
        }
      }
    });

    test('proven: Never / Always / Ask', () {
      expect(chooseRoute(proven: true, mode: DirectMode.never, sessionAnswer: true),
          RouteChoice.internet);
      expect(chooseRoute(proven: true, mode: DirectMode.always, sessionAnswer: false),
          RouteChoice.direct);
      expect(chooseRoute(proven: true, mode: DirectMode.ask), RouteChoice.ask);
      expect(chooseRoute(proven: true, mode: DirectMode.ask, sessionAnswer: true),
          RouteChoice.direct);
      expect(chooseRoute(proven: true, mode: DirectMode.ask, sessionAnswer: false),
          RouteChoice.internet);
    });

    test('addresses that could leak are dropped on arrival', () {
      final i = ConnectInfo.fromJson({
        'lan': 'http://8.8.8.8:8080', // not private
        'public': 'http://app.example.com', // not https
        'server_id': kSid,
        'lan_key': base64.encode(kKey),
      })!;
      expect(i.lan, '');
      expect(i.public, '');
      final ok = ConnectInfo.fromJson({...kInfo.toJson(), 'public': 'HTTPS://App.Example.com/'})!;
      expect(ok.lan, kLan);
      expect(ok.public, kPublic);
      expect(ConnectInfo.fromJson({...kInfo.toJson(), 'lan_key': base64.encode([1, 2])}), isNull,
          reason: 'a key too short to mean anything');
      expect(ConnectInfo.fromJson({...kInfo.toJson(), 'server_id': ''}), isNull);
    });

    test('internet route: signed in on the LAN but away -> the public address', () {
      expect(internetRouteFor(kPublic, kInfo), kPublic);
      expect(internetRouteFor(kLan, kInfo), kPublic);
      expect(internetRouteFor(kLan, null), kLan, reason: 'an older server: as before');
      expect(lanCandidates(kPublic, kInfo), [kLan]);
      expect(lanCandidates('http://192.168.1.9:8080', kInfo), [kLan, 'http://192.168.1.9:8080']);
    });

    test('netKindOf', () {
      expect(netKindOf([ConnectivityResult.wifi]), NetKind.local);
      expect(netKindOf([ConnectivityResult.ethernet]), NetKind.local);
      expect(netKindOf([ConnectivityResult.vpn, ConnectivityResult.wifi]), NetKind.local);
      expect(netKindOf([ConnectivityResult.mobile]), NetKind.other);
      expect(netKindOf([ConnectivityResult.none]), NetKind.none);
    });

    test('constant-time compare', () {
      expect(constantTimeEquals([1, 2, 3], [1, 2, 3]), isTrue);
      expect(constantTimeEquals([1, 2, 3], [1, 2, 4]), isFalse);
      expect(constantTimeEquals([1, 2], [1, 2, 3]), isFalse);
    });
  });

  group('the proof', () {
    test('the real computer passes, and is sent no token', () async {
      final net = _Net();
      final ok = await http.runWithClient(() => proveLan(kLan, kInfo), net.client);
      expect(ok, isTrue);
      expect(net.lanPaths, ['/api/connect/prove']);
      expect(net.tokenLeakedToLan, isFalse);
    });

    test('an impostor at the same address fails', () async {
      final net = _Net(lan: _Lan.impostor);
      expect(await http.runWithClient(() => proveLan(kLan, kInfo), net.client), isFalse);
    });

    test('the right MAC for the wrong server fails', () async {
      final other = ConnectInfo(lan: kLan, public: kPublic, serverId: 'f' * 32, lanKey: kKey);
      expect(await http.runWithClient(() => proveLan(kLan, other), _Net().client), isFalse);
    });

    test('nothing there fails quickly', () async {
      final net = _Net(lan: _Lan.off);
      expect(await http.runWithClient(() => proveLan(kLan, kInfo), net.client), isFalse);
    });

    test('a slow answer is a no', () async {
      final slow = MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return _json(200, {});
      });
      expect(
          await http.runWithClient(
              () => proveLan(kLan, kInfo, timeout: const Duration(milliseconds: 50)), () => slow),
          isFalse);
    });

    test('a public address is never even asked', () async {
      var asked = 0;
      final c = MockClient((_) async {
        asked++;
        return _json(200, {});
      });
      expect(await http.runWithClient(() => proveLan('http://8.8.8.8', kInfo), () => c), isFalse);
      expect(asked, 0);
    });

    // checkLan is the same proof, naming the failure for the "couldn't connect
    // through Wi-Fi" alert.
    test('checkLan names each outcome', () async {
      Future<LanCheck> check(_Lan lan, [ConnectInfo? info]) =>
          http.runWithClient(() => checkLan(kLan, info ?? kInfo), _Net(lan: lan).client);
      expect(await check(_Lan.real), LanCheck.ok);
      expect(await check(_Lan.off), LanCheck.unreachable);
      expect(await check(_Lan.impostor), LanCheck.notThisComputer);
      final other = ConnectInfo(lan: kLan, public: kPublic, serverId: 'f' * 32, lanKey: kKey);
      expect(await check(_Lan.real, other), LanCheck.notThisComputer);
      expect(await checkLan('', kInfo), LanCheck.noAddress);
      expect(await checkLan('http://8.8.8.8', kInfo), LanCheck.noAddress);
    });

    test('checkLan: a slow answer is unreachable, a 404 is not this computer', () async {
      final slow = MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return _json(200, {});
      });
      expect(
          await http.runWithClient(
              () => checkLan(kLan, kInfo, timeout: const Duration(milliseconds: 50)), () => slow),
          LanCheck.unreachable);
      final notFound = MockClient((_) async => http.Response('nope', 404));
      expect(await http.runWithClient(() => checkLan(kLan, kInfo), () => notFound),
          LanCheck.notThisComputer);
    });

    test('the computer\'s Wi-Fi name is carried and stored, and optional', () {
      final j = {...kInfo.toJson(), 'wifi': ' PTSPL_WAP '};
      final i = ConnectInfo.fromJson(j)!;
      expect(i.wifi, 'PTSPL_WAP');
      expect(ConnectInfo.fromJson(i.toJson()), i);
      expect(ConnectInfo.fromJson(kInfo.toJson())!.wifi, '');
      expect(kInfo.toJson().containsKey('wifi'), isFalse);
    });
  });

  group('Session switching', () {
    late _Net net;
    late NetKind kind;
    late List<DirectAnswer?> answers;
    late int asked;

    Session make({DirectMode mode = DirectMode.ask, String home = kPublic, _Mem? store}) {
      final s = Session(store: store ?? _Mem(), netKind: () async => kind)
        ..debugSignedIn(home, 'secret-token', connect: kInfo, mode: mode);
      s.askDirect = () async {
        asked++;
        return answers.isEmpty ? const DirectAnswer(connect: false) : answers.removeAt(0);
      };
      return s;
    }

    Future<T> on<T>(Future<T> Function() f) => http.runWithClient(f, net.client);

    setUp(() {
      net = _Net();
      kind = NetKind.local;
      answers = [];
      asked = 0;
    });

    test('proof ok -> asked -> Connect directly -> requests go to the LAN', () async {
      final s = make();
      expect(s.baseUrl, kPublic);
      answers.add(const DirectAnswer(connect: true));
      await on(s.reevaluateRoute);
      expect(asked, 1);
      expect(s.connectedDirectly, isTrue);
      expect(s.baseUrl, kLan);
      expect(connectionStatusText(s), 'Connected directly (home Wi-Fi)');
      final r = await on(() => s.api.get('/api/thing'));
      expect(r, {'via': 'lan'});
      // Proved twice (before the question and after the answer) with no token,
      // then the real request carried it.
      expect(net.lanAuth.take(2), [null, null]);
      expect(net.lanAuth.last, 'Bearer secret-token');
    });

    test('Keep using internet (not remembered) holds for this visit only', () async {
      final s = make();
      await on(s.reevaluateRoute); // x / keep using internet
      expect(asked, 1);
      expect(s.connectedDirectly, isFalse);
      await on(s.reevaluateRoute); // resume on the same Wi-Fi
      expect(asked, 1, reason: 'not asked again on the same visit');
      kind = NetKind.other; // left the house
      await on(s.reevaluateRoute);
      kind = NetKind.local; // came back
      answers.add(const DirectAnswer(connect: true));
      await on(s.reevaluateRoute);
      expect(asked, 2, reason: 'a new visit asks again');
      expect(s.connectedDirectly, isTrue);
    });

    test('Remember: yes becomes Always, and is not asked again', () async {
      final s = make();
      answers.add(const DirectAnswer(connect: true, remember: true));
      await on(s.reevaluateRoute);
      expect(s.directMode, DirectMode.always);
      expect((await SharedPreferences.getInstance()).getString(kDirectModePref), 'always');
      kind = NetKind.other;
      await on(s.reevaluateRoute);
      kind = NetKind.local;
      await on(s.reevaluateRoute);
      expect(asked, 1);
      expect(s.connectedDirectly, isTrue);
    });

    test('Remember: no becomes Never, and the LAN is not even probed', () async {
      final s = make();
      answers.add(const DirectAnswer(connect: false, remember: true));
      await on(s.reevaluateRoute);
      expect(s.directMode, DirectMode.never);
      net.lanPaths.clear();
      await on(s.reevaluateRoute);
      expect(net.lanPaths, isEmpty);
      expect(s.connectedDirectly, isFalse);
      expect(asked, 1);
    });

    test('proof fails -> stays on the internet, nobody asked', () async {
      net.lan = _Lan.off;
      final s = make(mode: DirectMode.always);
      await on(s.reevaluateRoute);
      expect(s.baseUrl, kPublic);
      expect(s.connectedDirectly, isFalse);
      expect(asked, 0);
    });

    test('network change to cellular -> back to the internet', () async {
      final s = make(mode: DirectMode.always);
      await on(s.reevaluateRoute);
      expect(s.connectedDirectly, isTrue);
      kind = NetKind.other;
      await on(s.reevaluateRoute);
      expect(s.connectedDirectly, isFalse);
      expect(s.baseUrl, kPublic);
      expect(connectionStatusText(s), 'Connected over the internet');
    });

    test('NEVER the token to an unproven LAN address — an impostor at the '
        'same IP on another Wi-Fi', () async {
      net.lan = _Lan.impostor;
      final s = make(mode: DirectMode.always, home: kLan);
      // Signed in at home on the LAN address; now somewhere else.
      expect(s.baseUrl, kPublic, reason: 'never start on an unproven LAN');
      await on(s.reevaluateRoute);
      await on(() => s.api.get('/api/expenses'));
      net.internetUp = false; // even with the internet failing...
      await on(() => s.api.get('/api/notes').catchError((_) => null));
      await expectLater(on(() => s.changeAddress(kLan)), throwsA(isA<ApiError>()));
      expect(net.lanPaths, isNotEmpty, reason: 'it was asked to prove itself');
      expect(net.tokenLeakedToLan, isFalse);
      expect(s.connectedDirectly, isFalse);
    });

    test('a request in flight when the LAN vanishes is retried once on the internet',
        () async {
      final s = make(mode: DirectMode.always);
      await on(s.reevaluateRoute);
      expect(s.connectedDirectly, isTrue);
      final api = s.api;
      net.lan = _Lan.off; // walked out of the house
      final r = await on(() => api.get('/api/thing'));
      expect(r, {'via': 'internet'});
      expect(s.connectedDirectly, isFalse);
      expect(api.baseUrl, kPublic, reason: 'the Api object follows the new route');
    });

    test('home with the broadband down: the internet request is retried on the '
        'proven LAN', () async {
      final s = make(mode: DirectMode.always);
      net.internetUp = false;
      final r = await on(() => s.api.get('/api/thing'));
      expect(r, {'via': 'lan'});
      expect(s.connectedDirectly, isTrue);
    });

    test('in Ask mode a retry never raises the question or goes direct', () async {
      final s = make();
      net.internetUp = false;
      await expectLater(on(() => s.api.get('/api/thing')), throwsA(isA<ApiError>()));
      expect(asked, 0);
      expect(s.connectedDirectly, isFalse);
    });

    test('Profile setting: Never drops a direct connection at once', () async {
      final s = make(mode: DirectMode.always);
      await on(s.reevaluateRoute);
      expect(s.connectedDirectly, isTrue);
      await on(() => s.setDirectMode(DirectMode.never));
      expect(s.connectedDirectly, isFalse);
      expect(s.baseUrl, kPublic);
    });

    test('addresses are fetched over the trusted route and stored', () async {
      final store = _Mem();
      final s = Session(store: store, netKind: () async => NetKind.none)
        ..debugSignedIn(kPublic, 't');
      await on(() => s.fetchConnectInfo(force: true));
      expect(s.connectInfo, kInfo);
      expect(jsonDecode(store.data[kConnectInfoKey]!)['server_id'], kSid);
      expect(net.internetPaths, contains('/api/connect/addresses'));
    });

    test('restore never starts on the LAN', () async {
      final store = _Mem()
        ..data['server.url'] = kLan
        ..data['server.token'] = 't'
        ..data[kConnectInfoKey] = jsonEncode(kInfo.toJson());
      kind = NetKind.other;
      final s = Session(store: store, netKind: () async => kind);
      await on(s.restore);
      expect(s.baseUrl, kPublic);
      expect(s.homeAddress, kLan);
      expect(net.tokenLeakedToLan, isFalse);
    });
  });

  group('background and backup use the same rule', () {
    test('headless: proven LAN, else the internet', () async {
      final net = _Net();
      expect(
          await http.runWithClient(
              () => headlessActiveUrl(kLan, info: kInfo, mode: DirectMode.ask), net.client),
          kLan);
      net.lan = _Lan.impostor;
      expect(
          await http.runWithClient(
              () => headlessActiveUrl(kLan, info: kInfo, mode: DirectMode.always), net.client),
          kPublic);
      expect(net.tokenLeakedToLan, isFalse);
      expect(await headlessActiveUrl(kLan, info: kInfo, mode: DirectMode.never, probe: (_, _) async => true),
          kPublic);
    });

    test('uploads: Never keeps them on the internet; a scan is proof-gated', () async {
      expect(
          await provenLanForUploads(info: kInfo, mode: DirectMode.never, probe: (_, _) async => true),
          isNull);
      final tried = <String>[];
      final got = await provenLanForUploads(
        info: kInfo,
        mode: DirectMode.ask,
        probe: (u, _) async {
          tried.add(u);
          return u == 'http://192.168.1.77:8080';
        },
        extra: (port) async => ['http://192.168.1.77:$port', 'http://8.8.8.8:$port'],
      );
      expect(got, 'http://192.168.1.77:8080');
      expect(tried, [kLan, 'http://192.168.1.77:8080'],
          reason: 'a public address from a scan is never a candidate');
    });
  });

  group('the sheet', () {
    Future<DirectAnswer?> open(WidgetTester tester) async {
      DirectAnswer? got;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async => got = await showDirectConnectSheet(ctx),
            child: const Text('go'),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.text('Connect directly?'), findsOneWidget);
      expect(find.textContaining("You're on the same network"), findsOneWidget);
      return got;
    }

    testWidgets('Connect directly + Remember', (tester) async {
      DirectAnswer? got;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async => got = await showDirectConnectSheet(ctx),
            child: const Text('go'),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('direct-remember')));
      await tester.pump();
      await tester.tap(find.text('Connect directly'));
      await tester.pumpAndSettle();
      expect(got?.connect, isTrue);
      expect(got?.remember, isTrue);
    });

    testWidgets('Keep using internet', (tester) async {
      await open(tester);
      await tester.tap(find.text('Keep using internet'));
      await tester.pumpAndSettle();
      expect(find.text('Connect directly?'), findsNothing);
    });

    testWidgets('the x is "keep using internet", not "could not ask"', (tester) async {
      DirectAnswer? got;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async => got = await showDirectConnectSheet(ctx),
            child: const Text('go'),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(got, isNotNull);
      expect(got!.connect, isFalse);
      expect(got!.remember, isFalse);
    });
  });
}
