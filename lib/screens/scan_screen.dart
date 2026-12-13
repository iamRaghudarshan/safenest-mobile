/// Photograph a document and file it — the thing a phone is genuinely better at.
///
/// WHY THE PLATFORM'S OWN SCANNER AND NOT OUR OWN
/// The web app carries a 642-line scanner: live camera, real-time page
/// detection, auto-capture, perspective correction, per-page filters. It has to,
/// because a browser is given a camera stream and nothing else.
///
/// A phone is not in that position. iOS has VisionKit — the scanner Apple Notes
/// uses — and Android has ML Kit's. Both do edge detection, auto-capture,
/// perspective correction, multi-page and colour/greyscale filters, natively,
/// better than a port of the web implementation would, and with none of the
/// code. Reimplementing that in Dart would be building a worse copy of
/// something already on the device.
///
/// THE SERVER ALREADY EXPECTED THIS. `POST /api/documents/scan` takes
/// `files: list[UploadFile]` — one already-enhanced JPEG per page, in order —
/// and assembles them into ONE multi-page PDF, up to 30 pages. (It was 25 MB
/// too; that cap is gone — settings.document_max_mb, 0 by default, because a
/// ceiling this app invents is one the owner cannot argue with.) Its
/// docstring says "the client sends already-enhanced JPEGs", which is precisely
/// what a native scanner hands back. Nothing on the phone had ever called it.
///
/// ORDER MATTERS: the order of the list is the page order of the PDF, which is
/// why pages can be reordered and removed before saving and why that is not a
/// nicety.
///
/// WHERE IT GOES AND IN WHAT FORM (13 Dec 2026). A scan started inside a
/// folder is filed in that folder ([folderId]); it used to land at the top
/// level whatever folder was open. It can be saved as one PDF — every page A4,
/// made on the computer — or as one image per page. Pages can come from the
/// camera or from the phone's gallery. Sending is scan_upload.dart, shared
/// with Sync so a scan kept on the phone lands in the same place later.
library;

import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../api.dart';
import '../scan_upload.dart';
import '../offline/store.dart';
import '../masters.dart';
import '../dates.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/brand_button.dart';
import '../widgets/sn_menu.dart';
import '../widgets/sn_pickers.dart';

class ScanScreen extends StatefulWidget {
  const ScanScreen({
    super.key,
    this.initialPages,
    this.folderId = 0,
    this.folderName = '',
    this.fromGallery = false,
  });

  /// For tests — page image paths, so the screen can be laid out without a
  /// camera.
  final List<String>? initialPages;

  /// The folder the scan was started in; 0 is the top level ("My files").
  final int folderId;
  final String folderName;

  /// Open the phone's gallery first instead of the camera.
  final bool fromGallery;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _title = TextEditingController();
  final _notes = TextEditingController();
  List<String> _pages = [];
  String _category = 'other';
  DateTime? _expiry;
  ScanFormat _format = ScanFormat.pdf;

  /// Clean the pages up on the computer: even white paper, no shadows or
  /// colour cast, black text (documents.py enhance_page). On by default --
  /// it is what makes a phone photo read like a scan.
  bool _enhance = true;
  bool _busy = false;
  String? _error;

  List<MasterItem> _categories = const [];

  @override
  void initState() {
    super.initState();
    _pages = widget.initialPages ?? [];
    _loadCategories();
    // Straight into the camera on open. Somebody who tapped "Scan" has already
    // decided; making them tap a second button to start is a step with nothing
    // in it.
    if (widget.initialPages == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scan(gallery: widget.fromGallery));
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _loadCategories() async {
    try {
      final l =
          await context.read<Session>().masters.load('document_category');
      if (mounted) setState(() => _categories = l);
    } catch (_) {
      // The picker falls back to "Other"; a lookup failing must not stop
      // somebody filing a document.
    }
  }

  Future<void> _scan({bool gallery = false}) async {
    setState(() => _error = null);
    try {
      final got = await CunningDocumentScanner.getPictures(
        // The server refuses more than 30 and says so; stopping at the same
        // number means nobody scans 40 pages and is told afterwards.
        noOfPages: 30 - _pages.length,
        // Gallery photos go through the same scanner: on Android the page is
        // still found, straightened and cleaned up before it comes back.
        scannerSource: gallery ? ScannerSource.gallery : ScannerSource.camera,
        // The full ML Kit scanner: auto-capture, edge finding, straightening,
        // shadow and finger removal, and its own filters.
        androidScannerMode: AndroidScannerMode.full,
        // JPEG at 92%: indistinguishable from the PNG the plugin defaults to,
        // a fraction of the size to send, and really the type it is named as.
        iosScannerOptions: const IosScannerOptions(
          imageFormat: IosImageFormat.jpg,
          jpgCompressionQuality: 0.92,
        ),
      );
      if (got == null || got.isEmpty) {
        // Cancelled. If there is nothing at all, leave — an empty scan screen
        // with no pages is a dead end.
        if (mounted && _pages.isEmpty) Navigator.of(context).pop();
        return;
      }
      if (mounted) setState(() => _pages = [..._pages, ...got]);
    } on CunningDocumentScannerException catch (e) {
      if (mounted) {
        setState(() => _error = e.message.contains('permission')
            ? (gallery
                ? 'SafeNest has not been allowed to see your photos. '
                    'Settings → Privacy → Photos → SafeNest.'
                : 'SafeNest has not been allowed to use the camera. '
                    'Settings → Privacy → Camera → SafeNest.')
            : 'The scanner could not start.');
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'The scanner could not start.');
    }
  }


  /// "Add pages": the camera or the gallery.
  Future<void> _addPages() => showSnMenu<void>(
        context,
        title: 'Add pages',
        subtitle: '${30 - _pages.length} more can be added',
        items: [
          SnMenuItem(
            label: 'Scan with the camera',
            icon: Icons.photo_camera_outlined,
            onTap: () => _scan(),
          ),
          SnMenuItem(
            label: 'Choose from gallery',
            icon: Icons.photo_library_outlined,
            hint: 'Photos already on this phone',
            onTap: () => _scan(gallery: true),
          ),
        ],
      );

  /// Hold a scan on this phone until it can be sent.
  ///
  /// WRITTEN TO DISK, not kept in memory. The scanner hands back bytes, and
  /// memory does not survive the app closing -- which is exactly what happens
  /// between scanning something on the way out and syncing it that evening.
  /// These files are the only copy until the upload is confirmed, so nothing
  /// here deletes them; the sync does, and only afterwards.
  Future<void> _queue(OfflineStore store,
      List<({List<int> bytes, String name})> files,
      Map<String, String> fields) async {
    final dir = Directory(p.join(
        (await getApplicationDocumentsDirectory()).path,
        'pending_scans',
        DateTime.now().millisecondsSinceEpoch.toString()));
    await dir.create(recursive: true);
    final paths = <String>[];
    for (var i = 0; i < files.length; i++) {
      final f = File(p.join(dir.path, '${i + 1}_${files[i].name}'));
      await f.writeAsBytes(files[i].bytes);
      paths.add(f.path);
    }
    await store.enqueueFiles(
      module: 'documents',
      paths: paths,
      fields: fields,
    );
  }

  /// Where the owner asked this document to go.
  ///
  /// A CHOICE, not a fallback. The app used to decide for them — try the
  /// computer, keep it here if that failed — which is right when nobody is
  /// looking but wrong when somebody is: a person about to leave the house
  /// knows perfectly well that they want this held on the phone, and should
  /// not have to wait for a timeout to get that.
  Future<void> _save({required bool toComputer}) async {
    if (_pages.isEmpty) return;
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Give it a name so you can find it later.');
      return;
    }
    final session = context.read<Session>();
    final store = context.read<OfflineStore>();
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final files = <({String name, List<int> bytes})>[];
      for (var i = 0; i < _pages.length; i++) {
        final f = File(_pages[i]);
        if (!await f.exists()) continue;
        files.add((name: 'page${i + 1}.jpg', bytes: await f.readAsBytes()));
      }
      if (!mounted) return;
      if (files.isEmpty) {
        setState(() {
          _error = 'The scanned pages could not be read back.';
          _busy = false;
        });
        return;
      }

      final form = {
        'title': title,
        'category': _category,
        if (_enhance) 'enhance': '1',
        'notes': _notes.text.trim(),
        if (_expiry != null)
          'expiry_date':
              '${_expiry!.year}-${_expiry!.month.toString().padLeft(2, '0')}'
                  '-${_expiry!.day.toString().padLeft(2, '0')}',
      };
      // Kept with a queued scan so Sync sends it the same way, to the same
      // folder (scan_upload.splitScanFields).
      final queuedFields = {
        ...form,
        if (widget.folderId != 0) kScanFolderField: '${widget.folderId}',
        kScanFormatField: scanFormatName(_format),
      };

      var queued = false;
      try {
        if (!toComputer) {
          // Asked for the phone. Do not touch the network at all -- reaching
          // for it first and failing over would make "keep it here" mean
          // "try there, then here", which is a different promise.
          throw const _KeepHere();
        }
        await uploadScan(session.api,
            pages: files, form: form, folderId: widget.folderId, format: _format);
      } on _KeepHere {
        await _queue(store, files, queuedFields);
        queued = true;
      } on ApiError catch (e) {
        // A REFUSAL IS NOT AN OUTAGE -- the same rule the record modules use.
        // The computer answering "no" is something the owner can act on now,
        // and queueing it would hide that behind a sync destined to fail the
        // same way. Only a failure to REACH it is held here.
        if (e.status > 0) rethrow;
        // Could not REACH it, and they wanted the computer. Hold it rather
        // than lose it, and say which happened.
        await _queue(store, files, queuedFields);
        queued = true;
      }

      navigator.pop(true);
      messenger.showSnackBar(SnackBar(
          content: Text(scanSavedMessage(
              pages: files.length,
              format: _format,
              folderName: _whereName,
              queued: queued)),
          duration: Duration(seconds: queued ? 4 : 2)));
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _busy = false;
      });
    }
  }

  String get _whereName =>
      widget.folderId == 0 || widget.folderName.isEmpty ? 'My files' : widget.folderName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tint = kModuleColours['documents']!;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan a document'),
        actions: [
          if (_pages.isNotEmpty && _pages.length < 30)
            TextButton.icon(
              key: const ValueKey('scan-add-pages'),
              onPressed: _busy ? null : _addPages,
              icon: const Icon(Icons.add_a_photo_outlined, size: 18),
              label: const Text('Add pages'),
            ),
        ],
      ),
      body: _pages.isEmpty
          ? _Waiting(
              error: _error,
              gallery: widget.fromGallery,
              onRetry: () => _scan(gallery: widget.fromGallery),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
              children: [
                _SaveInto(name: _whereName, topLevel: widget.folderId == 0),
                const SizedBox(height: 14),
                Text(
                    '${_pages.length} '
                    '${_pages.length == 1 ? "page" : "pages"} — '
                    '${_format == ScanFormat.pdf ? "saved as one PDF" : (_pages.length == 1 ? "saved as an image" : "saved as ${_pages.length} images")}',
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(
                    _format == ScanFormat.pdf
                        ? 'Drag to reorder. The order here is the order in the file.'
                        : 'Drag to reorder. Each page is saved as its own image.',
                    style: theme.textTheme.bodySmall),
                const SizedBox(height: 12),

                // Reorderable, because the page order IS the document. A
                // passport photographed back-page-first is not the same
                // document, and re-scanning to fix it would be absurd.
                SizedBox(
                  height: 190,
                  child: ReorderableListView.builder(
                    scrollDirection: Axis.horizontal,
                    buildDefaultDragHandles: false,
                    itemCount: _pages.length,
                    // onReorderItem, not onReorder: it already adjusts the
                    // new index for the removed item, so the usual
                    // `if (to > from) to -= 1` fudge is not only unnecessary
                    // here, it would be an off-by-one.
                    onReorderItem: (from, to) => setState(
                        () => _pages.insert(to, _pages.removeAt(from))),
                    itemBuilder: (ctx, i) => ReorderableDragStartListener(
                      key: ValueKey(_pages[i]),
                      index: i,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: _Page(
                          path: _pages[i],
                          number: i + 1,
                          onRemove: _busy
                              ? null
                              : () => setState(() => _pages.removeAt(i)),
                        ),
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 16),
                Text('Save as', style: theme.textTheme.bodySmall),
                const SizedBox(height: 8),
                _FormatChoice(
                  value: _format,
                  pages: _pages.length,
                  onChanged: _busy ? null : (f) => setState(() => _format = f),
                ),
                const SizedBox(height: 10),
                _EnhanceRow(
                  value: _enhance,
                  onChanged: _busy ? null : (v) => setState(() => _enhance = v),
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: _title,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'What is it?',
                    hintText: 'e.g. Passport, Rent agreement',
                  ),
                ),
                const SizedBox(height: 14),
                Text('Category', style: theme.textTheme.bodySmall),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final m in _categories) _chip(m.key, m.label, m.emoji, tint),
                  if (_categories.isEmpty) _chip('other', 'Other', null, tint),
                ]),
                const SizedBox(height: 16),
                // Optional, and the one field worth offering here: an expiry is
                // what turns a filed passport into something the app can warn
                // about before it lapses.
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(13),
                      side: BorderSide(color: theme.dividerColor)),
                  title: const Text('Expires (optional)',
                      style: TextStyle(fontSize: 14)),
                  subtitle: Text(_expiry == null
                      ? 'Set one and SafeNest reminds you before it lapses'
                      // Was "8/8/2026" — unpadded, and the only place in the
                      // app using slashes.
                      : fmtDate(_expiry)),
                  trailing: const Icon(Icons.event_outlined, size: 18),
                  onTap: () async {
                    final now = DateTime.now();
                    final d = await showSnDatePicker(
                      context,
                      initial: _expiry ?? now,
                      first: DateTime(now.year - 30),
                      last: DateTime(now.year + 50),
                    );
                    if (d != null) setState(() => _expiry = d);
                  },
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _notes,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: 'Notes'),
                ),

                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!,
                      style: TextStyle(color: theme.colorScheme.error)),
                ],
                const SizedBox(height: 18),
                // TWO DESTINATIONS, BOTH OFFERED. The app used to decide by
                // trying the computer and falling back, which is right when
                // nobody is watching and wrong when somebody is: a person
                // about to leave the house knows they want this held on the
                // phone, and should not wait out a timeout to get it.
                BrandButton(
                  label: 'Save to my computer',
                  icon: Icons.save_outlined,
                  block: true,
                  busy: _busy,
                  onPressed: _busy ? null : () => _save(toComputer: true),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _save(toComputer: false),
                  icon: const Icon(Icons.phone_iphone, size: 18),
                  label: const Text('Keep on this phone'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                    'Saved to your computer, the text is read off it so you can '
                    'search by what it says. Kept on this phone, it waits here '
                    'and goes on the next sync.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall),
              ],
            ),
    );
  }

  Widget _chip(String key, String label, String? emoji, Color tint) {
    final on = _category == key;
    final theme = Theme.of(context);
    return Material(
      color: on ? tint : theme.scaffoldBackgroundColor,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () => setState(() => _category = key),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
                color: on ? tint : theme.colorScheme.outlineVariant, width: 1.5),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (emoji != null) ...[
              Text(emoji, style: const TextStyle(fontSize: 13)),
              const SizedBox(width: 6),
            ],
            Text(label,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color:
                        on ? Colors.white : theme.colorScheme.onSurfaceVariant)),
          ]),
        ),
      ),
    );
  }
}

class _Page extends StatelessWidget {
  const _Page({required this.path, required this.number, this.onRemove});
  final String path;
  final int number;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      Container(
        width: 130,
        height: 180,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: Image.file(File(path),
            fit: BoxFit.cover,
            // A full camera page is ~12 MP; this tile is 130 dp wide.
            cacheWidth: 400,
            errorBuilder: (_, _, _) => ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: const Center(child: Icon(Icons.description_outlined)))),
      ),
      Positioned(
        left: 6,
        top: 6,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text('$number',
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w800)),
        ),
      ),
      if (onRemove != null)
        Positioned(
          right: 4,
          top: 4,
          child: GestureDetector(
            onTap: onRemove,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.6),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.close, size: 15, color: Colors.white),
            ),
          ),
        ),
    ]);
  }
}

class _Waiting extends StatelessWidget {
  const _Waiting({required this.error, required this.onRetry, this.gallery = false});
  final String? error;
  final VoidCallback onRetry;
  final bool gallery;

  @override
  Widget build(BuildContext context) => ListView(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 48, 22, 20),
          child: Column(children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: kModuleColours['documents'],
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: kModuleColours['documents']!.withValues(alpha: 0.38),
                    blurRadius: 28,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: const Icon(Icons.document_scanner_outlined,
                  size: 34, color: Colors.white),
            ),
            const SizedBox(height: 18),
            Text(error ?? (gallery ? 'Opening your photos…' : 'Opening the camera…'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: Text(
                  gallery
                      ? 'Pick the photos of your document — you can add more '
                          'pages before saving.'
                      : 'Hold the page in the frame — the edges are found for you, and '
                          'you can add more pages before saving.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 13.5,
                      height: 1.55,
                      color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ),
            if (!gallery) ...[
              const SizedBox(height: 18),
              const _CaptureTip(),
            ],
            if (error != null) ...[
              const SizedBox(height: 20),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 190),
                child: BrandButton(label: 'Try again', onPressed: onRetry),
              ),
            ],
          ]),
        )
      ]);
}

/// Thrown to route a scan straight to the phone's queue.
///
/// An exception rather than a branch so both destinations leave through the
/// same path -- the one that writes the files, updates the badge and reports
/// which happened. Two parallel routes would drift.
class _KeepHere implements Exception {
  const _KeepHere();
}

/// The line shown once a scan is saved. Pure, so each case has a test.
String scanSavedMessage({
  required int pages,
  required ScanFormat format,
  required String folderName,
  required bool queued,
}) {
  final what = format == ScanFormat.pdf
      ? (pages == 1 ? 'a 1-page PDF' : 'a $pages-page PDF')
      : (pages == 1 ? '1 image' : '$pages images');
  return queued
      ? 'Saved on this phone — $what for $folderName, sent on the next Sync'
      : 'Saved $what in $folderName';
}

/// "Saving into: Bills" — where the scan will be filed.
class _SaveInto extends StatelessWidget {
  const _SaveInto({required this.name, required this.topLevel});
  final String name;
  final bool topLevel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: const ValueKey('scan-save-into'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(children: [
        Icon(topLevel ? Icons.home_outlined : Icons.folder_rounded,
            size: 18, color: topLevel ? theme.colorScheme.onSurfaceVariant : const Color(0xFFE0A100)),
        const SizedBox(width: 8),
        Text('Saving into ', style: theme.textTheme.bodySmall),
        Expanded(
          child: Text(name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
        ),
      ]),
    );
  }
}

/// PDF or separate images, each with one line saying what you get.
class _FormatChoice extends StatelessWidget {
  const _FormatChoice({required this.value, required this.pages, required this.onChanged});
  final ScanFormat value;
  final int pages;
  final ValueChanged<ScanFormat>? onChanged;

  @override
  Widget build(BuildContext context) {
    Widget option(ScanFormat f, IconData icon, String title, String sub) {
      final theme = Theme.of(context);
      final on = value == f;
      final tint = kModuleColours['documents']!;
      return Expanded(
        child: Material(
          color: on ? tint.withValues(alpha: 0.08) : Colors.transparent,
          borderRadius: BorderRadius.circular(13),
          child: InkWell(
            key: ValueKey('scan-format-${scanFormatName(f)}'),
            borderRadius: BorderRadius.circular(13),
            onTap: onChanged == null ? null : () => onChanged!(f),
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(13),
                border: Border.all(
                    color: on ? tint : theme.colorScheme.outlineVariant, width: on ? 1.8 : 1.2),
              ),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(icon, size: 20, color: on ? tint : theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title,
                        style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: on ? tint : theme.colorScheme.onSurface)),
                    const SizedBox(height: 2),
                    Text(sub, style: theme.textTheme.bodySmall?.copyWith(fontSize: 11.5, height: 1.3)),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      );
    }

    // Equal heights, so the two choices read as a pair whatever wraps.
    return IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      option(ScanFormat.pdf, Icons.picture_as_pdf_outlined, 'PDF',
          pages == 1 ? 'One A4 page' : 'One file, every page A4'),
      const SizedBox(width: 10),
      option(ScanFormat.images, Icons.image_outlined, 'Images',
          pages == 1 ? 'One JPG photo' : '$pages separate JPG photos'),
    ]));
  }
}

/// Auto or manual capture. Both scanners have the switch in their own camera
/// screen and neither lets an app set it, so this says where it is rather than
/// offering a toggle here that would do nothing.
class _CaptureTip extends StatelessWidget {
  const _CaptureTip();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ios = Theme.of(context).platform == TargetPlatform.iOS;
    return ConstrainedBox(
      key: const ValueKey('scan-capture-tip'),
      constraints: const BoxConstraints(maxWidth: 330),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.auto_awesome_outlined, size: 16, color: kModuleColours['documents']),
            const SizedBox(width: 6),
            const Text('Auto or manual', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 6),
          Text(
              ios
                  ? 'Auto: hold the phone steady and the page is taken by itself. '
                      'For manual, tap “Auto” at the top right of the camera, then '
                      'press the shutter yourself.'
                  : 'Auto: hold the phone steady and the page is taken by itself. '
                      'For manual, tap the auto-capture button at the top of the '
                      'camera to turn it off, then press the shutter yourself.',
              style: TextStyle(fontSize: 12.5, height: 1.45, color: theme.colorScheme.onSurfaceVariant)),
        ]),
      ),
    );
  }
}

/// "Auto-enhance": the clean-up done on the computer when the scan is saved.
class _EnhanceRow extends StatelessWidget {
  const _EnhanceRow({required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: const ValueKey('scan-enhance'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: SwitchListTile(
        value: value,
        onChanged: onChanged,
        contentPadding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        secondary: Icon(Icons.auto_fix_high_outlined, color: kModuleColours['documents']),
        title: const Text('Auto-enhance', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        subtitle: Text(
            value
                ? 'White paper, black text, shadows removed'
                : 'Pages saved exactly as photographed',
            style: theme.textTheme.bodySmall),
      ),
    );
  }
}
