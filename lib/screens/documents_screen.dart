/// Files, shaped like Google Drive — the phone port of the web's
/// `screens/Documents.tsx` + `driveKit.tsx`.
///
/// WHAT IS ON THE SCREEN, top to bottom: the green Files banner (count,
/// search, the bin and "New"), the category chips with their counts (plus
/// Recent and Starred), Filters and the list/grid switch, the breadcrumb, then
/// folders and files. Each file and folder has a ⋮ that opens its actions in a
/// bottom sheet; a long press starts selecting, and the floating bar at the
/// bottom names every bulk action in words.
///
/// WHAT A PHONE IS ACTUALLY BETTER AT is photographing a bill and having it
/// filed — the paper is where the person is. So Scan keeps its own button even
/// though "New" also offers it. The server reads the text off whatever arrives
/// (OCR), which is what makes a photographed receipt findable later.
///
/// CATEGORIES AND FOLDERS ARE BOTH HERE. The server keeps one folder tree, and
/// categories are a cross-cutting label, like a colour, not a place. Browsing
/// is by folder; a category chip, Recent, Starred or a search look across the
/// WHOLE tree, because a search limited to the folder somebody happens to be
/// standing in is the complaint every file manager that did it has had.
library;

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api.dart';
import '../theme.dart';
import '../doc_upload.dart';
import '../modules.dart';
import '../session.dart';
import '../sharing.dart';
import '../temp_files.dart';
import '../widgets/disk_paths.dart';
import '../widgets/files_kit.dart';
import '../widgets/files_sheets.dart';
import '../widgets/skeleton.dart';
import '../widgets/sn_banner.dart';
import '../widgets/sn_menu.dart';
import '../widgets/sn_name_dialog.dart';
import '../widgets/sn_selection_bar.dart';
import '../widgets/sn_tone.dart';
import 'doc_preview.dart';
import 'doc_trash.dart';
import 'doc_versions.dart';
import 'scan_screen.dart';
import 'sheet_editor_screen.dart';

class DocumentsScreen extends StatefulWidget {
  const DocumentsScreen({super.key, this.debugListing, this.startWith});

  /// A Home shortcut's first step, run once the screen is up: 'scan',
  /// 'files' or 'photos' — so "Upload" opens the picker, not a list.
  final String? startWith;

  /// A listing shaped like `GET /api/documents`, used instead of the network
  /// — for widget tests, which have no server.
  @visibleForTesting
  final Map<String, dynamic>? debugListing;

  @override
  State<DocumentsScreen> createState() => _DocumentsScreenState();
}

/// One file waiting to be uploaded: where it is on the phone, its name, and
/// (for a folder upload) the folders it sits in, relative to what was picked.
typedef _UpFile = ({String path, String name, List<String> rel});

class _DocumentsScreenState extends State<DocumentsScreen> {
  List<Map<String, dynamic>> _docs = [];
  List<Map<String, dynamic>> _folders = const [];
  List<Map<String, dynamic>> _path = const [];

  /// Per-category counts for the chips. Kept from the last listing that had
  /// them, so the chips do not flash to zero while Recent (which answers
  /// without counts) is open.
  Map<String, int> _counts = const {};
  int _total = 0;
  int _trashed = 0;
  bool _loading = true;
  String? _error;

  /// Drops a reply that arrives after a newer request — typing in search
  /// fires several, and the slowest must not win.
  int _gen = 0;

  // LIST by default, as in Google Drive; the choice is remembered.
  bool _grid = false;
  static const _viewKey = 'documents.view.grid';

  /// Which folder is open. 0 is the TOP LEVEL, which is a real place — not
  /// "no filter".
  int _folder = 0;
  String _cat = '';
  String _query = '';
  bool _recent = false;
  bool _starred = false;
  FilesFilter _filter = const FilesFilter();

  final Set<int> _picked = <int>{};
  bool get _selecting => _picked.isNotEmpty;
  bool _busy = false;

  final _search = TextEditingController();
  Timer? _debounce;

  List<FilesCat> _cats = kFilesBuiltinCats;

  /// Every folder, for the move picker and the details sheet's Location.
  /// Fetched on demand and dropped whenever the tree may have changed.
  List<Map<String, dynamic>>? _allFolders;

  FilesUploadState? _upload;

  /// Searching, a category, Recent or Starred: views across the whole tree,
  /// not a folder.
  bool get _viewing => _query.isNotEmpty || _cat.isNotEmpty || _recent || _starred;

  Api get _api => context.read<Session>().api;

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.debugListing == null) _loadCategories();
    SharedPreferences.getInstance().then((p) {
      final v = p.getBool(_viewKey);
      if (v != null && mounted) setState(() => _grid = v);
    });
    final first = widget.startWith;
    if (first != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        switch (first) {
          case 'scan':
            _scan();
          case 'files':
            _uploadFiles();
          case 'photos':
            _uploadPhotos();
        }
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ loading

  Future<void> _loadCategories() async {
    try {
      final list = await context.read<Session>().masters.load('document_category');
      if (mounted && list.isNotEmpty) {
        setState(() => _cats = [for (final m in list) FilesCat(m.key, m.label, m.emoji ?? '📄')]);
      }
    } catch (_) {
      // The built-in eight cover it — a lookup failing must not cost somebody
      // the ability to see their files.
    }
  }

  List<Map<String, dynamic>> _maps(Object? v) => [
        for (final e in (v as List? ?? const []))
          if (e is Map) Map<String, dynamic>.from(e),
      ];

  void _apply(Map root) {
    _docs = _maps(root['items']);
    _folders = _maps(root['folders']);
    _path = _maps(root['path']);
    final c = root['counts'];
    if (c is Map && c.isNotEmpty) {
      _counts = {for (final e in c.entries) '${e.key}': (e.value as num?)?.toInt() ?? 0};
    }
    if (root['total'] is num) _total = (root['total'] as num).toInt();
    if (root['trashed'] is num) _trashed = (root['trashed'] as num).toInt();
    // Anything selected that is no longer on screen would make a bulk action
    // fire on rows nobody can see.
    _picked.removeWhere((id) => !_docs.any((d) => (d['id'] as num).toInt() == id));
    _loading = false;
    _error = null;
  }

  Future<void> _load({bool silent = false}) async {
    final debug = widget.debugListing;
    if (debug != null) {
      setState(() => _apply(debug));
      return;
    }
    final gen = ++_gen;
    if (!silent) setState(() => _loading = true);
    try {
      final api = _api;
      Map root;
      if (_recent) {
        final r = await api.get('/api/documents/recent');
        root = {'items': filesMergeRecent(r), 'folders': const [], 'path': const []};
      } else {
        final d = await api.get('/api/documents', {
          if (_cat.isNotEmpty) 'category': _cat,
          if (_query.isNotEmpty) 'q': _query,
          if (_starred) 'fav': '1',
          if (!_viewing) 'folder': '$_folder',
          ..._filter.toQuery(),
        });
        root = d is Map ? d : const {};
      }
      if (!mounted || gen != _gen) return;
      setState(() => _apply(root));
    } on ApiError catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  /// Change what is being looked at. Leaving a view clears the selection —
  /// a bulk action must never fire on files that are no longer on screen.
  void _go(VoidCallback change) {
    setState(() {
      change();
      _picked.clear();
    });
    _load();
  }

  Future<List<Map<String, dynamic>>> _fetchFolders() async {
    final cached = _allFolders;
    if (cached != null) return cached;
    try {
      final r = await _api.get('/api/documents/folders');
      return _allFolders = _maps(r is Map ? r['items'] : null);
    } on ApiError catch (_) {
      // An empty list still lets somebody move things to the top level, which
      // is more useful than refusing to open the sheet.
      return const [];
    }
  }

  Future<void> _reload() {
    _allFolders = null;
    return _load(silent: true);
  }

  // ------------------------------------------------------------ small helpers

  void _say(String msg, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg), action: action));
  }

  String _updateMsg(ApiError e) => e.status == 404 ? 'Your computer needs its SafeNest updated for this.' : e.message;

  String _abs(String u) => u.startsWith('http') ? u : '${context.read<Session>().baseUrl ?? ''}$u';

  String? _thumb(Map d) {
    final t = d['thumb_url'];
    return (t == null || '$t'.isEmpty) ? null : _abs('$t');
  }

  /// The thumbnail route is behind the sign-in like every other, so the image
  /// request carries the token in a header (never in the URL).
  Map<String, String>? get _headers {
    final t = _api.token;
    return t == null ? null : {'Authorization': 'Bearer $t'};
  }

  int _idOf(Map d) => (d['id'] as num).toInt();
  bool _isStarred(Map d) => d['is_favourite'] == 1 || d['is_favourite'] == true;

  FilesCat _catOf(String key) =>
      _cats.firstWhere((c) => c.key == key, orElse: () => FilesCat(key, key.isEmpty ? 'Other' : key, '📄'));

  String _here() => ['My files', ..._path.map((c) => '${c['name']}')].join(' › ');

  int get _uploadTarget => _viewing ? 0 : _folder;
  String get _hereName => _uploadTarget == 0 ? 'My files' : (_path.isEmpty ? 'this folder' : '${_path.last['name']}');

  String _rowSub(Map d) => [
        filesShortDate(d['updated_at'] ?? d['created_at']),
        filesSize(d['size_bytes']),
        if ('${d['doc_number'] ?? ''}'.trim().isNotEmpty) filesMask(d['doc_number']) else _catOf('${d['category'] ?? ''}').label,
      ].join(' · ');

  // ------------------------------------------------------------ opening

  bool _canPreview(Map d) => d['is_text'] == true;
  bool _canEditSheet(Map d) => d['sheet_editable'] == true;

  /// A tap: edit a spreadsheet, read anything that can be read, open the rest.
  void _tap(Map<String, dynamic> d) => _canEditSheet(d) ? _editSheet(d) : (_canPreview(d) ? _preview(d) : _open(d));

  Future<void> _editSheet(Map<String, dynamic> d) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => SheetEditorScreen(api: _api, id: _idOf(d), title: '${d['title'] ?? 'Spreadsheet'}'),
    ));
    if (changed == true && mounted) _reload();
  }

  void _preview(Map<String, dynamic> d) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => DocPreviewScreen(
        api: _api,
        id: _idOf(d),
        title: '${d['title'] ?? 'Document'}',
        onDownload: () => _open(d),
      ),
    ));
  }

  /// One snackbar that counts up while a file comes down, instead of a word
  /// that sits there with no end in sight on a big file. Updated in place
  /// through a notifier, so it does not flicker the way a fresh snackbar per
  /// tick would.
  Future<void> _fetching(String label,
      Future<void> Function(void Function(int got, int? total) tick) run,
      {VoidCallback? onCancel, ValueNotifier<String?>? note}) async {
    final text = ValueNotifier<String>('$label…');
    final bar = ScaffoldMessenger.of(context);
    bar
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(hours: 1),
        content: ValueListenableBuilder<String>(
            valueListenable: text, builder: (_, v, _) => Text(v)),
        action: onCancel == null ? null : SnackBarAction(label: 'Cancel', onPressed: onCancel),
      ));
    var shown = -1;
    var last = '$label…';
    // A wait in progress ("trying again in 8 s") replaces the percentage
    // until bytes move again, so a stalled bar says why it is stalled.
    void onNote() => text.value = note?.value ?? last;
    note?.addListener(onNote);
    try {
      await run((got, total) {
        final pct = total != null && total > 0 ? got * 100 ~/ total : -1;
        if (pct >= 0 && pct == shown) return;
        shown = pct;
        last = pct >= 0
            ? '$label… $pct% of ${filesSize(total)}'
            : '$label… ${filesSize(got)}';
        if (note?.value == null) text.value = last;
      });
    } finally {
      note?.removeListener(onNote);
      bar.hideCurrentSnackBar();
    }
  }

  /// Downloaded first, then handed to whatever the phone opens that type with.
  /// Streamed to the file, so a large document never sits in memory.
  Future<void> _open(Map<String, dynamic> d) async {
    try {
      final dir = await privateTempDir('open');
      final name = '${d['title'] ?? 'document'}.${d['ext'] ?? 'bin'}'.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final f = File('${dir.path}/$name');
      await _fetching('Opening', (tick) => _api.downloadDocument(_idOf(d), f, onProgress: tick));
      await OpenFilex.open(f.path);
    } on ApiError catch (e) {
      _say(e.message);
    } catch (e) {
      _say('Could not open it: $e');
    }
  }

  /// Sends the file itself, not a link — sharing here means the file goes to
  /// the owner's own share sheet, because nothing in this product is public.
  Future<void> _share(List<Map<String, dynamic>> docs) async {
    if (docs.isEmpty) return;
    _say('Preparing…');
    final err = await shareFromServer(_api, items: [
      for (final d in docs) (path: '${d['file_url']}', name: '${d['title'] ?? 'document'}.${d['ext'] ?? 'bin'}'),
    ]);
    if (!mounted) return;
    if (err != null) {
      _say(err);
    } else {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
    }
  }

  /// Several files, or a whole folder, as ONE zip built by the server.
  Future<void> _shareZip({List<int>? ids, int? folderId, String? name}) async {
    try {
      final out = await privateTempDir('share');
      final file ='${name ?? 'documents-${filesIsoDay(DateTime.now())}'}.zip'.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final f = File('${out.path}/$file');
      // Streamed by the server while it zips (a folder takes its subfolders
      // with it), and streamed to the file here: nothing is held whole.
      await _fetching('Packing', (tick) => _api.downloadZip({
            'ids': ?ids,
            'folder_id': ?folderId,
          }, f, onProgress: tick));
      if (!mounted) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      await SharePlus.instance.share(ShareParams(files: [XFile(f.path)]));
    } on ApiError catch (e) {
      _say(_updateMsg(e));
    } catch (_) {
      _say('Those could not be packed.');
    }
  }

  // ------------------------------------------------------------ file actions

  Future<void> _toggleStar(Map<String, dynamic> d) async {
    try {
      final r = await _api.post('/api/documents/${d['id']}/favourite', const {});
      final on = (r is Map ? (r['is_favourite'] as num?)?.toInt() : null) ?? 0;
      _say(on == 1 ? 'Added to Starred' : 'Removed from Starred');
      await _reload();
    } on ApiError catch (e) {
      _say(e.message);
    }
  }

  Future<void> _rename(Map<String, dynamic> d) async {
    final name = await showSnNameDialog(
      context,
      title: 'Rename file',
      label: 'File name',
      initial: '${d['title'] ?? ''}',
      placeholder: 'Name',
      cta: 'Rename',
      icon: SnNameKind.file.icon,
      iconBg: SnNameKind.file.bg,
      iconFg: SnNameKind.file.fg,
    );
    if (name == null || !mounted) return;
    try {
      await _api.put('/api/documents/${d['id']}', {'title': name});
      await _reload();
    } on ApiError catch (e) {
      _say(e.message);
    }
  }

  Future<void> _copy(Map<String, dynamic> d) async {
    try {
      await _api.post('/api/documents/${d['id']}/copy', const {});
      _say('Copy of “${d['title']}” made');
      await _reload();
    } on ApiError catch (e) {
      _say(e.message);
    }
  }

  /// Move documents to a folder (null = the top level).
  Future<void> _moveDocs(List<int> ids, String what) async {
    final target = await showFilesMovePicker(context, what: what, load: _fetchFolders);
    if (target == null || !mounted) return;
    try {
      await _api.post('/api/documents/move', {'ids': ids, 'folder_id': target.$1});
      if (!mounted) return;
      _say('${ids.length == 1 ? 'Moved' : '${ids.length} moved'} to ${target.$2}');
      setState(_picked.clear);
      await _reload();
    } on ApiError catch (e) {
      _say(e.message);
    }
  }

  /// To the recycle bin, with Undo — a mis-tap on a passport scan should cost
  /// one tap to put right, not a trip to the bin.
  Future<void> _trash(List<int> ids, String what) async {
    if (ids.isEmpty) return;
    final api = _api;
    try {
      if (ids.length == 1) {
        await api.delete('/api/documents/${ids.first}');
      } else {
        await api.post('/api/documents/bulk', {'ids': ids, 'action': 'trash'});
      }
      if (!mounted) return;
      setState(_picked.clear);
      _say(
        '$what moved to the recycle bin',
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            try {
              await api.post('/api/documents/bulk', {'ids': ids, 'action': 'restore'});
              if (mounted) await _reload();
            } on ApiError catch (e) {
              _say(e.message);
            }
          },
        ),
      );
      await _reload();
    } on ApiError catch (e) {
      _say(e.message);
    }
  }

  Future<void> _versions(Map<String, dynamic> d) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => DocVersionsScreen(api: _api, id: _idOf(d), title: '${d['title'] ?? 'Document'}'),
    ));
    // Restoring changes which file IS the document.
    if (changed == true && mounted) await _reload();
  }

  /// Put a new file in this document's place. The outgoing file becomes a
  /// version rather than being overwritten — a wrong scan uploaded over a
  /// right one used to destroy the right one.
  Future<void> _replace(Map<String, dynamic> d) async {
    final picked = await FilePicker.pickFiles(withData: false);
    final path = picked?.files.single.path;
    if (path == null || !mounted) return;
    // In resumable pieces (doc_upload.dart), so a large replacement neither
    // sits in memory nor starts again after a dropped connection.
    var cancelled = false;
    final note = ValueNotifier<String?>(null);
    try {
      await _fetching('Replacing', (tick) => sendDocument(
            _api, File(path), path.split(Platform.pathSeparator).last,
            replaceId: _idOf(d),
            onBytes: (s, t) => tick(s, t),
            onNote: (n) => note.value = n,
            stopped: () => cancelled,
          ), onCancel: () => cancelled = true, note: note);
      _say('Replaced — the old file is kept as a version');
      await _reload();
    } on DocUploadStopped {
      _say('Not replaced');
    } on DocUploadError catch (e) {
      _say(e.message);
    } on ApiError catch (e) {
      _say(e.message);
    } catch (e) {
      _say('Could not read it: $e');
    }
  }

  static String _kindLabel(String k) {
    final w = k.replaceAll('_', ' ');
    return w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}';
  }

  /// Correct what kind of document this is. The server records that the
  /// answer came from a person, which stops the next indexing pass putting
  /// the guess back.
  Future<void> _setKind(Map<String, dynamic> d) async {
    List<String> kinds;
    try {
      final r = await _api.get('/api/documents/kinds');
      kinds = [for (final e in ((r as Map)['items'] as List? ?? const [])) '$e'];
    } on ApiError catch (e) {
      _say(_updateMsg(e));
      return;
    }
    if (!mounted) return;
    final current = '${d['kind'] ?? ''}';
    final choice = await showSnMenu<String>(
      context,
      title: 'What kind of document is this?',
      items: [
        for (final k in kinds)
          SnMenuItem(
            label: _kindLabel(k),
            value: k,
            icon: k == current ? Icons.radio_button_checked : Icons.radio_button_unchecked,
          ),
        SnMenuItem(
          label: 'None of these',
          value: '',
          icon: current.isEmpty ? Icons.radio_button_checked : Icons.radio_button_unchecked,
        ),
      ],
    );
    if (choice == null || !mounted) return;
    try {
      await _api.post('/api/documents/${d['id']}/kind', {'kind': choice.isEmpty ? null : choice});
      await _reload();
    } on ApiError catch (e) {
      _say(e.message);
    }
  }

  /// What the text in this document says its fields should be — OFFERED,
  /// never written: each line is applied by tapping it, one at a time.
  Future<void> _suggestions(Map<String, dynamic> d) async {
    Map r;
    try {
      final raw = await _api.get('/api/documents/${d['id']}/suggestions');
      r = raw is Map ? raw : const {};
    } on ApiError catch (e) {
      _say(_updateMsg(e));
      return;
    }
    if (!mounted) return;
    if (r['ready'] != true) {
      _say('This document has not been read yet.');
      return;
    }
    final fields = r['fields'] is Map ? Map<String, dynamic>.from(r['fields'] as Map) : <String, dynamic>{};
    if (fields.isEmpty) {
      _say('Nothing new to suggest — the text gave none of these away, or they are filled in already.');
      return;
    }
    const labels = {'expiry_date': 'Expires', 'issue_date': 'Issued', 'doc_number': 'Number'};
    final apply = await showSnMenu<MapEntry<String, dynamic>>(
      context,
      title: 'Read from this document',
      subtitle: 'Tap one to fill it in. Only empty fields are offered.',
      items: [
        for (final e in fields.entries)
          SnMenuItem(label: '${e.value}', hint: labels[e.key] ?? e.key, icon: Icons.auto_fix_high, value: e),
      ],
    );
    if (apply == null || !mounted) return;
    try {
      await _api.put('/api/documents/${d['id']}', {apply.key: apply.value});
      _say('Filled in');
      await _reload();
    } on ApiError catch (e) {
      _say(e.message);
    }
  }

  Future<void> _details(Map<String, dynamic> d) {
    final fid = (d['folder_id'] as num?)?.toInt();
    final location = fid == null || fid == 0
        ? Future.value('My files')
        : (fid == _folder && !_viewing
            ? Future.value(_here())
            : _fetchFolders().then((all) => filesFolderPath(fid, all)));
    final cat = _catOf('${d['category'] ?? ''}');
    return showFilesDetails(
      context,
      doc: d,
      location: location,
      categoryLabel: '${cat.emoji} ${cat.label}',
      thumbUrl: _thumb(d),
      headers: _headers,
      onOpen: () => _tap(d),
      onShare: () => _share([d]),
    );
  }

  /// The ⋮ sheet for a file — Drive's set, plus the phone's extras.
  Future<void> _docMenu(Map<String, dynamic> d) async {
    final starred = _isStarred(d);
    await showSnMenu<void>(
      context,
      title: '${d['title'] ?? 'Document'}',
      subtitle: '${filesTypeName(d['ext'])} · ${filesSize(d['size_bytes'])}',
      items: [
        SnMenuItem(label: 'Open', icon: SnActIcons.eye, onTap: () => _tap(d)),
        if (_canEditSheet(d))
          SnMenuItem(label: 'Edit in Sheets', icon: Icons.table_chart_outlined, onTap: () => _editSheet(d)),
        SnMenuItem(label: 'Share', icon: SnActIcons.share, hint: 'Sends the file itself, not a link', onTap: () => _share([d])),
        SnMenuItem(label: 'Open in another app', icon: Icons.open_in_new_rounded, onTap: () => _open(d)),
        SnMenuItem(label: 'Rename', icon: SnActIcons.rename, onTap: () => _rename(d)),
        SnMenuItem(label: 'Make a copy', icon: SnActIcons.copy, onTap: () => _copy(d)),
        SnMenuItem(label: 'Move to…', icon: SnActIcons.move, onTap: () => _moveDocs([_idOf(d)], '“${d['title']}”')),
        SnMenuItem(
          label: starred ? 'Remove from Starred' : 'Add to Starred',
          icon: starred ? SnActIcons.unstar : SnActIcons.star,
          onTap: () => _toggleStar(d),
        ),
        SnMenuItem(label: 'File details', icon: SnActIcons.info, onTap: () => _details(d)),
        SnMenuItem(
          label: 'Copy path on computer',
          icon: Icons.content_copy_rounded,
          hint: 'Where this file is stored on your computer',
          onTap: () => copyDiskPath(context, _api, '/api/documents/${_idOf(d)}/disk-path'),
        ),
        SnMenuItem(label: 'Versions', icon: SnActIcons.history, hint: 'Earlier copies, kept when you replace it', onTap: () => _versions(d)),
        SnMenuItem(label: 'Replace file', icon: SnActIcons.upload, hint: 'The old one is kept as a version', onTap: () => _replace(d)),
        SnMenuItem(
          label: 'Change the type',
          icon: SnActIcons.tag,
          hint: '${d['kind'] ?? ''}'.isEmpty ? 'Not classified' : _kindLabel('${d['kind']}'),
          onTap: () => _setKind(d),
        ),
        SnMenuItem(label: 'Fill in from the scan', icon: Icons.auto_fix_high, onTap: () => _suggestions(d)),
        SnMenuItem(
          label: 'Move to recycle bin',
          icon: SnActIcons.trash,
          danger: true,
          onTap: () => _trash([_idOf(d)], '“${d['title']}”'),
        ),
      ],
    );
  }

  // ------------------------------------------------------------ folders

  Future<void> _newFolder() async {
    final name = await showSnNameDialog(
      context,
      title: 'New folder',
      label: 'Folder name',
      placeholder: 'e.g. Bank statements',
      where: 'In ${_viewing ? 'My files' : _here()}',
      cta: 'Create',
      icon: SnNameKind.folder.icon,
      iconBg: SnNameKind.folder.bg,
      iconFg: SnNameKind.folder.fg,
    );
    if (name == null || !mounted) return;
    try {
      await _api.post('/api/documents/folders', {'name': name, 'parent_id': _uploadTarget == 0 ? null : _uploadTarget});
      await _reload();
    } on ApiError catch (e) {
      _say(e.message);
    }
  }

  Future<void> _renameFolder(Map<String, dynamic> f) async {
    final name = await showSnNameDialog(
      context,
      title: 'Rename folder',
      label: 'Folder name',
      initial: '${f['name'] ?? ''}',
      cta: 'Rename',
      icon: SnNameKind.folder.icon,
      iconBg: SnNameKind.folder.bg,
      iconFg: SnNameKind.folder.fg,
    );
    if (name == null || !mounted) return;
    try {
      await _api.put('/api/documents/folders/${f['id']}', {'name': name});
      await _reload();
    } on ApiError catch (e) {
      _say(e.message);
    }
  }

  Future<void> _moveFolder(Map<String, dynamic> f) async {
    final id = _idOf(f);
    final target = await showFilesMovePicker(
      context,
      what: '“${f['name']}”',
      load: _fetchFolders,
      exclude: (all) => filesFolderAndBelow(id, all),
    );
    if (target == null || !mounted) return;
    try {
      await _api.put('/api/documents/folders/$id', {'parent_id': target.$1});
      _say('Folder moved to ${target.$2}');
      await _reload();
    } on ApiError catch (e) {
      _say(e.message);
    }
  }

  Future<void> _trashFolder(Map<String, dynamic> f) async {
    final docs = (f['documents'] as num?)?.toInt() ?? 0;
    final subs = (f['folders'] as num?)?.toInt() ?? 0;
    // Says what it will take with it — the count is the only thing that makes
    // the confirmation worth reading.
    final extra = (docs == 0 && subs == 0)
        ? ''
        : ' and ${[if (docs > 0) filesCount(docs, 'document'), if (subs > 0) filesCount(subs, 'folder')].join(' and ')} inside it';
    final ok = await showSnConfirm(
      context,
      title: 'Move to the recycle bin?',
      message: '“${f['name']}”$extra will go to the recycle bin.',
      confirmLabel: 'Move it',
    );
    if (!ok || !mounted) return;
    try {
      await _api.delete('/api/documents/folders/${f['id']}');
      _say('Moved to recycle bin');
      await _reload();
    } on ApiError catch (e) {
      _say(e.message);
    }
  }

  Future<void> _folderMenu(Map<String, dynamic> f) => showSnMenu<void>(
        context,
        title: '${f['name']}',
        subtitle: filesFolderSub(f),
        items: [
          SnMenuItem(label: 'Open', icon: SnActIcons.folder, onTap: () => _openFolder(f)),
          SnMenuItem(
            label: 'Share as zip',
            icon: Icons.folder_zip_outlined,
            hint: 'The files directly inside it',
            onTap: () => _shareZip(folderId: _idOf(f), name: '${f['name']}'),
          ),
          SnMenuItem(label: 'Rename', icon: SnActIcons.rename, onTap: () => _renameFolder(f)),
          SnMenuItem(label: 'Move to…', icon: SnActIcons.move, onTap: () => _moveFolder(f)),
          SnMenuItem(
            label: filesFolderStarred(f) ? 'Remove from Starred' : 'Add to Starred',
            icon: filesFolderStarred(f) ? SnActIcons.unstar : SnActIcons.star,
            onTap: () => _toggleFolderStar(f),
          ),
          SnMenuItem(label: 'Move to recycle bin', icon: SnActIcons.trash, danger: true, onTap: () => _trashFolder(f)),
        ],
      );

  /// Opening a folder from the Starred view leaves that view, as on Drive:
  /// inside a folder you see all of it, not only its starred files.
  void _openFolder(Map<String, dynamic> f) => _go(() {
        _starred = false;
        _folder = _idOf(f);
      });

  Future<void> _toggleFolderStar(Map<String, dynamic> f) async {
    try {
      final r = await _api.post('/api/documents/folders/${f['id']}/favourite', const {});
      final on = (r is Map ? (r['is_favourite'] as num?)?.toInt() : null) ?? 0;
      _say(on == 1 ? '“${f['name']}” added to Starred' : '“${f['name']}” removed from Starred');
      await _reload();
    } on ApiError catch (e) {
      _say(e.message);
    }
  }

  // ------------------------------------------------------------ new / upload

  Future<void> _newMenu() => showSnMenu<void>(
        context,
        title: 'New',
        subtitle: 'Goes into $_hereName',
        items: [
          SnMenuItem(label: 'New folder', icon: SnActIcons.folder, hint: 'Inside the folder you are in', onTap: _newFolder),
          SnMenuItem(label: 'Upload files', icon: SnActIcons.upload, hint: 'One or many files', onTap: _uploadFiles),
          SnMenuItem(
            label: 'Upload photos',
            icon: Icons.photo_library_outlined,
            hint: 'From your gallery, as they are',
            onTap: _uploadPhotos,
          ),
          SnMenuItem(
            label: 'Upload a folder',
            icon: Icons.drive_folder_upload_outlined,
            hint: 'A whole folder, sub-folders kept',
            onTap: _uploadFolder,
          ),
          SnMenuItem(label: 'Scan a document', icon: SnActIcons.scan, hint: 'With the camera', onTap: _scan),
          SnMenuItem(
            label: 'Photos to PDF',
            icon: Icons.picture_as_pdf_outlined,
            hint: 'Pick photos from your gallery, save as PDF or images',
            onTap: () => _scan(fromGallery: true),
          ),
        ],
      );

  /// Opens the scanner filing into the folder in view — a scan made inside
  /// "Bills" belongs in Bills, not at the top level.
  Future<void> _scan({bool fromGallery = false}) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => ScanScreen(
              folderId: _uploadTarget,
              folderName: _uploadTarget == 0 ? '' : _hereName,
              fromGallery: fromGallery,
            )));
    if (saved == true && mounted) _reload();
  }

  /// Photos from the gallery, uploaded as they are into the folder in view.
  /// FileType.image opens the phone's photo picker (the Photos library on
  /// iPhone), not the file browser.
  Future<void> _uploadPhotos() async {
    FilePickerResult? picked;
    try {
      picked = await FilePicker.pickFiles(type: FileType.image, allowMultiple: true, withData: false);
    } catch (_) {
      _say('SafeNest could not open your photos. Allow access in Settings and try again.');
      return;
    }
    if (picked == null || picked.files.isEmpty || !mounted) return;
    await _runUpload([
      for (final f in picked.files)
        if (f.path != null) (path: f.path!, name: f.name, rel: const <String>[]),
    ]);
  }

  Future<void> _uploadFiles() async {
    // withData false: reading every chosen file into memory to hand it to the
    // picker is how a phone dies on a large selection.
    final picked = await FilePicker.pickFiles(allowMultiple: true, withData: false);
    if (picked == null || picked.files.isEmpty || !mounted) return;
    await _runUpload([
      for (final f in picked.files)
        if (f.path != null) (path: f.path!, name: f.name, rel: const <String>[]),
    ]);
  }

  /// A whole folder, sub-folders recreated under the one you are in.
  ///
  /// Reads the picked directory with dart:io. Android's storage rules let an
  /// app list some directories and not others; where it is refused, the
  /// person is told to pick the files instead rather than shown nothing.
  Future<void> _uploadFolder() async {
    String? dir;
    try {
      dir = await FilePicker.getDirectoryPath();
    } catch (_) {
      dir = null;
    }
    if (dir == null || !mounted) return;
    final files = <_UpFile>[];
    try {
      final root = Directory(dir);
      final rootName = root.uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? 'Folder';
      await for (final e in root.list(recursive: true, followLinks: false)) {
        if (e is! File) continue;
        final rel = e.path.substring(root.path.length).split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).toList();
        if (rel.isEmpty) continue;
        final name = rel.removeLast();
        if (name.startsWith('.')) continue;
        files.add((path: e.path, name: name, rel: [rootName, ...rel]));
      }
    } catch (_) {
      _say('This phone would not let SafeNest read that folder. Pick the files instead.');
      return;
    }
    if (files.isEmpty) {
      _say('That folder has no files SafeNest can read.');
      return;
    }
    await _runUpload(files);
  }

  /// One file after another into the folder in view, each in resumable
  /// pieces (doc_upload.dart), so size is limited only by the computer's
  /// disk and a dropped connection carries on where it stopped. Files already
  /// there are asked about once, up front. Failures are counted, not thrown,
  /// so one bad file does not stop the other forty.
  Future<void> _runUpload(List<_UpFile> files) async {
    if (files.isEmpty || (_upload != null && !_upload!.finished)) return;
    final api = _api;
    final base = _uploadTarget;
    final category = _cat;
    final s = FilesUploadState()
      ..total = files.length
      ..where = _hereName;
    setState(() => _upload = s);
    final started = DateTime.now();
    WakelockPlus.enable().catchError((_) {});

    void paint() {
      if (mounted) setState(() {});
    }

    try {
      final cache = <String, int>{};
      var all = <Map<String, dynamic>>[];
      if (files.any((f) => f.rel.isNotEmpty)) {
        _allFolders = null;
        all = [...await _fetchFolders()];
      }

      int? folderOf(int parent, String name) => (all
              .where((f) => f['name'] == name && ((f['parent_id'] as num?)?.toInt() ?? 0) == parent)
              .firstOrNull?['id'] as num?)
          ?.toInt();

      // The folder a relative path lands in, if it exists yet. Nothing is
      // created here: an upload cancelled at the question leaves no folders.
      int? find(List<String> parts) {
        var parent = base;
        for (final name in parts) {
          final id = folderOf(parent, name);
          if (id == null) return null;
          parent = id;
        }
        return parent;
      }

      Future<int> ensure(List<String> parts) async {
        var parent = base;
        var key = '';
        for (final name in parts) {
          key += '/$name';
          final hit = cache[key];
          if (hit != null) {
            parent = hit;
            continue;
          }
          var id = folderOf(parent, name);
          if (id == null) {
            final r = await api.post('/api/documents/folders', {'name': name, 'parent_id': parent == 0 ? null : parent});
            final item = Map<String, dynamic>.from((r as Map)['item'] as Map);
            id = (item['id'] as num).toInt();
            all.add(item);
          }
          cache[key] = id;
          parent = id;
        }
        return parent;
      }

      // What is already in the folders these files go to (one request).
      final targets = <int>{base};
      for (final f in files) {
        if (f.rel.isNotEmpty) {
          final t = find(f.rel);
          if (t != null) targets.add(t);
        }
      }
      var existing = const <dynamic>[];
      try {
        final r = await api.post('/api/documents/upload/check', {'folders': targets.toList()});
        if (r is Map && r['items'] is List) existing = r['items'] as List;
      } on ApiError catch (_) {
        // An older computer without the check: upload as before, no question.
      }
      String key(int folder, String name) => '$folder|${name.toLowerCase()}';
      final there = <String, Map>{};
      final taken = <int, Set<String>>{};
      for (final e in existing) {
        if (e is! Map) continue;
        final folder = (e['folder_id'] as num?)?.toInt() ?? 0;
        final name = '${e['name'] ?? ''}';
        there[key(folder, name)] = e;
        taken.putIfAbsent(folder, () => <String>{}).add(name.toLowerCase());
      }
      final identical = <int>{};
      final different = <int, int>{}; // file index -> the existing document's id
      for (var i = 0; i < files.length; i++) {
        final f = files[i];
        final t = f.rel.isEmpty ? base : find(f.rel);
        if (t == null) continue;
        final hit = there[key(t, f.name)];
        if (hit == null) continue;
        int size;
        try {
          size = await File(f.path).length();
        } catch (_) {
          continue; // unreadable: it fails below with its own message
        }
        if (size == ((hit['size'] as num?)?.toInt() ?? -1)) {
          identical.add(i);
        } else {
          different[i] = (hit['id'] as num).toInt();
        }
      }
      String choice = 'skip';
      if (different.isNotEmpty) {
        if (!mounted) return;
        final picked = await askFilesClash(context,
            identical: identical.length,
            different: different.length,
            names: [for (final i in {...different.keys, ...identical}) files[i].name]);
        if (picked == null) {
          if (mounted) setState(() => _upload = null);
          return;
        }
        choice = picked;
      }

      for (var i = 0; i < files.length && !s.cancelled; i++) {
        final f = files[i];
        s
          ..done = i
          ..name = f.name
          ..sent = 0
          ..size = 0
          ..note = null;
        paint();
        if (identical.contains(i) || (choice == 'skip' && different.containsKey(i))) {
          s.skipped++;
          continue;
        }
        try {
          final target = f.rel.isEmpty ? base : await ensure(f.rel);
          final replaceId = choice == 'replace' ? (different[i] ?? 0) : 0;
          final asName = choice == 'keep' && different.containsKey(i)
              ? docFreeName(f.name, taken.putIfAbsent(target, () => <String>{}))
              : '';
          final file = File(f.path);
          s.size = await file.length();
          paint();
          final item = await sendDocument(api, file, f.name,
              folderId: target,
              replaceId: replaceId,
              asName: asName,
              onBytes: (sent, total) {
                s
                  ..sent = sent
                  ..size = total;
                paint();
              },
              onNote: (n) {
                s.note = n;
                paint();
              },
              stopped: () => s.cancelled);
          s.arrived++;
          s.bytes += s.size;
          if (replaceId > 0) s.replaced++;
          final id = (item['id'] as num?)?.toInt();
          if (category.isNotEmpty && replaceId == 0 && id != null) {
            try {
              await api.put('/api/documents/$id', {'category': category});
            } catch (_) {
              // Filed, just not tagged: not worth failing the upload over.
            }
          }
        } on DocUploadStopped {
          break;
        } on DocUploadError catch (e) {
          s.failures.add('${f.name}: ${e.message}');
        } on ApiError catch (e) {
          s.failures.add('${f.name}: ${e.message}');
        } on FileSystemException {
          s.failures.add('${f.name}: the file could not be read on this phone');
        } catch (e) {
          s.failures.add('${f.name}: could not be sent ($e)');
        }
      }
    } on ApiError catch (e) {
      s.failures.add(e.message);
    } finally {
      WakelockPlus.disable().catchError((_) {});
      s
        ..done = s.total
        ..note = null
        ..finished = true
        ..took = DateTime.now().difference(started);
      paint();
      _allFolders = null;
      if (mounted) await _load(silent: true);
    }
  }

  Future<void> _openBin() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => DocTrashScreen(api: _api)),
    );
    // Always reload: a restore changes the list and the bin's count badge,
    // and emptying changes the badge even when nothing came back.
    if (mounted) await _reload();
  }

  // ------------------------------------------------------------ selection

  void _toggle(int id) => setState(() {
        if (!_picked.remove(id)) _picked.add(id);
      });

  List<Map<String, dynamic>> get _pickedDocs => _docs.where((d) => _picked.contains(_idOf(d))).toList();

  Future<void> _bulkStar(bool on) async {
    setState(() => _busy = true);
    try {
      final r = await _api.post('/api/documents/bulk', {'ids': _picked.toList(), 'action': on ? 'star' : 'unstar'});
      // Reports what CHANGED, not what was asked for — "4 starred" over 2 real
      // changes is the kind of small lie that makes people stop believing counts.
      final n = (r is Map ? (r['changed'] as num?)?.toInt() : null) ?? 0;
      if (!mounted) return;
      _say('$n ${on ? 'starred' : 'unstarred'}');
      setState(_picked.clear);
      await _reload();
    } on ApiError catch (e) {
      _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    final allStarred = _selecting && _pickedDocs.every(_isStarred);
    return PopScope(
      // Back closes a selection first, then steps up out of a search or a
      // folder (as the web's Back does), and only then leaves Files.
      canPop: !_selecting && !_canGoUp,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_selecting) {
          setState(_picked.clear);
        } else if (_canGoUp) {
          _goUp();
        }
      },
      child: Scaffold(
        floatingActionButton: _selecting || _upload != null
            ? null
            : FloatingActionButton.extended(
                heroTag: 'doc-scan',
                onPressed: _scan,
                tooltip: 'Scan a document with the camera',
                icon: const Icon(Icons.document_scanner_outlined),
                label: const Text('Scan'),
              ),
        body: SnBandSafeArea(
          colours: SnBannerColours.files,
          bottom: false,
          child: Stack(children: [
            RefreshIndicator(
              onRefresh: _reload,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(child: _banner(canPop)),
                  SliverToBoxAdapter(child: _chips()),
                  SliverToBoxAdapter(child: _tools()),
                  if (_crumbs() case final c?) SliverToBoxAdapter(child: c),
                  ..._content(),
                  SliverToBoxAdapter(child: SizedBox(height: 120 + MediaQuery.of(context).viewPadding.bottom)),
                ],
              ),
            ),
            if (_upload case final u?)
              Positioned(
                left: 14,
                right: 14,
                bottom: 14 + MediaQuery.of(context).viewPadding.bottom,
                child: FilesUploadCard(
                  s: u,
                  onCancel: u.cancelled ? null : () => setState(() => u.cancelled = true),
                  onOk: () => setState(() => _upload = null),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SnSelectionBar(
                visible: _selecting,
                count: _picked.length,
                busy: _busy,
                onClose: () => setState(_picked.clear),
                onSelectAll: _picked.length < _docs.length ? () => setState(() => _picked.addAll(_docs.map(_idOf))) : null,
                actions: [
                  SnSelAction(icon: SnActIcons.share, label: 'Share', onTap: () => _share(_pickedDocs)),
                  SnSelAction(
                    icon: Icons.folder_zip_outlined,
                    label: 'Zip',
                    onTap: () => _shareZip(ids: _picked.toList()),
                  ),
                  SnSelAction(
                    icon: SnActIcons.move,
                    label: 'Move',
                    onTap: () => _moveDocs(_picked.toList(), filesCount(_picked.length, 'file')),
                  ),
                  SnSelAction(
                    icon: allStarred ? SnActIcons.unstar : SnActIcons.star,
                    label: allStarred ? 'Unstar' : 'Star',
                    onTap: () => _bulkStar(!allStarred),
                  ),
                  SnSelAction(
                    icon: SnActIcons.trash,
                    label: 'Delete',
                    danger: true,
                    onTap: () => _trash(_picked.toList(), filesCount(_picked.length, 'file')),
                  ),
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _banner(bool canPop) {
    final binIcon = Stack(clipBehavior: Clip.none, children: [
      SnBannerButton(label: 'Recycle bin', icon: SnActIcons.bin, showLabel: false, onTap: _openBin),
      if (_trashed > 0)
        Positioned(
          right: -4,
          top: -4,
          child: IgnorePointer(
            child: Container(
              constraints: const BoxConstraints(minWidth: 18),
              height: 18,
              padding: const EdgeInsets.symmetric(horizontal: 5),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: const Color(0xFFDC2626), borderRadius: BorderRadius.circular(999)),
              child: Text(_trashed > 99 ? '99+' : '$_trashed',
                  style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800)),
            ),
          ),
        ),
    ]);
    return SnModuleBanner(
      bleed: true,
      title: moduleName('documents'),
      icon: Icons.folder_rounded,
      // "encrypted" was said here and was not true of the stored files (only
      // of the connection). Says where they are instead.
      subtitle: _loading && _total == 0 ? 'Loading…' : '${filesCount(_total, 'file')} · on your computer',
      colours: SnBannerColours.files,
      onBack: canPop ? () => Navigator.of(context).maybePop() : null,
      actions: [
        SnBannerButton(
          label: 'Download all',
          icon: Icons.download_rounded,
          showLabel: false,
          onTap: () => showDiskPaths(context, _api,
              what: 'file and folder',
              onDownloadAll: () => _shareZip(folderId: 0, name: 'All files ${filesIsoDay(DateTime.now())}')),
        ),
        binIcon,
      ],
      onNew: _newMenu,
      searchHint: 'Search files — even words inside them',
      searchController: _search,
      onSearchChanged: (v) {
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 350), () {
          if (!mounted || v.trim() == _query) return;
          _go(() => _query = v.trim());
        });
      },
      onSearchSubmitted: (v) {
        _debounce?.cancel();
        _go(() => _query = v.trim());
      },
    );
  }

  Widget _chips() {
    final all = _counts.values.fold<int>(0, (a, b) => a + b);
    final shown = <Widget>[];
    final empty = <(FilesCat, Color)>[];
    for (var i = 0; i < _cats.length; i++) {
      final c = _cats[i];
      final tone = kFilesChipTones[i % kFilesChipTones.length];
      final n = _counts[c.key] ?? 0;
      if (n > 0 || _cat == c.key) {
        shown.add(SnChip(
          label: c.label,
          count: n,
          colour: tone,
          selected: _cat == c.key,
          onTap: () => _go(() {
            _cat = _cat == c.key ? '' : c.key;
            _recent = false;
          }),
        ));
      } else {
        empty.add((c, tone));
      }
    }
    return SnChipRow(children: [
      SnChip(
        label: 'All',
        count: all,
        colour: const Color(0xFF0F172A),
        selected: _cat.isEmpty && !_recent && !_starred,
        onTap: () => _go(() {
          _cat = '';
          _recent = false;
          _starred = false;
        }),
      ),
      SnChip(
        label: 'Recent',
        icon: Icons.schedule_rounded,
        colour: const Color(0xFF0284C7),
        selected: _recent,
        onTap: () => _go(() {
          _recent = !_recent;
          _starred = false;
          _cat = '';
        }),
      ),
      SnChip(
        label: 'Starred',
        icon: Icons.star_rounded,
        colour: const Color(0xFFD97706),
        selected: _starred,
        onTap: () => _go(() {
          _starred = !_starred;
          _recent = false;
          _cat = '';
        }),
      ),
      ...shown,
      // Categories with nothing in them yet wait under "More", so the row
      // shows what you actually have.
      if (empty.isNotEmpty)
        SnChip(
          label: 'More',
          icon: Icons.expand_more_rounded,
          colour: const Color(0xFF64748B),
          onTap: () async {
            final key = await showSnMenu<String>(
              context,
              title: 'Other categories',
              subtitle: 'Nothing filed in these yet',
              items: [
                for (final (c, _) in empty) SnMenuItem(label: '${c.emoji}  ${c.label}', hint: '0 files', value: c.key),
              ],
            );
            if (key != null) {
              _go(() {
                _cat = key;
                _recent = false;
                _starred = false;
              });
            }
          },
        ),
    ]);
  }

  Widget _tools() {
    final n = _filter.activeCount;
    final theme = Theme.of(context);
    Widget viewBtn(bool grid, IconData icon, String label) {
      final on = _grid == grid;
      return Semantics(
        button: true,
        selected: on,
        label: label,
        excludeSemantics: true,
        child: Material(
          color: on ? snWash(context, kSnTone, 0.14) : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          child: InkWell(
            borderRadius: BorderRadius.circular(9),
            onTap: () async {
              if (_grid == grid) return;
              setState(() => _grid = grid);
              (await SharedPreferences.getInstance()).setBool(_viewKey, grid);
            },
            child: SizedBox(
              width: 42,
              height: 38,
              child: Icon(icon, size: 19, color: on ? kSnTone : theme.colorScheme.onSurfaceVariant),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 0),
      child: Row(children: [
        SnChip(
          label: n > 0 ? 'Filters · $n' : 'Filters',
          icon: Icons.filter_alt_outlined,
          colour: const Color(0xFF7C3AED),
          selected: n > 0,
          onTap: () async {
            final f = await showFilesFilters(context, _filter);
            if (f != null && f != _filter) _go(() => _filter = f);
          },
        ),
        if (n > 0) ...[
          const SizedBox(width: 4),
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
            onPressed: () => _go(() => _filter = const FilesFilter()),
            child: const Text('Clear'),
          ),
        ],
        const Spacer(),
        Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            border: Border.all(color: theme.colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            viewBtn(false, Icons.view_list_rounded, 'List view'),
            viewBtn(true, Icons.grid_view_rounded, 'Grid view'),
          ]),
        ),
      ]),
    );
  }

  /// Back to the top of Files from anywhere: no search, no filter, no folder.
  void _goHome() => _go(() {
        _search.clear();
        _query = '';
        _cat = '';
        _recent = false;
        _starred = false;
        _folder = 0;
      });

  /// One step up, as the web's Back button (Documents.tsx `goBack`): out of a
  /// search or filter first, otherwise to the parent folder.
  void _goUp() {
    if (_viewing) {
      _go(() {
        _search.clear();
        _query = '';
        _cat = '';
        _recent = false;
        _starred = false;
      });
      return;
    }
    _go(() => _folder = _path.length > 1 ? (_path[_path.length - 2]['id'] as num).toInt() : 0);
  }

  /// Whether Back means "up a level" here rather than "leave Files".
  bool get _canGoUp => _viewing || _path.isNotEmpty;

  /// Where you are (web `.fb-nav`): a Back pill, then the path, with every
  /// step you can tap drawn as a link and the place you are in bold.
  Widget? _crumbs() {
    if (!_canGoUp) return null;
    final theme = Theme.of(context);
    final colour = context.skin.module('documents');
    final faint = theme.colorScheme.onSurfaceVariant;
    final upTo = _viewing
        ? 'all files'
        : _path.length > 1
            ? '${_path[_path.length - 2]['name']}'
            : 'My files';
    Widget sep() => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1),
          child: Icon(Icons.chevron_right_rounded, size: 18, color: faint),
        );
    Widget link(String label, VoidCallback onTap, {Key? key, bool home = false}) => InkWell(
          key: key,
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40, maxWidth: 170),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (home) ...[Icon(Icons.home_outlined, size: 16, color: colour), const SizedBox(width: 4)],
                Flexible(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: colour,
                        decoration: TextDecoration.underline,
                        decorationColor: colour.withValues(alpha: 0.35),
                      )),
                ),
              ]),
            ),
          ),
        );
    Widget here(String label) => ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 200),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: theme.colorScheme.onSurface)),
          ),
        );
    final viewLabel = _query.isNotEmpty
        ? 'Results for “$_query”'
        : _recent
            ? 'Recent'
            : _starred
                ? 'Starred'
                : _catOf(_cat).label;
    return SizedBox(
      key: const ValueKey('files-crumbs'),
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        // Deep paths start scrolled to the end, so the folder you are in shows.
        reverse: true,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Semantics(
              button: true,
              label: 'Back to $upTo',
              excludeSemantics: true,
              child: OutlinedButton.icon(
                key: const ValueKey('files-up'),
                onPressed: _goUp,
                icon: const Icon(Icons.chevron_left_rounded, size: 18),
                label: const Text('Back'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: theme.colorScheme.onSurface,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.fromLTRB(8, 0, 14, 0),
                  minimumSize: const Size(0, 36),
                  shape: const StadiumBorder(),
                  side: BorderSide(color: theme.colorScheme.outlineVariant),
                  textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(width: 8),
            link('My files', _goHome, key: const ValueKey('files-crumb-home'), home: true),
            if (_viewing) ...[
              sep(),
              here(viewLabel),
            ] else
              for (var i = 0; i < _path.length; i++) ...[
                sep(),
                if (i == _path.length - 1)
                  here('${_path[i]['name']}')
                else
                  link('${_path[i]['name']}', () => _go(() => _folder = (_path[i]['id'] as num).toInt())),
              ],
          ]),
        ],
      ),
    );
  }

  List<Widget> _content() {
    if (_loading) return const [SliverFillRemaining(child: SkeletonList())];
    if (_error != null) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(_error!, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton.tonal(onPressed: _load, child: const Text('Try again')),
              ]),
            ),
          ),
        ),
      ];
    }
    if (_docs.isEmpty && _folders.isEmpty) {
      final searching = _viewing || !_filter.isEmpty;
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(color: snWash(context, const Color(0xFF16A34A), 0.14), shape: BoxShape.circle),
                  child: const Icon(Icons.folder_open_rounded, size: 34, color: Color(0xFF15803D)),
                ),
                const SizedBox(height: 14),
                Text(searching ? 'No matches' : 'Nothing here yet',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text(
                  searching
                      ? 'Try another word, or clear the filters.'
                      : 'Scan a bill or upload a PDF — your computer reads the text off it, '
                          'so you can find it later by what it says. Or make a folder to put things in.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
                if (!searching) ...[
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: _newMenu,
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('New'),
                  ),
                ],
              ]),
            ),
          ),
        ),
      ];
    }

    final out = <Widget>[];
    if (_folders.isNotEmpty) {
      out.add(const SliverToBoxAdapter(child: FilesSection('Folders')));
      if (_grid) {
        // Drive's grid: big folders, name underneath, compact.
        out.add(SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 120,
              mainAxisExtent: 112,
              crossAxisSpacing: 4,
              mainAxisSpacing: 4,
            ),
            delegate: SliverChildBuilderDelegate(
              (ctx, i) {
                final f = _folders[i];
                return FilesFolderTile(
                  key: ValueKey('folder-${_idOf(f)}'),
                  folder: f,
                  onTap: () => _openFolder(f),
                  onMore: () => _folderMenu(f),
                );
              },
              childCount: _folders.length,
            ),
          ),
        ));
      } else {
        // Drive's list: folders are rows, above the files.
        final divider = Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.6);
        out.add(SliverList.separated(
          itemCount: _folders.length,
          separatorBuilder: (_, _) => Divider(height: 1, indent: 66, color: divider),
          itemBuilder: (ctx, i) {
            final f = _folders[i];
            return FilesFolderRow(
              key: ValueKey('folder-${_idOf(f)}'),
              folder: f,
              onTap: () => _openFolder(f),
              onMore: () => _folderMenu(f),
            );
          },
        ));
      }
    }
    if (_docs.isNotEmpty) {
      out.add(SliverToBoxAdapter(
        child: FilesSection('Files',
            trailing: Text(filesCount(_docs.length, 'file'),
                style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant))),
      ));
      if (_grid) {
        out.add(SliverPadding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 200,
              childAspectRatio: 0.82,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
            ),
            delegate: SliverChildBuilderDelegate(
              (ctx, i) {
                final d = _docs[i];
                final id = _idOf(d);
                return FilesDocTile(
                  key: ValueKey('doc-$id'),
                  doc: d,
                  subtitle: '${filesShortDate(d['updated_at'] ?? d['created_at'])} · ${filesSize(d['size_bytes'])}',
                  selected: _picked.contains(id),
                  selecting: _selecting,
                  thumbUrl: _thumb(d),
                  headers: _headers,
                  onTap: () => _selecting ? _toggle(id) : _tap(d),
                  onLongPress: () => _toggle(id),
                  onMore: () => _docMenu(d),
                );
              },
              childCount: _docs.length,
            ),
          ),
        ));
      } else {
        if (!_recent) {
          out.add(SliverToBoxAdapter(
            child: FilesSortHeader(sort: _filter.sort, onSort: (s) => _go(() => _filter = _filter.copyWith(sort: s))),
          ));
        }
        final divider = Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.6);
        out.add(SliverList.separated(
          itemCount: _docs.length,
          separatorBuilder: (_, _) => Divider(height: 1, indent: 66, color: divider),
          itemBuilder: (ctx, i) {
            final d = _docs[i];
            final id = _idOf(d);
            return FilesDocRow(
              key: ValueKey('doc-$id'),
              doc: d,
              subtitle: _rowSub(d),
              selected: _picked.contains(id),
              selecting: _selecting,
              thumbUrl: _thumb(d),
              headers: _headers,
              // Once ANYTHING is selected a tap picks rather than opens —
              // mixing the two is how somebody selects four files and loses
              // the lot by tapping the fifth.
              onTap: () => _selecting ? _toggle(id) : _tap(d),
              onLongPress: () => _toggle(id),
              onMore: () => _docMenu(d),
            );
          },
        ));
      }
    }
    return out;
  }
}
