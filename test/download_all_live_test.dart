// "Download all" for Files and Photos, and the disk paths, against a REAL
// SafeNest server. Read-only. Skipped unless SAFENEST_TEST_URL and
// SAFENEST_TEST_TOKEN are set.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:safenest/api.dart';

void main() {
  final url = Platform.environment['SAFENEST_TEST_URL'];
  final token = Platform.environment['SAFENEST_TEST_TOKEN'];
  final skip = (url == null || token == null) ? 'needs SAFENEST_TEST_URL and SAFENEST_TEST_TOKEN' : null;
  late Api api;
  late Directory dir;

  setUpAll(() async {
    if (skip != null) return;
    api = Api(baseUrl: url!, token: token);
    dir = await Directory.systemTemp.createTemp('dlall');
  });
  tearDownAll(() async {
    if (skip == null) await dir.delete(recursive: true);
  });

  /// Entry count from the zip's end-of-central-directory record (the last
  /// 22 bytes when there is no comment), which also proves the zip finished.
  int entries(File f) {
    final b = f.readAsBytesSync();
    final e = b.length - 22;
    expect([b[e], b[e + 1], b[e + 2], b[e + 3]], [0x50, 0x4b, 0x05, 0x06], reason: 'zip is complete');
    return b[e + 10] | (b[e + 11] << 8);
  }

  test('every file, as one zip', () async {
    final f = File('${dir.path}/files.zip');
    var ticks = 0;
    await api.downloadZip({'folder_id': 0}, f, onProgress: (_, _) => ticks++);
    final listed = await api.get('/api/documents?folder=all');
    expect(entries(f), greaterThan(0));
    expect(ticks, greaterThan(0));
    // ignore: avoid_print
    print('files zip: ${entries(f)} files, ${f.lengthSync()} bytes (list says ${(listed as Map)['total']})');
  }, skip: skip);

  test('every photo, as one zip', () async {
    final f = File('${dir.path}/photos.zip');
    await api.downloadPhotosZip(const {}, f);
    // ignore: avoid_print
    print('photos zip: ${entries(f)} items, ${f.lengthSync()} bytes');
    expect(entries(f), greaterThan(0));
  }, skip: skip);

  test('where things are on the computer', () async {
    final p = await api.get('/api/documents/disk-path') as Map;
    expect('${p['files']}', contains('documents'));
    expect('${p['photos']}', contains('gallery'));
  }, skip: skip);
}
