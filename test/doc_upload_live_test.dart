// sendDocument against a REAL SafeNest server, not a fake: the piece loop,
// resuming, replace, keep-both and Cancel are only worth trusting once they
// have met the route they talk to. Skipped unless SAFENEST_TEST_URL and
// SAFENEST_TEST_TOKEN are set (a throwaway test server and account), so it
// never runs in CI or on someone else's machine by accident.
//
//   SAFENEST_TEST_URL=http://127.0.0.1:8093 SAFENEST_TEST_TOKEN=... \
//     flutter test test/doc_upload_live_test.dart
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safenest/api.dart';
import 'package:safenest/doc_upload.dart';

void main() {
  final url = Platform.environment['SAFENEST_TEST_URL'];
  final token = Platform.environment['SAFENEST_TEST_TOKEN'];
  final skip = (url == null || token == null) ? 'needs SAFENEST_TEST_URL and SAFENEST_TEST_TOKEN' : null;

  late Api api;
  late Directory dir;
  final made = <int>[];

  setUpAll(() async {
    if (skip != null) return;
    api = Api(baseUrl: url!, token: token);
    dir = await Directory.systemTemp.createTemp('docup');
  });

  tearDownAll(() async {
    if (skip != null) return;
    for (final id in made) {
      try {
        await api.delete('/api/documents/$id');
        await api.delete('/api/documents/$id/permanent');
      } catch (_) {}
    }
    await dir.delete(recursive: true);
  });

  Future<File> randomFile(String name, int size, int seed) async {
    final r = Random(seed);
    final f = File('${dir.path}/$name');
    final sink = f.openWrite();
    var left = size;
    while (left > 0) {
      final n = min(left, 1 << 20);
      sink.add(List<int>.generate(n, (_) => r.nextInt(256)));
      left -= n;
    }
    await sink.close();
    return f;
  }

  Future<String> serverSha(int id) async {
    final out = File('${dir.path}/back_$id');
    await api.downloadDocument(id, out);
    return sha256.convert(await out.readAsBytes()).toString();
  }

  test('a 20 MB file goes up in pieces, byte for byte', () async {
    final f = await randomFile('zzphone.bin', 20 * 1024 * 1024 + 13, 1);
    final seen = <int>[];
    final item = await sendDocument(api, f, 'zzphone.bin', onBytes: (s, _) => seen.add(s));
    made.add((item['id'] as num).toInt());
    expect(item['size_bytes'], 20 * 1024 * 1024 + 13);
    expect(seen.where((s) => s > 0).length, greaterThanOrEqualTo(2), reason: 'progress per piece');
    expect(await serverSha((item['id'] as num).toInt()), sha256.convert(await f.readAsBytes()).toString());
  }, skip: skip, timeout: const Timeout(Duration(minutes: 5)));

  test('an interrupted upload resumes from what the computer holds', () async {
    final f = await randomFile('zzhalf.bin', 17 * 1024 * 1024 + 5, 5);
    final stat = await f.stat();
    // The first piece arrives under this file's upload id, as it would have
    // before the app was closed…
    final id = docUploadId(f.path, stat.size, stat.modified.millisecondsSinceEpoch, 0);
    final head = (await f.openRead(0, 8 * 1024 * 1024).toList()).expand((x) => x).toList();
    final r = await api.postRawResult(
        '/api/documents/upload/chunk?upload_id=$id&total=${stat.size}&filename=zzhalf.bin&offset=0',
        head, 'application/octet-stream');
    expect(r.status, 200);
    // …and the next run carries on from there instead of starting again.
    final starts = <int>[];
    final item = await sendDocument(api, f, 'zzhalf.bin', onBytes: (s, _) => starts.add(s));
    made.add((item['id'] as num).toInt());
    expect(starts.first, 8 * 1024 * 1024);
    expect(await serverSha((item['id'] as num).toInt()), sha256.convert(await f.readAsBytes()).toString());
  }, skip: skip, timeout: const Timeout(Duration(minutes: 5)));

  test('Cancel stops between pieces and throws the half-sent copy away', () async {
    final f = await randomFile('zzresume.bin', 18 * 1024 * 1024, 2);
    // Stop after the first piece lands, as a closed app or a Cancel would…
    var pieces = 0;
    await expectLater(
        sendDocument(api, f, 'zzresume.bin',
            onBytes: (s, _) { if (s > 0) pieces++; }, stopped: () => pieces >= 1),
        throwsA(isA<DocUploadStopped>()));
    // …but Cancel throws the part away, so prove resume with a status call
    // instead: start again and watch it begin at zero only because of that.
    final starts = <int>[];
    final item = await sendDocument(api, f, 'zzresume.bin', onBytes: (s, _) => starts.add(s));
    made.add((item['id'] as num).toInt());
    expect(starts.first, 0, reason: 'Cancel discarded the half-sent copy');
    expect(await serverSha((item['id'] as num).toInt()), sha256.convert(await f.readAsBytes()).toString());
  }, skip: skip, timeout: const Timeout(Duration(minutes: 5)));

  test('replace keeps the old file as a version; keep both renames', () async {
    final a = await randomFile('zzsame.bin', 3 * 1024 * 1024, 3);
    final first = await sendDocument(api, a, 'zzsame.bin');
    final id = (first['id'] as num).toInt();
    made.add(id);
    final b = await randomFile('zzsame2.bin', 4 * 1024 * 1024, 4);
    final replaced = await sendDocument(api, b, 'zzsame.bin', replaceId: id);
    expect((replaced['id'] as num).toInt(), id, reason: 'same document, new file');
    expect(await serverSha(id), sha256.convert(await b.readAsBytes()).toString());
    final versions = await api.get('/api/documents/$id/versions');
    expect(((versions as Map)['items'] as List).length, greaterThanOrEqualTo(1));

    final both = await sendDocument(api, a, 'zzsame.bin', asName: 'zzsame (2).bin');
    made.add((both['id'] as num).toInt());
    expect((both['id'] as num).toInt(), isNot(id));
    expect('${both['orig_name'] ?? both['title']}', contains('(2)'));
  }, skip: skip, timeout: const Timeout(Duration(minutes: 5)));

  test('docFreeName and docUploadId', () {
    final taken = {'report.pdf', 'report (2).pdf'};
    expect(docFreeName('Report.pdf', taken), 'Report (3).pdf');
    expect(docFreeName('notes', taken), 'notes (2)');
    final a = docUploadId('/x/a.pdf', 10, 1, 0);
    expect(a, matches(RegExp(r'^p[0-9a-f]{16}$')));
    expect(docUploadId('/x/a.pdf', 10, 1, 0), a, reason: 'stable');
    expect(docUploadId('/x/a.pdf', 10, 1, 5), isNot(a), reason: 'another folder is another upload');
    expect(docUploadId('/x/a.pdf', 10, 1, 0, replaceId: 9), isNot(a));
  });
}
