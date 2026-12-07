/// The Files recycle bin — the phone port of the web's `DocTrash` over the
/// shared `BinView` (here [SnBinView]): a slate banner with the count,
/// Restore all and Empty bin, then each file with Restore and Delete forever.
///
/// WHY THE PHONE NEEDS IT. Deleting on the phone put a document here; if the
/// bin could not be reached from the phone, a mis-tap on a passport scan
/// looked permanent to the person who made it.
///
/// RESTORE AND DELETE ARE NOT SYMMETRICAL. Restore is one tap and loses
/// nothing. Delete forever removes the row and its stored files — usually the
/// only copy — so it asks, naming the file; emptying asks with the count,
/// because "Empty" over a list scrolled to the top does not look like forty
/// documents. Both confirmations live in [SnBinView].
///
/// AN UNREACHABLE COMPUTER IS NOT AN EMPTY BIN. A failed request shows the
/// error and Try again, never "The bin is empty".
library;

import 'package:flutter/material.dart';

import '../api.dart';
import '../widgets/files_kit.dart';
import '../widgets/sn_banner.dart';
import '../widgets/sn_bin.dart';

class DocTrashScreen extends StatefulWidget {
  const DocTrashScreen({super.key, required this.api});
  final Api api;

  @override
  State<DocTrashScreen> createState() => _DocTrashScreenState();
}

class _DocTrashScreenState extends State<DocTrashScreen> {
  List<Map<String, dynamic>>? _items;
  String? _error;

  /// Whether anything changed, so the list behind knows to reload.
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await widget.api.get('/api/documents/trash');
      if (!mounted) return;
      setState(() {
        _items = [
          for (final e in ((r is Map ? r['items'] : null) as List? ?? const []))
            if (e is Map) Map<String, dynamic>.from(e),
        ];
        _error = null;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _error = e.status == 404 ? 'Your computer needs its SafeNest updated for this.' : e.message);
    }
  }

  void _say(String msg) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _drop(int id) {
    if (!mounted) return;
    setState(() => _items = _items?.where((d) => (d['id'] as num).toInt() != id).toList());
  }

  void _back() => Navigator.of(context).pop(_changed);

  Widget _thumb(Map d) {
    final tint = filesTint(d);
    return Container(
      color: tint.withValues(alpha: 0.12),
      alignment: Alignment.center,
      child: Icon(filesIcon(d), color: tint, size: 22),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        body: SnBandSafeArea(
            colours: SnBannerColours.bin, bottom: false, child: _error != null ? _errorView() : _bin()),
      ),
    );
  }

  Widget _bin() {
    final items = _items;
    return SnBinView<int>(
      bleed: true,
      title: 'Recycle bin',
      noun: 'file',
      onBack: _back,
      onRefresh: _load,
      items: items == null
          ? null
          : [
              for (final d in items)
                SnBinItem<int>(
                  id: (d['id'] as num).toInt(),
                  title: '${d['title'] ?? 'Document'}',
                  subtitle: filesTypeName(d['ext']),
                  size: filesSize(d['size_bytes']) == '—' ? null : filesSize(d['size_bytes']),
                  deletedLabel: '${d['trashed_fmt'] ?? ''}'.trim().isEmpty ? null : 'Deleted ${d['trashed_fmt']}',
                  thumb: _thumb(d),
                ),
            ],
      onRestore: (id) async {
        await widget.api.post('/api/documents/$id/restore', const {});
        _changed = true;
        _drop(id);
        _say('Restored');
      },
      onDeleteForever: (id) async {
        await widget.api.delete('/api/documents/$id/permanent');
        _changed = true;
        _drop(id);
        _say('Deleted forever');
      },
      onRestoreAll: () async {
        final ids = [for (final d in _items ?? const <Map<String, dynamic>>[]) (d['id'] as num).toInt()];
        final r = await widget.api.post('/api/documents/bulk', {'ids': ids, 'action': 'restore'});
        _changed = true;
        if (!mounted) return;
        setState(() => _items = []);
        _say('${(r is Map ? (r['changed'] as num?)?.toInt() : null) ?? ids.length} restored');
      },
      onEmpty: () async {
        final r = await widget.api.post('/api/documents/trash/empty', const {});
        _changed = true;
        final n = (r is Map ? (r['deleted'] as num?)?.toInt() : null) ?? 0;
        if (!mounted) return;
        setState(() => _items = []);
        _say('Deleted ${filesCount(n, 'file')} forever');
      },
    );
  }

  Widget _errorView() => ListView(padding: EdgeInsets.zero, children: [
        SnModuleBanner(
          bleed: true,
          title: 'Recycle bin',
          icon: Icons.delete_outline_rounded,
          subtitle: 'Could not load',
          colours: SnBannerColours.bin,
          onBack: _back,
        ),
        Padding(
          padding: const EdgeInsets.all(30),
          child: Column(children: [
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 14),
            FilledButton.tonal(
              onPressed: () {
                setState(() {
                  _error = null;
                  _items = null;
                });
                _load();
              },
              child: const Text('Try again'),
            ),
          ]),
        ),
      ]);
}
