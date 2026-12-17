/// Docs — the phone's way in to Word documents, as on the web.
///
/// Every .docx (and, listed with the reason, .doc/.odt/.rtf) in Files, newest
/// edit first, plus starters and New. Mirrors frontend/src/screens/Docs.tsx:
/// same endpoint (/api/docs), same wording. Editing opens the web editor in
/// the same web view Sheets uses (SheetEditorScreen with kind 'doc').
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/file_tint.dart';
import '../widgets/sn_banner.dart';
import '../widgets/sn_menu.dart';
import '../widgets/sn_name_dialog.dart';
import 'documents_screen.dart';
import 'sheet_editor_screen.dart';
import 'sheets_screen.dart' show sheetAgo, sortSheets;

/// Why a document cannot be edited here, by extension.
String docWhyNot(String ext) {
  final e = ext.toLowerCase();
  if (e == 'doc') return 'Old .doc — save it as .docx in Word to edit it';
  if (e == 'odt' || e == 'rtf') return '.$e — save it as .docx to edit it';
  return 'Can be opened from Files';
}

String _size(num? b) {
  if (b == null || b <= 0) return '';
  if (b < 1024) return '${b.toInt()} B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
  return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
}

/// Starter documents; the server builds each (backend docfile.TEMPLATES).
const docStarters = <(String, String)>[
  ('letter', 'Letter'),
  ('resume', 'Resume'),
  ('meeting', 'Meeting notes'),
  ('report', 'Report'),
  ('leave', 'Leave application'),
  ('todo', 'To-do list'),
];

class DocsScreen extends StatefulWidget {
  const DocsScreen({super.key, this.debugItems, this.debugGrid});

  /// Tests only: draw these rows instead of asking the server, in this layout.
  final List<Map<String, dynamic>>? debugItems;
  final bool? debugGrid;

  @override
  State<DocsScreen> createState() => _DocsScreenState();
}

class _DocsScreenState extends State<DocsScreen> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  String? _error;
  final _q = TextEditingController();
  // The server's answer for a search: it reads what is inside each file and
  // forgives word order and typos. Until it answers, the title filter stands in.
  List<Map<String, dynamic>>? _found;
  String _foundFor = '';
  Timer? _searchSoon;
  String _sort = 'edited';
  bool _grid = false;
  String _busy = '';

  @override
  void initState() {
    super.initState();
    _q.addListener(() {
      setState(() {});
      _searchSoon?.cancel();
      if (widget.debugItems == null && _q.text.trim().isNotEmpty) {
        _searchSoon = Timer(const Duration(milliseconds: 300), _search);
      }
    });
    if (widget.debugItems != null) {
      _items = widget.debugItems!;
      _loading = false;
      _grid = widget.debugGrid ?? false;
      return;
    }
    _load();
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      setState(() {
        _sort = p.getString('docs.sort') ?? 'edited';
        _grid = p.getBool('docs.grid') ?? false;
      });
    });
  }

  void _setSort(String v) {
    setState(() => _sort = v);
    SharedPreferences.getInstance().then((p) => p.setString('docs.sort', v));
  }

  void _setGrid(bool v) {
    setState(() => _grid = v);
    SharedPreferences.getInstance().then((p) => p.setBool('docs.grid', v));
  }

  Future<void> _fromStarter(String key) async {
    if (_busy.isNotEmpty) return;
    setState(() => _busy = key);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final r = await context.read<Session>().api.post('/api/docs', {'template': key});
      final item = Map<String, dynamic>.from((r as Map)['item'] as Map);
      if (!mounted) return;
      setState(() => _busy = '');
      await _edit(item);
      if (mounted) _load();
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('The document could not be created.')));
    } finally {
      if (mounted && _busy.isNotEmpty) setState(() => _busy = '');
    }
  }

  void _open(Map<String, dynamic> d) {
    if (d['doc_editable'] == true) {
      _edit(d);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(docWhyNot('${d['ext'] ?? ''}'))));
    }
  }

  String _abs(String u) => u.startsWith('http') ? u : '${context.read<Session>().baseUrl ?? ''}$u';
  Map<String, String>? get _headers {
    final t = context.read<Session>().api.token;
    return t == null ? null : {'Authorization': 'Bearer $t'};
  }

  @override
  void dispose() {
    _searchSoon?.cancel();
    _q.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final needle = _q.text.trim();
    if (needle.isEmpty) return;
    try {
      final d = await context.read<Session>().api.get('/api/docs', {'q': needle});
      final list = (d is Map ? d['items'] : null) as List? ?? const [];
      if (!mounted || _q.text.trim() != needle) return;
      setState(() {
        _found = [for (final x in list) Map<String, dynamic>.from(x as Map)];
        _foundFor = needle.toLowerCase();
      });
    } catch (_) {
      // An older server has no search here: the title filter still answers.
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await context.read<Session>().api.get('/api/docs');
      final list = (d is Map ? d['items'] : null) as List? ?? const [];
      if (!mounted) return;
      setState(() {
        _items = [for (final x in list) Map<String, dynamic>.from(x as Map)];
        _loading = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.status == 404
            ? 'Your SafeNest on the computer needs updating before '
                'documents can be edited here.'
            : e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Documents could not be loaded. Pull down to try again.';
      });
    }
  }

  Future<void> _edit(Map<String, dynamic> d) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => SheetEditorScreen(
        api: context.read<Session>().api,
        id: (d['id'] as num).toInt(),
        title: '${d['title'] ?? 'Document'}',
        kind: 'doc',
      ),
    ));
    if (changed == true && mounted) _load();
  }

  /// `.docs-band` — blue (web --fb1/--fb2/--fb3/--fbt).
  static const _band = SnBannerColours(Color(0xFF1D4ED8), Color(0xFF4F46E5), Color(0xFF7C3AED), Color(0xFF4338CA));

  void _openFiles() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DocumentsScreen()));

  /// A document is a file, so removing one sends it to the Files recycle
  /// bin, where it can be restored (web Docs.tsx `trash`).
  Future<void> _trash(Map<String, dynamic> d) async {
    final ok = await showSnConfirm(
      context,
      title: 'Move to recycle bin?',
      message: '“${d['title'] ?? 'Document'}” goes to the Files recycle bin, where it can be restored.',
      confirmLabel: 'Move to bin',
      tone: _band.c2,
    );
    if (!ok || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await context.read<Session>().api.delete('/api/documents/${d['id']}');
      if (!mounted) return;
      setState(() => _items.removeWhere((x) => x['id'] == d['id']));
      messenger.showSnackBar(const SnackBar(content: Text('Moved to recycle bin')));
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _create() async {
    final title = await showSnNameDialog(
      context,
      title: 'New document',
      label: 'Document name',
      placeholder: 'Rent agreement',
      cta: 'Create and open',
      allowSame: true,
      icon: Icons.description_outlined,
      iconBg: const Color(0xFFDBEAFE),
      iconFg: const Color(0xFF1D4ED8),
      tone: _band.c2,
      hint: 'Saved in Files as a .docx you can open in Word',
    );
    if (title == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final r = await context.read<Session>().api.post('/api/docs', {
        'title': title.trim().isEmpty ? 'Untitled document' : title.trim(),
      });
      final item = Map<String, dynamic>.from((r as Map)['item'] as Map);
      if (!mounted) return;
      await _edit(item);
      if (mounted) _load();
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(
          content: Text('The document could not be created.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colour = context.skin.module('docs');
    final q = _q.text.trim().toLowerCase();
    final shown = sortSheets(
        q.isEmpty
            ? _items
            : _found != null && _foundFor == q
                ? _found!
                : [
                for (final d in _items)
                  if ('${d['title'] ?? ''}'.toLowerCase().contains(q)) d
              ],
        _sort);
    final recent = q.isEmpty && _items.length > 4 ? _items.take(4).toList() : const <Map<String, dynamic>>[];
    final n = _items.length;

    return Scaffold(
      floatingActionButton: _error == null
          ? FloatingActionButton.extended(
              key: const ValueKey('doc-new'),
              backgroundColor: colour,
              foregroundColor: Colors.white,
              onPressed: _create,
              icon: const Icon(Icons.add),
              label: const Text('New'),
            )
          : null,
      body: SnBandSafeArea(
        colours: _band,
        bottom: false,
        child: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 110),
          children: [
            // The same banner as Files and Media, in blue (web `.docs-band`).
            SnModuleBanner(
              key: const ValueKey('module-banner'),
              bleed: true,
              title: 'Docs',
              icon: Icons.description_outlined,
              subtitle: _loading ? 'Loading…' : '$n document${n == 1 ? '' : 's'} · saves as you type',
              colours: _band,
              onBack: Navigator.of(context).canPop() ? () => Navigator.of(context).maybePop() : null,
              onNew: _error == null ? _create : null,
              actions: [
                SnBannerButton(label: 'Files', icon: SnActIcons.folder, onTap: _openFiles, showLabel: false),
              ],
              searchHint: 'Search documents',
              searchController: _q,
            ),
            if (_error == null && !_loading)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: _label(theme, 'Start new'),
              ),
            if (_error == null && !_loading)
              SizedBox(
                height: 104,
                child: ListView(
                  key: const ValueKey('doc-starters'),
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
                  children: [
                    StarterTile(colour: tintAt(1), glyph: '+', label: 'Blank', onTap: _busy.isEmpty ? _create : null),
                    for (final (i, t) in docStarters.indexed)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: StarterTile(
                          key: ValueKey('doc-starter-${t.$1}'),
                          colour: tintAt(i + 2),
                          glyph: starterGlyph[t.$1] ?? '•',
                          label: _busy == t.$1 ? 'Creating…' : t.$2,
                          onTap: _busy.isEmpty ? () => _fromStarter(t.$1) : null,
                        ),
                      ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_loading)
              const Padding(
                padding: EdgeInsets.only(top: 80),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              _DocsEmpty(icon: Icons.cloud_off_outlined, text: _error!)
            else if (shown.isEmpty)
              q.isNotEmpty
                  ? const _DocsEmpty(
                      icon: Icons.search_off, text: 'Nothing matches that.')
                  : _DocsEmpty(
                      icon: Icons.description_outlined,
                      text: 'No documents yet.\n\nTap New to start one, or '
                          'upload a Word file in Files and it appears here.',
                      action: OutlinedButton(
                        onPressed: _openFiles,
                        child: const Text('Open Files'),
                      ),
                    )
            else ...[
              if (recent.isNotEmpty) ...[
                _label(theme, 'Recent'),
                SizedBox(
                  height: 150,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: recent.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (_, i) => SizedBox(width: 150, child: _card(recent[i], colour, theme, small: true)),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              _tools(theme, colour, q.isEmpty ? 'All documents' : '${shown.length} found'),
              const SizedBox(height: 8),
              if (_grid)
                for (var i = 0; i < shown.length; i += 2)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: IntrinsicHeight(
                      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Expanded(child: _card(shown[i], colour, theme)),
                        const SizedBox(width: 10),
                        Expanded(child: i + 1 < shown.length ? _card(shown[i + 1], colour, theme) : const SizedBox()),
                      ]),
                    ),
                  )
              else
                _listBox(shown, colour, theme),
            ],
              ]),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _label(ThemeData theme, String t) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(t.toUpperCase(),
            style: theme.textTheme.labelSmall?.copyWith(
                letterSpacing: 0.8, fontWeight: FontWeight.w800, color: theme.colorScheme.onSurfaceVariant)),
      );

  Widget _tools(ThemeData theme, Color colour, String label) {
    const sorts = {'edited': 'Last edited', 'name': 'Name', 'size': 'Size'};
    return Row(children: [
      Expanded(child: _label(theme, label)),
      PopupMenuButton<String>(
        key: const ValueKey('doc-sort'),
        tooltip: 'Sort',
        initialValue: _sort,
        onSelected: _setSort,
        itemBuilder: (_) => [for (final e in sorts.entries) PopupMenuItem(value: e.key, child: Text(e.value))],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(sorts[_sort] ?? 'Last edited', style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600)),
            const Icon(Icons.arrow_drop_down, size: 18),
          ]),
        ),
      ),
      const SizedBox(width: 8),
      Container(
        key: const ValueKey('doc-layout'),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final g in const [false, true])
            Semantics(
              button: true,
              selected: _grid == g,
              label: g ? 'Grid' : 'List',
              child: InkWell(
                onTap: () => _setGrid(g),
                child: Container(
                  width: 38,
                  height: 32,
                  color: _grid == g ? colour : null,
                  alignment: Alignment.center,
                  child: Icon(g ? Icons.grid_view_rounded : Icons.view_list_rounded,
                      size: 18, color: _grid == g ? Colors.white : theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ),
        ]),
      ),
    ]);
  }

  Widget _badge(Map<String, dynamic> d, Color colour, ThemeData theme, {double size = 40}) {
    final ok = d['doc_editable'] == true;
    final ext = '${d['ext'] ?? ''}';
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: ok ? colour : theme.colorScheme.outlineVariant,
        borderRadius: BorderRadius.circular(size * 0.26),
      ),
      child: Text(ext.toUpperCase(),
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: size * 0.22)),
    );
  }

  List<SnMenuItem<String>?> _menu(Map<String, dynamic> d) => [
        d['doc_editable'] == true ? SnMenuItem(label: 'Open', icon: SnActIcons.edit, onTap: () => _edit(d)) : null,
        SnMenuItem(label: 'Show in Files', icon: SnActIcons.folder, onTap: _openFiles),
        SnMenuItem(label: 'Move to recycle bin', icon: SnActIcons.trash, danger: true, onTap: () => _trash(d)),
      ];

  /// A card with a picture of the document's first page (drawn by the server).
  Widget _card(Map<String, dynamic> d, Color colour, ThemeData theme, {bool small = false}) {
    final pv = d['preview_url'];
    final ok = d['doc_editable'] == true;
    final size = _size(d['size_bytes'] as num?);
    final sub = [
      ok ? sheetAgo('${d['updated_at'] ?? d['created_at'] ?? ''}') : docWhyNot('${d['ext'] ?? ''}'),
      if (!small && size.isNotEmpty) size,
    ].join(' · ');
    final tc = tintFor('${d['folder_name'] ?? ''}'.trim());
    final fallback = Container(color: tintWash(tc, theme.colorScheme.surface, 0.12), alignment: Alignment.center,
        child: _badge(d, tc, theme, size: 34));
    return Material(
      key: ValueKey('doc-card-${d['id']}'),
      color: tintWash(tc, theme.colorScheme.surface),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: tc.withValues(alpha: 0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(d),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(height: 5, color: tc),
          AspectRatio(
            aspectRatio: small ? 376 / 200 : 376 / 240,
            child: pv == null
                ? fallback
                : Image.network(_abs('$pv'),
                    headers: _headers,
                    fit: BoxFit.cover,
                    alignment: Alignment.topLeft,
                    errorBuilder: (_, _, _) => fallback),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 7, 0, 6),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${d['title'] ?? 'Document'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  Text(sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: tintInk(tc), fontWeight: FontWeight.w600)),
                ]),
              ),
              SnMoreButton<String>(
                tooltip: 'Actions for ${d['title'] ?? 'document'}',
                icon: Icons.more_vert_rounded,
                title: '${d['title'] ?? 'Document'}',
                items: _menu(d),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  /// Every document as one compact list: name, then folder · size · when.
  /// Every file as its own row, tinted by its folder and numbered.
  Widget _listBox(List<Map<String, dynamic>> shown, Color colour, ThemeData theme) {
    return Column(children: [
      for (var i = 0; i < shown.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _row(shown[i], i + 1, theme),
        ),
    ]);
  }

  Widget _row(Map<String, dynamic> d, int no, ThemeData theme) {
    final ok = d['doc_editable'] == true;
    final ext = '${d['ext'] ?? ''}'.toLowerCase();
    final size = _size(d['size_bytes'] as num?);
    final folder = '${d['folder_name'] ?? ''}'.trim();
    final sub = [
      folder.isEmpty ? 'My files' : folder,
      if (size.isNotEmpty) size,
      ok ? sheetAgo('${d['updated_at'] ?? d['created_at'] ?? ''}') : docWhyNot(ext),
    ].join(' · ');
    final tc = tintFor(folder);
    return Material(
      color: tintWash(tc, theme.colorScheme.surface),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: tc.withValues(alpha: 0.28)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
      key: ValueKey('doc-row-${d['id']}'),
      onTap: () => _open(d),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 9, 0, 9),
        child: Row(children: [
          SizedBox(
            width: 26,
            child: Text('$no',
                textAlign: TextAlign.center,
                style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800, color: theme.colorScheme.onSurfaceVariant)),
          ),
          const SizedBox(width: 6),
          _badge(d, tc, theme, size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${d['title'] ?? 'Document'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700, color: ok ? null : theme.colorScheme.onSurfaceVariant)),
              const SizedBox(height: 1),
              Text(sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: tintInk(tc), fontWeight: FontWeight.w600)),
            ]),
          ),
          SnMoreButton<String>(
            tooltip: 'Actions for ${d['title'] ?? 'document'}',
            icon: Icons.more_vert_rounded,
            title: '${d['title'] ?? 'Document'}',
            items: _menu(d),
          ),
        ]),
      ),
      ),
    );
  }
}

class _DocsEmpty extends StatelessWidget {
  const _DocsEmpty({required this.icon, required this.text, this.action});
  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 70),
      child: Column(
        children: [
          Icon(icon, size: 48, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(height: 14),
          Text(text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    );
  }
}
