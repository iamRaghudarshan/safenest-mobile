// A link that opens the app and asks it to connect (lib/pair_link.dart).
//
// The computer's QR code can be opened by the phone's own camera; the page it
// opens has one button, which hands the app safenest://connect?... A link can
// come from anywhere, though, not only from that page. These tests pin the
// rule that makes that safe:
//
//   * a link never connects by itself: nothing is sent until Connect is pressed
//   * a link never moves a phone that is already connected
//   * a link that is not ours, or is damaged, connects to nothing
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:safenest/connect_route.dart';
import 'package:safenest/pair_link.dart';
import 'package:safenest/pairing.dart';
import 'package:safenest/screens/pair_link_screen.dart';
import 'package:safenest/screens/pair_scan_screen.dart';
import 'package:safenest/session.dart';
import 'package:safenest/theme.dart';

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

const kWeb = 'https://photos.example.com';
const kLan = 'http://192.168.1.5:8080';
const kCode = 'Zx9_kQ-3vT0bN8mLp2Ys7aWc4Hd1Ef6G';
const kRefused = 'That code has expired. Show a new one on your computer and scan it again.';

String link({String? code = kCode, String? l = kLan, String? p = kWeb, String sn = '1'}) {
  final q = <String>[
    'sn=$sn',
    if (code != null) 'c=$code',
    if (l != null) 'l=${Uri.encodeQueryComponent(l)}',
    if (p != null) 'p=${Uri.encodeQueryComponent(p)}',
  ];
  return 'safenest://connect?${q.join('&')}';
}

http.Response _json(int status, Object body) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

enum _Host { safenest, offline, refuses }

/// The computer behind one mock. Every request is remembered: "nothing was
/// sent" is the claim most of these tests make.
class _Net {
  _Host web = _Host.safenest;
  final paths = <String>[];
  final redeemed = <Map<String, dynamic>>[];

  MockClient client() => MockClient((req) async {
        final origin = '${req.url.scheme}://${req.url.authority}';
        paths.add('$origin${req.url.path}');
        if (web == _Host.offline) throw const SocketException('Network is unreachable');
        final path = req.url.path;
        if (path == '/api/health') return _json(200, {'ok': true, 'service': 'finmate-api'});
        if (path == '/api/auth/pair/redeem') {
          redeemed.add({'at': origin, ...jsonDecode(req.body) as Map<String, dynamic>});
          if (web == _Host.refuses) return _json(401, {'detail': kRefused});
          return _json(200, {
            'token': 'token-from-link',
            'user': {'id': 1, 'email': 'asha@example.in'},
            'modules': <String>[],
          });
        }
        if (path == '/api/auth/me') {
          return _json(200, {'user': {'id': 1, 'email': 'asha@example.in', 'name': 'Asha'}});
        }
        return _json(404, {'detail': 'Not Found'});
      });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the rule', () {
    PairLinkDecision out(String? raw, {bool signedIn = false, String? at}) =>
        decidePairLink(raw, signedIn: signedIn, currentAddress: at);

    test('anything that is not the app\'s own link is ignored', () {
      for (final raw in <String?>[
        null,
        '',
        '/',
        '/home',
        'https://photos.example.com/',
        // The same fields in the spellings only the in-app scanner reads. A
        // link from outside must use the app's own scheme.
        'https://photos.example.com/connect#sn=1&c=$kCode&p=${Uri.encodeQueryComponent(kWeb)}',
        '{"sn":1,"c":"$kCode","p":"$kWeb"}',
        'safenestx://connect?sn=1&c=$kCode',
      ]) {
        expect(out(raw), isA<PairLinkIgnore>(), reason: '$raw');
        expect(out(raw, signedIn: true, at: kWeb), isA<PairLinkIgnore>(), reason: '$raw (signed in)');
      }
    });

    test('a damaged link, or one naming an address it must not, connects to nothing', () {
      for (final raw in [
        'safenest://connect',
        'safenest://connect?sn=1',
        link(code: 'short'),
        link(sn: '2'),
        link(l: null, p: null),
        'safenest://somewhere-else?sn=1&c=$kCode&p=${Uri.encodeQueryComponent(kWeb)}',
        'safenest://connect/extra?sn=1&c=$kCode&p=${Uri.encodeQueryComponent(kWeb)}',
        // A home address that is on the internet, and a web address in the clear.
        link(l: 'http://203.0.113.9:8080', p: null),
        link(l: null, p: 'http://photos.example.com'),
        // user:pass@host hides where a link really goes.
        link(l: null, p: 'https://photos.example.com@evil.example'),
        'safenest://connect?sn=1&c=$kCode&p=%E0%A4%A',
      ]) {
        expect(out(raw), isA<PairLinkBroken>(), reason: raw);
      }
    });

    test('a good link, on a phone that is not connected, only ASKS', () {
      final d = out(link());
      expect(d, isA<PairLinkAsk>());
      d as PairLinkAsk;
      expect(d.pair.code, kCode);
      expect(d.pair.public, kWeb);
      expect(d.pair.lan, kLan);
    });

    test('the question names EVERY address the code could go to, best first', () {
      expect((out(link()) as PairLinkAsk).shown, ['photos.example.com', '192.168.1.5:8080']);
      expect((out(link(l: null)) as PairLinkAsk).shown, ['photos.example.com']);
      expect((out(link(p: null)) as PairLinkAsk).shown, ['192.168.1.5:8080']);
    });

    test('the scheme may arrive in capitals', () {
      expect(out('SAFENEST://connect?sn=1&c=$kCode&p=${Uri.encodeQueryComponent(kWeb)}'), isA<PairLinkAsk>());
      expect(out('  ${link()}'), isA<PairLinkAsk>());
    });

    test('a phone that is already connected is NEVER asked, whatever the link says', () {
      for (final raw in [link(), link(l: null), link(p: null), link(p: 'https://other.example.net')]) {
        final d = out(raw, signedIn: true, at: 'https://asha-home.example.in');
        expect(d, isA<PairLinkKeep>(), reason: raw);
        expect(d, isNot(isA<PairLinkAsk>()));
      }
    });

    test('it is told where it stays, and where the link wanted it', () {
      final d = out(link(l: null, p: 'https://other.example.net'), signedIn: true, at: 'https://asha-home.example.in')
          as PairLinkKeep;
      expect(d.current, 'asha-home.example.in');
      expect(d.wanted, 'other.example.net');
      expect(d.same, isFalse);
    });

    test('a link to the computer it is already on is said to be that', () {
      expect((out(link(), signedIn: true, at: kWeb) as PairLinkKeep).same, isTrue);
      expect((out(link(), signedIn: true, at: kLan) as PairLinkKeep).same, isTrue, reason: 'on home Wi-Fi right now');
      expect((out(link(), signedIn: true, at: 'HTTPS://Photos.Example.com') as PairLinkKeep).same, isTrue);
      expect((out(link(), signedIn: true, at: 'https://photos.example.com.evil.example') as PairLinkKeep).same, isFalse);
      expect((out(link(), signedIn: true, at: null) as PairLinkKeep).same, isFalse);
    });

    test('a damaged link changes nothing on a connected phone either', () {
      expect(out(link(code: 'short'), signedIn: true, at: kWeb), isA<PairLinkBroken>());
    });
  });

  group('hearing a link from the phone', () {
    const channel = MethodChannel('safenest/pair_link');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<String> heard;
    late PairLinks links;

    Future<void> fromPhone(Object? arg) => messenger.handlePlatformMessage(
        'safenest/pair_link', const StandardMethodCodec().encodeMethodCall(MethodCall('onLink', arg)), (_) {});

    void launchedWith(String? first) => messenger.setMockMethodCallHandler(
        channel, (call) async => call.method == 'initial' ? first : null);

    setUp(() {
      heard = [];
      links = PairLinks(heard.add);
    });
    tearDown(() {
      links.stop();
      messenger.setMockMethodCallHandler(channel, null);
    });

    testWidgets('the link the app was opened with is passed on once', (t) async {
      launchedWith(link());
      links.start();
      await t.pump();
      expect(heard, [link()]);
    });

    testWidgets('opened the ordinary way: nothing is heard', (t) async {
      launchedWith(null);
      links.start();
      await t.pump();
      expect(heard, isEmpty);
    });

    testWidgets('no channel at all (iPhone, an older build) is not an error', (t) async {
      links.start();
      await t.pump();
      expect(heard, isEmpty);
      expect(t.takeException(), isNull);
    });

    testWidgets('a link that arrives while the app is open is passed on', (t) async {
      launchedWith(null);
      links.start();
      await t.pump();
      await fromPhone(link());
      expect(heard, [link()]);
    });

    testWidgets('the same link twice in a moment is one link', (t) async {
      launchedWith(link());
      links.start();
      await t.pump();
      await fromPhone(link());
      expect(heard, [link()]);
      await fromPhone(link(code: 'a-different-code-of-the-right-length'));
      expect(heard, hasLength(2));
    });

    testWidgets('only the app\'s own links are passed on', (t) async {
      launchedWith('https://photos.example.com/connect#sn=1&c=$kCode');
      links.start();
      await t.pump();
      await fromPhone('content://something');
      await fromPhone(42);
      await fromPhone(null);
      expect(heard, isEmpty);
    });

    testWidgets('iPhone hands the link over as a route: it is taken, not opened as a page', (t) async {
      links.start();
      await t.pump();
      expect(await links.didPushRouteInformation(RouteInformation(uri: Uri.parse(link()))), isTrue);
      expect(heard, [link()]);
    });

    testWidgets('a route that carries only the fields is put back into a link', (t) async {
      links.start();
      await t.pump();
      final fields = 'sn=1&c=$kCode&p=${Uri.encodeQueryComponent(kWeb)}';
      expect(await links.didPushRouteInformation(RouteInformation(uri: Uri.parse('/?$fields'))), isTrue);
      expect(heard, ['safenest://connect?$fields']);
      expect(decidePairLink(heard.single, signedIn: false), isA<PairLinkAsk>());
    });

    testWidgets('an ordinary route is left to the app', (t) async {
      links.start();
      await t.pump();
      for (final r in ['/', '/home', '/?tab=2', 'https://photos.example.com/connect']) {
        expect(await links.didPushRouteInformation(RouteInformation(uri: Uri.parse(r))), isFalse, reason: r);
      }
      expect(heard, isEmpty);
    });

    testWidgets('a damaged link is still taken, so the Navigator is never asked for it', (t) async {
      links.start();
      await t.pump();
      expect(await links.didPushRouteInformation(RouteInformation(uri: Uri.parse('safenest://connect?sn=1'))), isTrue);
      expect(decidePairLink(heard.single, signedIn: false), isA<PairLinkBroken>());
    });
  });

  group('the screens', () {
    late _Net net;
    late Session session;

    setUp(() {
      net = _Net();
      session = Session(store: _Mem(), netKind: () async => NetKind.local);
    });

    Widget app(Widget first, {Brightness b = Brightness.light}) => ChangeNotifierProvider<Session>.value(
          value: session,
          child: MaterialApp(
            theme: buildTheme(const Brand(), b),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () =>
                        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => first)),
                    child: const Text('home screen'),
                  ),
                ),
              ),
            ),
          ),
        );

    /// A phone-sized window, the screen pushed over a home screen.
    Future<void> open(WidgetTester t, Widget screen, {Brightness b = Brightness.light, Size size = const Size(390, 760)}) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(screen, b: b));
      await t.tap(find.text('home screen'));
      await t.pumpAndSettle();
    }

    PairLinkAsk ask({String? l = kLan, String? p = kWeb}) =>
        decidePairLink(link(l: l, p: p), signedIn: false) as PairLinkAsk;

    Future<void> press(WidgetTester t, String label) async {
      await t.ensureVisible(find.text(label));
      await http.runWithClient(() async {
        await t.tap(find.text(label));
        await t.pumpAndSettle();
      }, net.client);
    }

    for (final b in Brightness.values) {
      testWidgets('the question: where it would connect, and nothing sent ($b)', (t) async {
        await open(t, PairLinkAskScreen(brand: const Brand(), ask: ask()), b: b);
        expect(find.text('Connect this phone?'), findsOneWidget);
        expect(find.text('A link opened SafeNest'), findsOneWidget);
        expect(find.text('IT WILL CONNECT TO'), findsOneWidget);
        expect(find.text('photos.example.com'), findsOneWidget);
        expect(find.text('Web address'), findsOneWidget);
        expect(find.text('Home Wi-Fi too'), findsOneWidget);
        expect(find.text('At home, on Wi-Fi: 192.168.1.5:8080'), findsOneWidget);
        expect(find.text('Check that it is yours'), findsOneWidget);
        expect(find.textContaining('Different? Press Not now.'), findsOneWidget);
        expect(find.text('Connect'), findsOneWidget);
        expect(find.text('Not now'), findsOneWidget);
        expect(find.text('A link can open this screen, but only you can press Connect.'), findsOneWidget);
        expect(net.paths, isEmpty, reason: 'opening the screen must not contact anything');
        expect(session.signedIn, isFalse);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('home Wi-Fi only says so', (t) async {
      await open(t, PairLinkAskScreen(brand: const Brand(), ask: ask(p: null)));
      expect(find.text('192.168.1.5:8080'), findsOneWidget);
      expect(find.text('Home Wi-Fi only'), findsOneWidget);
      expect(find.text('Web address'), findsNothing);
      expect(find.textContaining('At home, on Wi-Fi:'), findsNothing);
    });

    testWidgets('a long address is shown whole on a small phone', (t) async {
      const long = 'https://the-sharma-family-photos-and-files.a-long-subdomain.example.co.in';
      await open(t, PairLinkAskScreen(brand: const Brand(), ask: ask(p: long)), size: const Size(320, 568));
      expect(find.text('the-sharma-family-photos-and-files.a-long-subdomain.example.co.in'), findsOneWidget);
      expect(t.takeException(), isNull, reason: 'no overflow');
    });

    testWidgets('Not now leaves, and nothing was sent', (t) async {
      await open(t, PairLinkAskScreen(brand: const Brand(), ask: ask()));
      await press(t, 'Not now');
      expect(find.text('home screen'), findsOneWidget);
      expect(find.text('Connect this phone?'), findsNothing);
      expect(net.paths, isEmpty);
      expect(session.signedIn, isFalse);
    });

    testWidgets('Connect signs in with the code, once, at the address shown', (t) async {
      var told = 0;
      await open(t, PairLinkAskScreen(brand: const Brand(), ask: ask(), onSignedIn: () => told++));
      await press(t, 'Connect');
      expect(net.redeemed, hasLength(1));
      expect(net.redeemed.single, {'at': kWeb, 'code': kCode, 'device': 'Android phone'});
      expect(net.paths.where((p) => p.startsWith(kLan)), isEmpty);
      expect(session.signedIn, isTrue);
      expect(session.baseUrl, kWeb);
      expect(told, 1);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('To the SafeNest on your computer'), findsOneWidget);
      expect(find.text('CONNECTED TO'), findsOneWidget);
      expect(find.text('This phone is connected'), findsOneWidget);
      expect(find.text('No password was typed. SafeNest is ready to use.'), findsOneWidget);
      expect(find.text('Connect'), findsNothing);
      expect(find.text('Not now'), findsNothing);
      await press(t, 'Open SafeNest');
      expect(find.text('home screen'), findsOneWidget);
    });

    testWidgets('a code the computer refuses: says so, and offers the scanner, not another try', (t) async {
      net.web = _Host.refuses;
      await open(t, PairLinkAskScreen(brand: const Brand(), ask: ask()));
      await press(t, 'Connect');
      expect(find.textContaining('That code has expired.'), findsOneWidget);
      expect(find.text('Scan a new code'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      expect(find.text('Connect'), findsNothing);
      expect(net.redeemed, hasLength(1), reason: 'a refused code is not sent anywhere else');
      expect(session.signedIn, isFalse);
      await t.tap(find.text('Scan a new code'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byType(PairScanScreen), findsOneWidget);
    });

    testWidgets('the computer cannot be reached: the same code may be tried again', (t) async {
      net.web = _Host.offline;
      await open(t, PairLinkAskScreen(brand: const Brand(), ask: ask()));
      await press(t, 'Connect');
      expect(find.textContaining('Could not reach your computer'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Scan a new code'), findsNothing);
      expect(net.redeemed, isEmpty);
      net.web = _Host.safenest;
      await press(t, 'Try again');
      expect(session.signedIn, isTrue);
      expect(find.text('This phone is connected'), findsOneWidget);
    });

    for (final b in Brightness.values) {
      testWidgets('already connected: nothing was changed, and it says what was asked ($b)', (t) async {
        const keep = PairLinkKeep(current: 'asha-home.example.in', wanted: 'photos.example.net', same: false);
        await open(t, const PairLinkKeepScreen(brand: Brand(), keep: keep), b: b);
        expect(find.text('Nothing was changed'), findsOneWidget);
        expect(find.text('This phone is already connected'), findsOneWidget);
        expect(find.text('THIS PHONE STAYS CONNECTED TO'), findsOneWidget);
        expect(find.text('asha-home.example.in'), findsOneWidget);
        expect(find.text('A link asked to move it'), findsOneWidget);
        expect(find.text('It wanted this phone on photos.example.net. SafeNest did not do that.', findRichText: true),
            findsOneWidget);
        expect(find.textContaining('Sign out first in Profile, then scan the new code.', findRichText: true),
            findsOneWidget);
        expect(find.text('A link can never move a phone that is already connected.'), findsOneWidget);
        expect(find.text('Connect'), findsNothing, reason: 'there is no way to connect from this screen');
        expect(net.paths, isEmpty);
        expect(t.takeException(), isNull);
        await t.ensureVisible(find.text('OK, keep it as it is'));
        await t.tap(find.text('OK, keep it as it is'));
        await t.pumpAndSettle();
        expect(find.text('home screen'), findsOneWidget);
        expect(net.paths, isEmpty);
      });
    }

    testWidgets('already connected to that very computer: said plainly', (t) async {
      const keep = PairLinkKeep(current: 'photos.example.com', wanted: 'photos.example.com', same: true);
      await open(t, const PairLinkKeepScreen(brand: Brand(), keep: keep));
      expect(find.text('A link asked to connect it'), findsOneWidget);
      expect(find.textContaining('on that computer already'), findsOneWidget);
      expect(find.text('A link asked to move it'), findsNothing);
    });
  });

  group('what the phone is told about the link', () {
    test('Android opens the app for safenest://connect and nothing wider', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, contains('<data android:scheme="safenest" android:host="connect"/>'));
      expect(manifest, contains('android.intent.category.BROWSABLE'));
      expect(RegExp(r'android:scheme="https?"').hasMatch(manifest), isFalse,
          reason: 'the app must not claim web addresses');
      expect(manifest, isNot(contains('android:autoVerify')));
    });

    test('Android leaves the link to MainActivity, not to Flutter\'s Navigator', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, contains('<meta-data android:name="flutter_deeplinking_enabled" android:value="false"/>'));
      final activity = File('android/app/src/main/kotlin/online/raghudarshan/safenest/MainActivity.kt').readAsStringSync();
      expect(activity, contains('"safenest/pair_link"'));
      expect(activity, contains('FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY'),
          reason: 'an old link must not be replayed from Recents');
    });

    test('iPhone opens the app for the safenest scheme', () {
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(plist, contains('<key>CFBundleURLSchemes</key>'));
      expect(RegExp(r'<key>CFBundleURLSchemes</key>\s*<array>\s*<string>safenest</string>\s*</array>').hasMatch(plist),
          isTrue);
      expect(RegExp(r'<key>FlutterDeepLinkingEnabled</key>\s*<true/>').hasMatch(plist), isTrue);
    });

    test('the app starts listening before its first frame', () {
      final main = File('lib/main.dart').readAsStringSync();
      expect(main, contains('_pairLinks.start();'));
      expect(main.indexOf('_pairLinks.start();'), lessThan(main.indexOf('_session.restore()')));
      expect(main, contains('decidePairLink(raw,'));
    });

    test('the reader and the page agree on the link', () {
      // backend/app/routers/connectpage.py builds exactly this.
      final p = parsePairPayload(link());
      expect(p, isNotNull);
      expect(p!.routes, [kWeb, kLan]);
    });
  });
}
