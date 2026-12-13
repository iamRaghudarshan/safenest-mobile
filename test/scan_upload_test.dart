// Sending a scan: one PDF or separate images, into the folder it was made in —
// against a new computer (takes folder_id) and an older one (ignores it, so
// the phone moves the document itself).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:safenest/api.dart';
import 'package:safenest/scan_upload.dart';
import 'package:safenest/screens/scan_screen.dart' show scanSavedMessage;

/// One request as the fake computer saw it.
class _Req {
  _Req(this.path, this.body);
  final String path;
  final String body;

  /// A multipart form field's value, or null.
  String? field(String name) {
    final m = RegExp('name="$name"\\r\\n\\r\\n([^\\r]*)\\r\\n').firstMatch(body);
    return m?.group(1);
  }

  List<String> get fileNames =>
      [for (final m in RegExp(r'filename="([^"]*)"').allMatches(body)) m.group(1)!];
}

/// A fake computer. [honoursFolder] false is a server older than 1.97.5.
class _Computer {
  _Computer({this.honoursFolder = true});
  final bool honoursFolder;
  final reqs = <_Req>[];
  var _next = 100;

  http.Client client() => MockClient((r) async {
        final body = utf8.decode(r.bodyBytes, allowMalformed: true);
        reqs.add(_Req(r.url.path, body));
        if (r.url.path == '/api/documents/move') {
          return http.Response(jsonEncode({'moved': 1}), 200);
        }
        final f = _Req(r.url.path, body).field('folder_id');
        final item = {
          'id': _next++,
          'folder_id': honoursFolder && f != null ? int.parse(f) : null,
        };
        return http.Response(jsonEncode({'item': item}), 200);
      });

  List<_Req> at(String path) => reqs.where((r) => r.path == path).toList();
}

final _pages = [
  for (var i = 1; i <= 3; i++) (name: 'page$i.jpg', bytes: List<int>.filled(10, i)),
];

Future<List<int>> _send(_Computer c,
        {int folder = 0, ScanFormat format = ScanFormat.pdf, int pages = 3}) =>
    http.runWithClient(
        () => uploadScan(Api(baseUrl: 'https://pc.example', token: 't'),
            pages: _pages.take(pages).toList(),
            form: {'title': 'Rent agreement', 'category': 'other'},
            folderId: folder,
            format: format),
        c.client);

void main() {
  group('as one PDF', () {
    test('goes to /scan with every page, in order, and the folder', () async {
      final c = _Computer();
      final ids = await _send(c, folder: 7);
      expect(ids, [100]);
      final scan = c.at('/api/documents/scan').single;
      expect(scan.fileNames, ['page1.jpg', 'page2.jpg', 'page3.jpg']);
      expect(scan.field('folder_id'), '7');
      expect(scan.field('title'), 'Rent agreement');
      expect(c.at('/api/documents/move'), isEmpty, reason: 'already filed by the computer');
    });

    test('an older computer that ignores the folder: the phone moves it there', () async {
      final c = _Computer(honoursFolder: false);
      await _send(c, folder: 7);
      final move = c.at('/api/documents/move').single;
      expect(jsonDecode(move.body), {'ids': [100], 'folder_id': 7});
    });

    test('the top level sends no folder and moves nothing', () async {
      final c = _Computer(honoursFolder: false);
      await _send(c);
      expect(c.at('/api/documents/scan').single.field('folder_id'), isNull);
      expect(c.at('/api/documents/move'), isEmpty);
    });
  });

  group('as separate images', () {
    test('one upload per page, titled and named by page, into the folder', () async {
      final c = _Computer();
      final ids = await _send(c, folder: 7, format: ScanFormat.images);
      expect(ids, [100, 101, 102]);
      final ups = c.at('/api/documents');
      expect(ups, hasLength(3));
      expect(c.at('/api/documents/scan'), isEmpty);
      expect([for (final u in ups) u.field('title')],
          ['Rent agreement – page 1', 'Rent agreement – page 2', 'Rent agreement – page 3']);
      expect([for (final u in ups) u.fileNames.single],
          ['Rent agreement - page 1.jpg', 'Rent agreement - page 2.jpg', 'Rent agreement - page 3.jpg']);
      expect(ups.every((u) => u.field('folder_id') == '7'), isTrue);
      expect(c.at('/api/documents/move'), isEmpty);
    });

    test('an older computer: all pages are moved in ONE request', () async {
      final c = _Computer(honoursFolder: false);
      await _send(c, folder: 7, format: ScanFormat.images);
      final move = c.at('/api/documents/move').single;
      expect(jsonDecode(move.body), {'ids': [100, 101, 102], 'folder_id': 7});
    });

    test('a single page keeps the plain title', () async {
      final c = _Computer();
      await _send(c, format: ScanFormat.images, pages: 1);
      final up = c.at('/api/documents').single;
      expect(up.field('title'), 'Rent agreement');
      expect(up.fileNames.single, 'Rent agreement.jpg');
    });
  });

  test('the clean-up request reaches the computer on both routes', () async {
    for (final format in ScanFormat.values) {
      final c = _Computer();
      await http.runWithClient(
          () => uploadScan(Api(baseUrl: 'https://pc.example', token: 't'),
              pages: _pages, form: {'title': 'x', 'enhance': '1'}, format: format),
          c.client);
      final sent = c.reqs.where((r) => r.path != '/api/documents/move');
      expect(sent, isNotEmpty);
      expect(sent.every((r) => r.field('enhance') == '1'), isTrue, reason: '$format');
    }
  });

  test('a refusal is an ApiError the screen can show', () async {
    final refuse = MockClient((_) async => http.Response(jsonEncode({'detail': 'Folder not found'}), 404));
    await expectLater(
        http.runWithClient(
            () => uploadScan(Api(baseUrl: 'https://pc.example', token: 't'),
                pages: _pages, form: {'title': 'x'}, folderId: 9),
            () => refuse),
        throwsA(isA<ApiError>().having((e) => e.status, 'status', 404)));
  });

  group('a scan kept on the phone', () {
    test('remembers the folder and the format for Sync', () {
      final s = splitScanFields({
        'title': 'Bill',
        'category': 'other',
        kScanFolderField: '7',
        kScanFormatField: 'images',
      });
      expect(s.folderId, 7);
      expect(s.format, ScanFormat.images);
      expect(s.form, {'title': 'Bill', 'category': 'other'});
    });

    test('one queued by an older build is a PDF at the top level', () {
      final s = splitScanFields({'title': 'Old', 'notes': ''});
      expect(s.folderId, 0);
      expect(s.format, ScanFormat.pdf);
      expect(s.form, {'title': 'Old', 'notes': ''});
    });
  });

  test('page file names survive any title', () {
    expect(imagePageFileName('A/B: "C"?', 0, 2), 'A B C - page 1.jpg');
    expect(imagePageFileName('   ', 0, 1), 'Scan.jpg');
    expect(imagePageTitle('Passport', 1, 2), 'Passport – page 2');
  });

  test('the saved message says what was made and where', () {
    expect(
        scanSavedMessage(pages: 3, format: ScanFormat.pdf, folderName: 'Bills', queued: false),
        'Saved a 3-page PDF in Bills');
    expect(
        scanSavedMessage(pages: 2, format: ScanFormat.images, folderName: 'My files', queued: false),
        'Saved 2 images in My files');
    expect(
        scanSavedMessage(pages: 1, format: ScanFormat.images, folderName: 'Bills', queued: true),
        'Saved on this phone — 1 image for Bills, sent on the next Sync');
  });
}
