/// Sheets — the phone's way in to the spreadsheets, as on the web.
///
/// Every .xlsx and .csv in Drive, newest edit first, plus New. Before this the
/// only door was a long-press on one file in Drive, so on the phone there was
/// no way to find "that Excel file" quickly and no way to start one at all.
/// Mirrors frontend/src/screens/Sheets.tsx: same endpoint, same wording.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/sn_banner.dart';
import '../widgets/sn_menu.dart';
import '../widgets/sn_name_dialog.dart';
import 'documents_screen.dart';
import 'sheet_editor_screen.dart';

/// "just now", "5 min ago", "3 h ago", "yesterday", "12 Nov".
String sheetAgo(String? iso, {DateTime? now}) {
  if (iso == null || iso.isEmpty) return '';
  final t = DateTime.tryParse(iso);
  if (t == null) return '';
  final n = now ?? DateTime.now();
  final s = n.difference(t.toLocal()).inSeconds.clamp(0, 1 << 40);
  if (s < 60) return 'just now';
  if (s < 3600) return '${(s / 60).round()} min ago';
  if (s < 86400) return '${(s / 3600).round()} h ago';
  if (s < 172800) return 'yesterday';
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep',
    'Oct', 'Nov', 'Dec'];
  final l = t.toLocal();
  return '${l.day} ${m[l.month - 1]}';
}

/// Why a spreadsheet cannot be edited here, by extension.
String sheetWhyNot(String ext) {
  final e = ext.toLowerCase();
  if (e == 'xls') return 'Old .xls — save it as .xlsx in Excel to edit it';
  if (e == 'ods' || e == 'numbers') return '.$e — export it as .xlsx to edit it';
  return 'Can be opened from Files';
}

String _size(num? b) {
  if (b == null || b <= 0) return '';
  if (b < 1024) return '${b.toInt()} B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
  return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
}

class SheetsScreen extends StatefulWidget {
  const SheetsScreen({super.key});

  @override
  State<SheetsScreen> createState() => _SheetsScreenState();
}

class _SheetsScreenState extends State<SheetsScreen> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  String? _error;
  final _q = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
    _q.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await context.read<Session>().api.get('/api/sheets');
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
                'spreadsheets can be edited here.'
            : e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Spreadsheets could not be loaded. Pull down to try again.';
      });
    }
  }

  Future<void> _edit(Map<String, dynamic> d) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => SheetEditorScreen(
        api: context.read<Session>().api,
        id: (d['id'] as num).toInt(),
        title: '${d['title'] ?? 'Spreadsheet'}',
      ),
    ));
    if (changed == true && mounted) _load();
  }

  /// `.sheets-band` — teal (web --fb1/--fb2/--fb3/--fbt).
  static const _band = SnBannerColours(Color(0xFF0F766E), Color(0xFF0D9488), Color(0xFF2DD4BF), Color(0xFF0F766E));

  void _openFiles() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DocumentsScreen()));

  /// A spreadsheet is a file, so removing one sends it to the Files recycle
  /// bin, where it can be restored (web Sheets.tsx `trash`).
  Future<void> _trash(Map<String, dynamic> d) async {
    final ok = await showSnConfirm(
      context,
      title: 'Move to recycle bin?',
      message: '“${d['title'] ?? 'Spreadsheet'}” goes to the Files recycle bin, where it can be restored.',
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
      title: 'New spreadsheet',
      label: 'Spreadsheet name',
      placeholder: 'Household budget',
      cta: 'Create and open',
      allowSame: true,
      icon: SnNameKind.sheet.icon,
      iconBg: const Color(0xFFCCFBF1),
      iconFg: const Color(0xFF0D9488),
      tone: _band.c2,
      hint: 'Saved in Files as an .xlsx you can open in Excel',
    );
    if (title == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final r = await context.read<Session>().api.post('/api/sheets', {
        'title': title.trim().isEmpty ? 'Untitled spreadsheet' : title.trim(),
      });
      final item = Map<String, dynamic>.from((r as Map)['item'] as Map);
      if (!mounted) return;
      await _edit(item);
      if (mounted) _load();
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(
          content: Text('The spreadsheet could not be created.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colour = context.skin.module('sheets');
    final q = _q.text.trim().toLowerCase();
    final shown = q.isEmpty
        ? _items
        : [
            for (final d in _items)
              if ('${d['title'] ?? ''}'.toLowerCase().contains(q)) d
          ];
    final n = _items.length;

    return Scaffold(
      floatingActionButton: _error == null
          ? FloatingActionButton.extended(
              key: const ValueKey('sheet-new'),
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
            // The same banner as Files and Media, in teal (web `.sheets-band`).
            SnModuleBanner(
              key: const ValueKey('module-banner'),
              bleed: true,
              title: 'Sheets',
              icon: Icons.table_chart_outlined,
              subtitle: _loading ? 'Loading…' : '$n spreadsheet${n == 1 ? '' : 's'} · saves as you type',
              colours: _band,
              onBack: Navigator.of(context).canPop() ? () => Navigator.of(context).maybePop() : null,
              onNew: _error == null ? _create : null,
              actions: [
                SnBannerButton(label: 'Files', icon: SnActIcons.folder, onTap: _openFiles, showLabel: false),
              ],
              searchHint: 'Search spreadsheets',
              searchController: _q,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_loading)
              const Padding(
                padding: EdgeInsets.only(top: 80),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              _Empty(icon: Icons.cloud_off_outlined, text: _error!)
            else if (shown.isEmpty)
              q.isNotEmpty
                  ? const _Empty(
                      icon: Icons.search_off, text: 'Nothing matches that.')
                  : _Empty(
                      icon: Icons.table_chart_outlined,
                      text: 'No spreadsheets yet.\n\nTap New to start one, or '
                          'upload an Excel file in Files and it appears here.',
                      action: OutlinedButton(
                        onPressed: _openFiles,
                        child: const Text('Open Files'),
                      ),
                    )
            else
              for (final d in shown) _row(d, colour, theme),
              ]),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _row(Map<String, dynamic> d, Color colour, ThemeData theme) {
    final ok = d['sheet_editable'] == true;
    final ext = '${d['ext'] ?? ''}'.toLowerCase();
    final valuesOnly = ext == 'csv' || ext == 'tsv';
    final size = _size(d['size_bytes'] as num?);
    final sub = [
      ok
          ? 'Edited ${sheetAgo('${d['updated_at'] ?? d['created_at'] ?? ''}')}'
          : sheetWhyNot(ext),
      if (size.isNotEmpty) size,
      if (valuesOnly) 'values only',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          key: ValueKey('sheet-row-${d['id']}'),
          borderRadius: BorderRadius.circular(16),
          onTap: ok
              ? () => _edit(d)
              : () => ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(sheetWhyNot(ext)))),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: ok
                        ? colour
                        : theme.colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    ext.toUpperCase(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 11.5,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${d['title'] ?? 'Spreadsheet'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        sub,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                SnMoreButton<String>(
                  tooltip: 'Actions for ${d['title'] ?? 'spreadsheet'}',
                  icon: Icons.more_vert_rounded,
                  title: '${d['title'] ?? 'Spreadsheet'}',
                  items: [
                    ok ? SnMenuItem(label: 'Open', icon: SnActIcons.edit, onTap: () => _edit(d)) : null,
                    SnMenuItem(label: 'Show in Files', icon: SnActIcons.folder, onTap: _openFiles),
                    SnMenuItem(
                      label: 'Move to recycle bin',
                      icon: SnActIcons.trash,
                      danger: true,
                      onTap: () => _trash(d),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.text, this.action});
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
