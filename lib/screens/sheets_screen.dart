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
  return 'Can be opened from Drive';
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

  Future<void> _create() async {
    final name = TextEditingController();
    final title = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
            20, 0, 20, 20 + MediaQuery.of(ctx).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('New spreadsheet',
                style: Theme.of(ctx)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
            TextField(
              key: const ValueKey('sheet-new-name'),
              controller: name,
              autofocus: true,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'Name',
                hintText: 'Household budget',
              ),
              onSubmitted: (v) => Navigator.pop(ctx, v),
            ),
            const SizedBox(height: 10),
            Text(
              'It is filed in Drive as an .xlsx, so you can open it in Excel '
              'any time.',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            FilledButton(
              key: const ValueKey('sheet-new-create'),
              onPressed: () => Navigator.pop(ctx, name.text),
              child: const Text('Create and open'),
            ),
          ],
        ),
      ),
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
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Sheets'),
            Text(
              _loading
                  ? 'Loading…'
                  : '$n spreadsheet${n == 1 ? '' : 's'} · edits save as you type',
              style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.appBarTheme.foregroundColor?.withValues(
                      alpha: 0.8)),
            ),
          ],
        ),
      ),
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
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
          children: [
            if (_items.length > 6)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextField(
                  controller: _q,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search spreadsheets',
                  ),
                ),
              ),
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
                          'upload an Excel file in Drive and it appears here.',
                      action: OutlinedButton(
                        onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => const DocumentsScreen())),
                        child: const Text('Open Drive'),
                      ),
                    )
            else
              for (final d in shown) _row(d, colour, theme),
          ],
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
                if (ok)
                  Icon(Icons.edit_outlined, color: colour, size: 20),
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
