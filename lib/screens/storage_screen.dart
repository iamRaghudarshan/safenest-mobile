/// How much room your records take, and where they are kept.
///
/// Left out of the phone at first, on the rule that things which CONFIGURE the
/// machine are done at the machine. That rule still holds — you cannot move the
/// records folder from here, and should not be able to. But it was applied to
/// the wrong half: reading how much space photos take, and being told which
/// drive they live on, configures nothing. It is exactly what someone wants to
/// know from a phone, usually right before backing up a few hundred more.
///
/// So this screen answers and never changes. Moving the folder stays on the
/// computer, where the app can stop, copy and verify without a phone losing its
/// connection halfway through.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../session.dart';
import '../theme.dart';

String formatBytes(num b) {
  if (b <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = b.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  // No decimal on bytes and kilobytes — "1.4 KB" reads as false precision for
  // something that changes every time a thumbnail is written.
  return i <= 1 ? '${v.round()} ${units[i]}' : '${v.toStringAsFixed(1)} ${units[i]}';
}

const _moduleLabels = <String, String>{
  'gallery': 'Media',
  'documents': 'Files',
  'avatars': 'Profile pictures',
  'partial': 'Uploads in progress',
  'records': 'Records',
};

const _moduleIcons = <String, IconData>{
  'gallery': Icons.photo_library_outlined,
  'documents': Icons.description_outlined,
  'avatars': Icons.account_circle_outlined,
  'partial': Icons.hourglass_bottom_outlined,
  'records': Icons.storage_rounded,
};

/// The same colour per kind as the web app's Storage section.
const _kindTints = <String, Color>{
  'gallery': Color(0xFF2457E6),
  'documents': Color(0xFF1F9D74),
  'records': Color(0xFFE08A1E),
  'avatars': Color(0xFF7C4DDB),
  'partial': Color(0xFFC2417A),
};

class _Kind {
  const _Kind(this.key, this.bytes, this.files);
  final String key;
  final int bytes;

  /// -1 for records, which are rows rather than files.
  final int files;
}

class StorageScreen extends StatefulWidget {
  const StorageScreen({super.key, this.appName = 'the app'});

  /// The brand name, passed in rather than hard-coded. A renamed copy that
  /// still says "SafeNest" in one sentence is exactly the half-rebranding the
  /// branding system exists to prevent.
  final String appName;
  @override
  State<StorageScreen> createState() => _StorageScreenState();
}

class _StorageScreenState extends State<StorageScreen> {
  Map<String, dynamic>? _storage;
  Map<String, dynamic>? _location;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = _storage == null);
    final api = context.read<Session>().api;
    try {
      // Both at once, and the location is allowed to fail on its own: an
      // installation run from its own folder answers it with an explanation
      // rather than a path, and an older server may not have the endpoint at
      // all. Neither is a reason to show nothing.
      final r = await Future.wait([
        api.get('/api/system/storage'),
        api.get('/api/system/records-location').catchError((_) => <String, dynamic>{}),
      ]);
      if (!mounted) return;
      setState(() {
        _storage = (r[0] as Map).cast<String, dynamic>();
        _location = (r[1] as Map?)?.cast<String, dynamic>();
        _loading = false;
        _error = null;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Storage')),
      body: RefreshIndicator(onRefresh: _load, child: _body()),
    );
  }

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return ListView(children: [
        const SizedBox(height: 80),
        Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(children: [
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: _load, child: const Text('Try again')),
            ]),
          ),
        ),
      ]);
    }

    final mine = (_storage?['mine'] as Map?)?.cast<String, dynamic>() ?? {};
    // An administrator is answered for the whole computer (`server`), the way
    // the web app's Storage section is. This screen used to read only `mine`,
    // so the admin of a 17.6 GB installation was told "6.3 MB".
    final server = (_storage?['server'] as Map?)?.cast<String, dynamic>();
    final scope = server ?? mine;
    final modules = (scope['modules'] as Map?)?.cast<String, dynamic>() ?? {};
    final dbBytes = server == null ? 0 : ((_storage?['database'] ?? 0) as num).toInt();
    final total = ((scope['bytes'] ?? 0) as num).toInt() + dbBytes;
    final totalFiles = ((scope['files'] ?? 0) as num).toInt();
    final mineBytes = ((mine['bytes'] ?? 0) as num).toInt();

    // Largest first. A list in whatever order the server happened to build it
    // buries the one thing worth acting on.
    final kinds = <_Kind>[
      for (final e in modules.entries)
        if ((((e.value as Map)['bytes'] ?? 0) as num) > 0)
          _Kind(e.key, (((e.value as Map)['bytes'] ?? 0) as num).toInt(),
              (((e.value as Map)['files'] ?? 0) as num).toInt()),
      if (dbBytes > 0) _Kind('records', dbBytes, -1),
    ]..sort((a, b) => b.bytes.compareTo(a.bytes));

    return ListView(
      padding: const EdgeInsets.only(bottom: 28),
      children: [
        _totalCard(total, totalFiles, kinds,
            everyone: server != null, mineBytes: mineBytes),
        _driveCard(),
        // Sits with storage rather than under settings: "is everything still
        // there?" is the same question as "what is on the disk", and it is
        // where somebody already is when a tile looks broken.
        ReconcileCard(api: context.read<Session>().api, everyone: server != null),
        _locationSection(),
      ],
    );
  }

  Widget _sectionTitle(String s) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 8),
        child: Text(s,
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );

  /// The total, one bar coloured by kind, and a pastel tile per kind — the
  /// same picture as the web app's Storage section (option A, 14 Dec 2026).
  Widget _totalCard(int total, int files, List<_Kind> kinds,
      {required bool everyone, required int mineBytes}) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(kRadius),
          boxShadow: softShadow(dark),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(everyone ? 'Stored on your computer' : 'Your records',
              style: TextStyle(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(formatBytes(total),
              key: const Key('storage-total'),
              style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(
              '$files file${files == 1 ? '' : 's'}'
              '${everyone ? ' · yours ${formatBytes(mineBytes)}' : ''}',
              style: theme.textTheme.bodySmall),
          if (total > 0 && kinds.isNotEmpty) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                height: 10,
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (var i = 0; i < kinds.length; i++) ...[
                    if (i > 0) const SizedBox(width: 2),
                    // A floor, so a 33 KB slice beside 17 GB of photos is still
                    // a visible sliver of its colour rather than nothing.
                    Expanded(
                      flex: ((kinds[i].bytes / total) * 1000).round().clamp(8, 1000),
                      child: ColoredBox(color: _tint(kinds[i].key)),
                    ),
                  ],
                ]),
              ),
            ),
          ],
          const SizedBox(height: 12),
          if (kinds.isEmpty)
            const Text('Nothing stored yet.')
          else
            LayoutBuilder(builder: (context, c) {
              final w = (c.maxWidth - 10) / 2;
              return Wrap(spacing: 10, runSpacing: 10, children: [
                for (final k in kinds)
                  SizedBox(width: w, child: _tile(k, total)),
              ]);
            }),
        ]),
      ),
    );
  }

  static Color _tint(String key) => _kindTints[key] ?? kBrand;

  String _pct(int bytes, int total) {
    if (total <= 0 || bytes <= 0) return '';
    final s = bytes / total;
    if (s < 0.01) return 'under 1%';
    if (bytes < total && s > 0.99) return 'over 99%';
    return '${(s * 100).round()}%';
  }

  Widget _tile(_Kind k, int total) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tint = _tint(k.key);
    final label = _moduleLabels[k.key] ??
        (k.key.isEmpty ? k.key : k.key[0].toUpperCase() + k.key.substring(1));
    final pct = _pct(k.bytes, total);
    final what = k.files < 0
        ? 'Expenses and the rest'
        : '${k.files} file${k.files == 1 ? '' : 's'}';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: dark ? 0.20 : 0.10),
        borderRadius: BorderRadius.circular(kRadiusSm + 4),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          height: 30,
          width: 30,
          decoration: BoxDecoration(
              color: tint, borderRadius: BorderRadius.circular(kRadiusSm)),
          child: Icon(_moduleIcons[k.key] ?? Icons.folder_outlined,
              size: 17, color: Colors.white),
        ),
        const SizedBox(height: 8),
        Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
        Text(formatBytes(k.bytes),
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        const SizedBox(height: 2),
        Text(pct.isEmpty ? what : '$what · $pct',
            maxLines: 2,
            style: TextStyle(
                fontSize: 11,
                color: dark ? tint.withValues(alpha: 0.95) : Color.lerp(tint, Colors.black, 0.25))),
      ]),
    );
  }

  /// Free space on the computer's drive, as a ring of how full it is.
  Widget _driveCard() {
    final disk = (_storage?['disk'] as Map?)?.cast<String, dynamic>();
    final free = ((disk?['free'] ?? 0) as num).toInt();
    final size = ((disk?['total'] ?? 0) as num).toInt();
    if (size <= 0) return const SizedBox.shrink();
    final used = size - free;
    final share = (used / size).clamp(0.0, 1.0);
    final low = free < 5e9;
    final theme = Theme.of(context);
    final colour = low ? kWarn : const Color(0xFF2457E6);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(kRadius),
          boxShadow: softShadow(theme.brightness == Brightness.dark),
        ),
        child: Row(children: [
          SizedBox(
            width: 72,
            height: 72,
            child: Stack(alignment: Alignment.center, children: [
              SizedBox.expand(
                child: CircularProgressIndicator(
                  value: share,
                  strokeWidth: 9,
                  backgroundColor: theme.colorScheme.surfaceContainerHighest,
                  valueColor: AlwaysStoppedAnimation(colour),
                ),
              ),
              Column(mainAxisSize: MainAxisSize.min, children: [
                Text('${(share * 100).round()}%',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                Text('used', style: theme.textTheme.labelSmall),
              ]),
            ]),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text("This computer's drive",
                  style: TextStyle(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontSize: 12,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(formatBytes(free),
                    key: const Key('storage-free'),
                    style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: low ? kWarn : null)),
                const Text(' free'),
              ]),
              Text('${formatBytes(used)} used of ${formatBytes(size)}',
                  style: theme.textTheme.bodySmall),
              if (low) ...[
                const SizedBox(height: 6),
                Text('Less than 5 GB left. New photos and files stop saving '
                    'when the drive is full.',
                    style: theme.textTheme.bodySmall?.copyWith(color: kWarn)),
              ],
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _locationSection() {
    final loc = _location;
    if (loc == null || loc.isEmpty) return const SizedBox.shrink();
    final rawPath = '${loc['path'] ?? ''}'.trim();
    // A database address is not something a person reads; say what it is.
    final path = rawPath.toLowerCase().startsWith('mysql')
        ? 'MySQL database on your computer'
        : rawPath;
    final reason = '${loc['reason'] ?? ''}'.trim();
    final size = (loc['size_bytes'] ?? 0) as int;
    final free = (loc['free_bytes'] ?? 0) as int;

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _sectionTitle('Where they are kept'),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(kRadius),
            boxShadow: softShadow(Theme.of(context).brightness == Brightness.dark),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (path.isNotEmpty)
              SelectableText(
                path,
                // Selectable, because the one reason to look at a path on a
                // phone is to say it to somebody or type it somewhere else.
                style: const TextStyle(
                    fontFamily: 'monospace', fontSize: 12.5, height: 1.4),
              )
            else
              Text(reason.isEmpty ? 'Kept with the app.' : reason,
                  style: Theme.of(context).textTheme.bodyMedium),
            if (size > 0 || free > 0) ...[
              const SizedBox(height: 10),
              Row(children: [
                if (size > 0)
                  Expanded(child: _stat('Folder', formatBytes(size))),
                if (free > 0)
                  Expanded(child: _stat('Free on that drive', formatBytes(free))),
              ]),
            ],
            const SizedBox(height: 10),
            Text(
              // Says plainly that this screen only reads. Someone who finds the
              // path here and expects to change it should learn where that is
              // done before hunting for a button that is deliberately absent.
              'Moving your records to another drive is done on the computer '
              'running ${widget.appName}, where it can be copied and checked '
              'without a phone losing its connection part-way through.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ]),
        ),
      ),
    ]);
  }

  Widget _stat(String label, String value) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelSmall),
          const SizedBox(height: 2),
          Text(value,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
        ],
      );
}


/// Does the computer's database still agree with its disk?
///
/// WHY ANYBODY WOULD WANT THIS. A photo can vanish from the disk — a failed
/// copy, a drive swapped out, a tidy-up by somebody who did not know — while
/// its row, its thumbnail, its face embeddings and its search text all carry
/// on as though nothing happened. The gallery then shows a broken tile and
/// nobody is told. Every part of the app that could have noticed is written
/// to look away, because a missing file must never take a screen down.
///
/// So the check has to be asked for. It is READ-ONLY: it reports, and it
/// repairs nothing. The repair that exists on the computer only clears
/// derived rows — embeddings and faces for photos that are gone — and never
/// deletes a photograph.
class ReconcileCard extends StatefulWidget {
  const ReconcileCard({super.key, required this.api, this.everyone = false});

  final Api api;

  /// An administrator is answered for every account on the computer.
  final bool everyone;

  @override
  State<ReconcileCard> createState() => _ReconcileCardState();
}

class _ReconcileCardState extends State<ReconcileCard> {
  Map<String, dynamic>? _result;
  bool _busy = false;
  String? _error;

  Future<void> _run() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await widget.api.get('/api/system/reconcile');
      if (!mounted) return;
      setState(() {
        _result = (r as Map).cast<String, dynamic>();
        _busy = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.status == 404
            ? 'Your computer needs its SafeNest updated for this.'
            : e.message;
        _busy = false;
      });
    }
  }

  int _n(Map<String, dynamic>? m, String key) =>
      ((m?[key]) as num?)?.toInt() ?? 0;

  @override
  Widget build(BuildContext context) {
    final gallery = (_result?['gallery'] as Map?)?.cast<String, dynamic>();
    final docs = (_result?['documents'] as Map?)?.cast<String, dynamic>();
    final missing = _n(gallery, 'missing_file') + _n(docs, 'missing_file');
    final strays = _n(gallery, 'stray_file') + _n(docs, 'stray_file');
    final rows = _n(gallery, 'rows') + _n(docs, 'rows');
    final mine = _result?['scope'] == 'mine' || (_result?['scope'] == null && !widget.everyone);
    const tint = Color(0xFFC2417A);

    return Card(
      margin: const EdgeInsets.fromLTRB(14, 6, 14, 6),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  height: 32,
                  width: 32,
                  decoration: BoxDecoration(
                      color: tint.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(kRadiusSm)),
                  child: const Icon(Icons.search_rounded, size: 18, color: tint),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text('Find missing files',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                ),
                TextButton(
                  onPressed: _busy ? null : _run,
                  child: Text(_busy
                      ? 'Checking…'
                      : (_result == null ? 'Check' : 'Again')),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Checks every photo and file in the app is still on the '
              'computer. It only looks — nothing is changed or deleted.',
              style: TextStyle(fontSize: 12.5, height: 1.4),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(fontSize: 12.5)),
            ],
            if (_result != null) ...[
              const SizedBox(height: 12),
              // The good answer is stated as plainly as the bad one. "0
              // problems" read out of a table of numbers is not reassurance.
              if (missing == 0 && strays == 0)
                Row(children: [
                  const Icon(Icons.check_circle_outline,
                      size: 18, color: Color(0xFF1F9D74)),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text(
                          'All ${mine ? 'your ' : ''}$rows photos and files are '
                          'on the computer.',
                          key: const Key('reconcile-clean'),
                          style: const TextStyle(fontSize: 13))),
                ])
              else ...[
                if (missing > 0)
                  _line(context, Icons.error_outline,
                      '$missing ${missing == 1 ? 'item is' : 'items are'} '
                      'recorded but the file is missing from the disk.'),
                if (strays > 0)
                  _line(context, Icons.help_outline,
                      '$strays ${strays == 1 ? 'file' : 'files'} on the disk '
                      'that nothing points at.'),
                const SizedBox(height: 6),
                const Text(
                  'Missing files usually mean a copy that did not finish, or '
                  'a drive that changed. Your photographs are not deleted by '
                  'this check.',
                  style: TextStyle(fontSize: 12, height: 1.4),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  static Widget _line(BuildContext context, IconData icon, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
        ],
      ),
    );
  }
}
