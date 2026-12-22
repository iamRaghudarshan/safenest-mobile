// Connect my phone, end to end: the phone's real sign-in code against a real
// SafeNest server. Skipped unless a test server is running.
//
// The unit tests on each side (pair_sign_in_test.dart here, test_pairing.py on
// the server) each assume what the other sends. This proves they agree: the
// body the phone posts, the session the server returns, the "connected" state
// the computer's window waits for, and that a used code is refused.
//
// Run (from finmate-react/backend, then here):
//   venv/Scripts/python.exe tools/pair_test_server.py <token-file>
//   SAFENEST_E2E_URL=http://127.0.0.1:8198 SAFENEST_E2E_TOKEN_FILE=<token-file> \
//     flutter test test/pair_live_server_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:safenest/api.dart';
import 'package:safenest/connect_route.dart';
import 'package:safenest/pairing.dart';
import 'package:safenest/session.dart';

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

void main() {
  final url = Platform.environment['SAFENEST_E2E_URL'] ?? '';
  final tokenFile = Platform.environment['SAFENEST_E2E_TOKEN_FILE'] ?? '';
  final skip = url.isEmpty || tokenFile.isEmpty
      ? 'no test server (see the comment at the top of this file)'
      : null;

  TestWidgetsFlutterBinding.ensureInitialized();
  // flutter_test answers every real HTTP request with a 400; this test is the
  // one that must reach a real server.
  setUpAll(() => HttpOverrides.global = null);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late String owner;
  Future<Map<String, dynamic>> computer(String path, [Map<String, Object?>? body]) async {
    final r = await http.post(Uri.parse('$url$path'),
        headers: {'Authorization': 'Bearer $owner', 'Content-Type': 'application/json'},
        body: jsonEncode(body ?? {}));
    expect(r.statusCode, 200, reason: '$path: ${r.body}');
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  test('scan, sign in, the computer sees it, and the code is spent', () async {
    owner = File(tokenFile).readAsStringSync().trim();

    // The computer's Connect my phone window asks for a code.
    final made = await computer('/api/auth/pair');
    final code = made['code'] as String;
    expect(made['expires_in'], 120);

    // What the QR code holds, read the way the phone reads it.
    final qr = jsonEncode({'sn': 1, 'c': code, 'l': 'http://192.168.0.170:8080'});
    final parsed = parsePairPayload(qr)!;
    expect(parsed.code, code);

    // The phone signs in. The test server is on loopback, which a real QR
    // code never carries, so the route is given directly.
    final s = Session(store: _Mem(), netKind: () async => NetKind.local);
    expect((await computer('/api/auth/pair/status', {'id': made['id']}))['state'], 'waiting');
    await s.signInWithPairCode(PairPayload(code: code, lan: url), device: 'Android phone');
    expect(s.signedIn, isTrue);
    expect(s.baseUrl, url);
    expect(s.user?['email'], 'owner@example.com');

    // The phone's session works on its own.
    final me = await s.api.get('/api/auth/me');
    expect((me as Map)['user']['email'], 'owner@example.com');

    // The computer's window turns green, naming the phone.
    final st = await computer('/api/auth/pair/status', {'id': made['id']});
    expect(st['state'], 'connected');
    expect(st['device'], 'Android phone');

    // The same code a second time is refused, with the sentence the phone shows.
    final again = Session(store: _Mem(), netKind: () async => NetKind.local);
    await expectLater(
      again.signInWithPairCode(PairPayload(code: code, lan: url)),
      throwsA(isA<ApiError>()
          .having((e) => e.status, 'status', 401)
          .having((e) => e.message, 'message', contains('expired'))),
    );
    expect(again.signedIn, isFalse);
  }, skip: skip);

  test('a code nobody made is refused', () async {
    final s = Session(store: _Mem(), netKind: () async => NetKind.local);
    await expectLater(
      s.signInWithPairCode(PairPayload(code: 'A' * 32, lan: url)),
      throwsA(isA<ApiError>().having((e) => e.status, 'status', 401)),
    );
  }, skip: skip);
}
