// App-wide error handling (error_report.dart).
//
// Pins what a person would notice: a widget that fails to build shows a calm
// card rather than Flutter's grey box, an error nobody caught reaches the
// computer's errors.log, the same error is not sent over and over, and a
// server failure shows the server's own sentence (with its reference).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:safenest/api.dart';
import 'package:safenest/error_report.dart';

/// flutter_test answers every real HTTP request with 400; these tests talk to
/// a real local server, so they opt back in to real sockets.
class _RealHttp extends HttpOverrides {}

Future<T> _real<T>(Future<T> Function() body) =>
    HttpOverrides.runWithHttpOverrides(body, _RealHttp());

void main() {
  testWidgets('a widget that fails to build shows the calm card', (tester) async {
    // What ErrorReport.install() puts in place of Flutter's grey box.
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: friendlyErrorWidget(
                FlutterErrorDetails(exception: StateError('bad row'))))));
    expect(find.text('This part could not be shown'), findsOneWidget);
    expect(find.textContaining('bad row'), findsOneWidget,
        reason: 'debug builds show the detail');
  });

  test('an uncaught error reaches the computer, once a minute at most', () => _real(() async {
    PackageInfo.setMockInitialValues(
        appName: 'SafeNest', packageName: 'x', version: '1.98.3',
        buildNumber: '254', buildSignature: '');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final got = <List<dynamic>>[];
    server.listen((req) async {
      if (req.uri.path == '/api/system/client-error') {
        got.add(jsonDecode(await utf8.decoder.bind(req).join()) as List<dynamic>);
      }
      req.response.statusCode = 200;
      await req.response.close();
    });
    addTearDown(() => server.close(force: true));
    ErrorReport.baseUrl = () => 'http://127.0.0.1:${server.port}';

    await ErrorReport.send('uncaught', StateError('zz test'), StackTrace.current);
    await ErrorReport.send('uncaught', StateError('zz test'), StackTrace.current);
    expect(got, hasLength(1), reason: 'the same error twice in a minute is sent once');
    final e = got.single.single as Map;
    expect(e['source'], 'phone');
    expect(e['where'], 'uncaught');
    expect(e['message'], contains('zz test'));
    expect(e['version'], '1.98.3 (254)');
  }));

  test('no computer yet: nothing is sent and nothing throws', () async {
    ErrorReport.baseUrl = () => null;
    await ErrorReport.send('uncaught', StateError('before sign-in'));
  });

  test('a server failure shows the server\'s own sentence', () => _real(() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      req.response.statusCode = 500;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({
        'detail': 'Something went wrong on the computer running the app. '
            'Please try again. If it keeps happening, quote reference ab12cd34.',
      }));
      await req.response.close();
    });
    addTearDown(() => server.close(force: true));
    final api = Api(baseUrl: 'http://127.0.0.1:${server.port}');
    await expectLater(
        api.get('/api/anything'),
        throwsA(isA<ApiError>().having(
            (e) => e.message, 'message', contains('quote reference ab12cd34'))));
  }));
}
