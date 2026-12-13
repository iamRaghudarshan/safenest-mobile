/// Sending a scan to the computer: as one PDF or as separate images, into the
/// folder it was made in.
///
/// ONE PLACE FOR BOTH ROUTES. A scan is sent either straight from the scan
/// screen or later by Sync from the phone's queue; if each route assembled the
/// request itself, the second one would be the one that forgot the folder.
///
/// WORKS WITH AN OLDER COMPUTER. The server takes `folder_id` on /scan and on
/// a plain upload from 1.97.5; an older one ignores the field and files the
/// document at the top level. So the answer is checked, and anything not where
/// it was asked to go is moved there with /api/documents/move, which every
/// version has. Separate images go through the plain upload endpoint, one per
/// page, which every version also has.
library;

import 'api.dart';

/// How the pages are saved.
enum ScanFormat {
  /// One multi-page PDF, every page A4 (made on the computer).
  pdf,

  /// One image document per page.
  images,
}

const kScanFolderField = 'folder_id';
const kScanFormatField = 'save_as';

String scanFormatName(ScanFormat f) => f == ScanFormat.images ? 'images' : 'pdf';

ScanFormat scanFormatOf(String? s) => s == 'images' ? ScanFormat.images : ScanFormat.pdf;

/// The title of page [i] (0-based) of [n] when saved as separate images.
String imagePageTitle(String title, int i, int n) => n <= 1 ? title : '$title – page ${i + 1}';

/// A file name made from the title, for the separate-images route.
String imagePageFileName(String title, int i, int n) {
  final base = title
      .replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final safe = base.isEmpty ? 'Scan' : base;
  return n <= 1 ? '$safe.jpg' : '$safe - page ${i + 1}.jpg';
}

/// Splits a queued scan's stored fields into what the server's form takes and
/// the two routing choices. A scan queued by an older build has neither, and
/// means what it always meant: one PDF at the top level.
({Map<String, String> form, int folderId, ScanFormat format}) splitScanFields(
    Map<String, Object?> stored) {
  final form = <String, String>{};
  var folder = 0;
  var format = ScanFormat.pdf;
  stored.forEach((k, v) {
    if (k == kScanFolderField) {
      folder = int.tryParse('${v ?? ''}') ?? 0;
    } else if (k == kScanFormatField) {
      format = scanFormatOf('${v ?? ''}');
    } else if (v != null) {
      form[k] = '$v';
    }
  });
  return (form: form, folderId: folder, format: format);
}

/// Sends [pages] (JPEG bytes, in order) and returns the new documents' ids.
///
/// [form] is title / category / notes / expiry_date. Throws [ApiError] as the
/// underlying calls do; the caller decides whether that means "queue it".
Future<List<int>> uploadScan(
  Api api, {
  required List<({String name, List<int> bytes})> pages,
  required Map<String, String> form,
  int folderId = 0,
  ScanFormat format = ScanFormat.pdf,
}) async {
  if (pages.isEmpty) return const [];
  final withFolder = {...form, if (folderId != 0) kScanFolderField: '$folderId'};
  final made = <Map>[];
  if (format == ScanFormat.pdf) {
    final r = await api.postMultipartFiles(
      '/api/documents/scan',
      fileField: 'files',
      files: pages,
      fields: withFolder,
    );
    final item = r is Map ? r['item'] : null;
    if (item is Map) made.add(item);
  } else {
    final title = (form['title'] ?? '').trim();
    for (var i = 0; i < pages.length; i++) {
      final r = await api.postMultipartJson(
        '/api/documents',
        fileField: 'file',
        filename: imagePageFileName(title, i, pages.length),
        bytes: pages[i].bytes,
        fields: {...withFolder, 'title': imagePageTitle(title, i, pages.length)},
      );
      final item = r is Map ? r['item'] : null;
      if (item is Map) made.add(item);
    }
  }
  final ids = [
    for (final m in made)
      if (m['id'] is num) (m['id'] as num).toInt(),
  ];
  if (folderId != 0) {
    final stray = [
      for (final m in made)
        if (m['id'] is num && (m['folder_id'] as num?)?.toInt() != folderId) (m['id'] as num).toInt(),
    ];
    if (stray.isNotEmpty) {
      await api.post('/api/documents/move', {'ids': stray, 'folder_id': folderId});
    }
  }
  return ids;
}
