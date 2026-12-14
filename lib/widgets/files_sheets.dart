/// The Files screen's sheets — the phone half of the web's Filters dropdown
/// (`.fb-fpanel`), `MoveSheet` and `DetailsPanel` (driveKit.tsx).
///
/// On a desktop these are a dropdown, a dialog and a side panel; on a phone
/// all three rise from the bottom, within thumb reach.
library;

import 'package:flutter/material.dart';

import 'files_kit.dart';
import 'sn_pickers.dart';
import 'sn_tone.dart';

const _violet = Color(0xFF7C3AED);

// ═════════════════════════════════════════════════════════════ filters

/// Type, order and date added, in one sheet. Returns the new filter on
/// "Show results", or null if dismissed (nothing changes).
Future<FilesFilter?> showFilesFilters(BuildContext context, FilesFilter current) {
  return showModalBottomSheet<FilesFilter>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (_) => FilesFilterSheet(initial: current),
  );
}

class FilesFilterSheet extends StatefulWidget {
  const FilesFilterSheet({super.key, required this.initial});
  final FilesFilter initial;

  @override
  State<FilesFilterSheet> createState() => _FilesFilterSheetState();
}

class _FilesFilterSheetState extends State<FilesFilterSheet> {
  late FilesFilter _f = widget.initial;

  Widget _chip(String label, bool on, VoidCallback onTap) => ChoiceChip(
        label: Text(label),
        selected: on,
        onSelected: (_) => onTap(),
        selectedColor: snWash(context, _violet, 0.18),
        labelStyle: TextStyle(fontWeight: FontWeight.w600, color: on ? snInk(_violet) : null),
        side: BorderSide(color: on ? _violet : Theme.of(context).colorScheme.outlineVariant),
        showCheckmark: false,
      );

  Widget _head(String t) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 8),
        child: Text(t, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
      );

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.of(context).viewPadding.bottom),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        const Text('Filters', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        _head('File type'),
        Wrap(spacing: 8, runSpacing: 6, children: [
          _chip('Any', _f.ftype.isEmpty, () => setState(() => _f = _f.copyWith(ftype: ''))),
          for (final (k, label) in kFilesTypes) _chip(label, _f.ftype == k, () => setState(() => _f = _f.copyWith(ftype: k))),
        ]),
        _head('Order'),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final (k, label) in kFilesSorts) _chip(label, _f.sort == k, () => setState(() => _f = _f.copyWith(sort: k))),
        ]),
        _head('Date added'),
        SnDateField(
          label: 'From',
          placeholder: 'Any time',
          value: _f.since,
          tone: _violet,
          first: DateTime(now.year - 30),
          last: _f.until ?? DateTime(now.year + 1),
          onChanged: (d) => setState(() => _f = _f.copyWith(since: d, clearSince: d == null)),
        ),
        const SizedBox(height: 10),
        SnDateField(
          label: 'To',
          placeholder: 'Any time',
          value: _f.until,
          tone: _violet,
          first: _f.since ?? DateTime(now.year - 30),
          last: DateTime(now.year + 1),
          onChanged: (d) => setState(() => _f = _f.copyWith(until: d, clearUntil: d == null)),
        ),
        const SizedBox(height: 18),
        Row(children: [
          Expanded(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
              onPressed: _f.isEmpty ? null : () => setState(() => _f = const FilesFilter()),
              child: const Text('Reset'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 46), backgroundColor: _violet),
              onPressed: () => Navigator.of(context).pop(_f),
              child: const Text('Show results'),
            ),
          ),
        ]),
      ]),
    );
  }
}

// ═════════════════════════════════════════════════════════════ move

/// Where to move something: the top level, or any folder, indented by depth
/// so a flat list still reads as a tree. Returns (id, name) with a null id
/// for the top level, or null if dismissed.
///
/// [exclude] are folder ids that cannot be picked — a folder and its own
/// children, when the thing being moved is that folder.
Future<(int?, String)?> showFilesMovePicker(
  BuildContext context, {
  required String what,
  required Future<List<Map<String, dynamic>>> Function() load,
  Set<int> Function(List<Map<String, dynamic>> all)? exclude,
}) {
  // Fetched once, outside the sheet's builder: DraggableScrollableSheet calls
  // that builder again as the sheet is dragged, and a future created there
  // re-fetched the folder list (and flashed empty) on every drag.
  // ..ignore() only marks a fast failure as handled; the FutureBuilder below
  // still receives it.
  final folders = load()..ignore();
  return showModalBottomSheet<(int?, String)>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      minChildSize: 0.35,
      maxChildSize: 0.92,
      builder: (ctx, scroll) => FutureBuilder<List<Map<String, dynamic>>>(
        future: folders,
        builder: (ctx, snap) {
          final theme = Theme.of(ctx);
          final all = snap.data ?? const <Map<String, dynamic>>[];
          final blocked = exclude?.call(all) ?? const <int>{};
          Widget row({required IconData icon, required Color colour, required String label, double indent = 0, VoidCallback? onTap}) =>
              Opacity(
                opacity: onTap == null ? 0.4 : 1,
                child: InkWell(
                  onTap: onTap,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 52),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(20 + indent, 6, 20, 6),
                      child: Row(children: [
                        Icon(icon, color: colour, size: 22),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                        ),
                      ]),
                    ),
                  ),
                ),
              );
          return ListView(controller: scroll, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('Move $what',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            ),
            row(
              icon: Icons.home_outlined,
              colour: theme.colorScheme.onSurfaceVariant,
              label: 'My files (top level)',
              onTap: () => Navigator.of(ctx).pop((null, 'My files')),
            ),
            if (snap.connectionState != ConnectionState.done)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            else ...[
              for (final f in all)
                row(
                  icon: Icons.folder_rounded,
                  colour: const Color(0xFFD97706),
                  label: '${f['name']}',
                  indent: filesFolderDepth(f, all) * 18.0,
                  onTap: blocked.contains((f['id'] as num?)?.toInt())
                      ? null
                      : () => Navigator.of(ctx).pop(((f['id'] as num).toInt(), '${f['name']}')),
                ),
              if (all.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text('No folders yet. Make one first.',
                      style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
                ),
            ],
          ]);
        },
      ),
    ),
  );
}

// ═════════════════════════════════════════════════════════════ details

/// What a file is, where it lives and when (web `DetailsPanel`). [location]
/// is computed by the caller (it may need the folder list).
Future<void> showFilesDetails(
  BuildContext context, {
  required Map<String, dynamic> doc,
  required Future<String> location,
  required String categoryLabel,
  String? thumbUrl,
  Map<String, String>? headers,
  required VoidCallback onOpen,
  required VoidCallback onShare,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => FilesDetailsBody(
        doc: doc,
        location: location,
        categoryLabel: categoryLabel,
        thumbUrl: thumbUrl,
        headers: headers,
        scroll: scroll,
        onOpen: () {
          Navigator.of(ctx).pop();
          onOpen();
        },
        onShare: () {
          Navigator.of(ctx).pop();
          onShare();
        },
      ),
    ),
  );
}

class FilesDetailsBody extends StatelessWidget {
  const FilesDetailsBody({
    super.key,
    required this.doc,
    required this.location,
    required this.categoryLabel,
    required this.onOpen,
    required this.onShare,
    this.thumbUrl,
    this.headers,
    this.scroll,
  });
  final Map<String, dynamic> doc;
  final Future<String> location;
  final String categoryLabel;
  final String? thumbUrl;
  final Map<String, String>? headers;
  final ScrollController? scroll;
  final VoidCallback onOpen, onShare;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tint = filesTint(doc);
    final ext = '${doc['ext'] ?? ''}'.toLowerCase();
    final starred = doc['is_favourite'] == 1 || doc['is_favourite'] == true;
    final status = '${doc['expiry_status'] ?? ''}';
    final rows = <(String, Widget)>[
      ('Type', Text(filesTypeName(ext))),
      ('Size', Text(filesSizeLong(doc['size_bytes']))),
      (
        'Location',
        FutureBuilder<String>(
          future: location,
          builder: (_, s) => Text(s.data ?? '…'),
        )
      ),
      ('Category', Text(categoryLabel)),
      ('Modified', Text(filesWhen(doc['updated_at'] ?? doc['created_at']))),
      ('Created', Text(filesWhen(doc['created_at']))),
      if ('${doc['doc_number'] ?? ''}'.trim().isNotEmpty) ('Number', Text('${doc['doc_number']}')),
      if (doc['expiry_date'] != null)
        (
          'Expires',
          Text('${doc['expiry_fmt'] ?? doc['expiry_date']}'
              '${status == 'expired' ? ' · expired' : status == 'soon' ? ' · soon' : ''}')
        ),
      if ('${doc['notes'] ?? ''}'.trim().isNotEmpty) ('Notes', Text('${doc['notes']}')),
    ];
    final preview = Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Icon(filesIcon(doc), size: 40, color: snInk(tint)),
      const SizedBox(height: 6),
      FilesBadge((ext.isEmpty ? 'file' : ext).toUpperCase(), colour: tint, solid: true),
    ]);
    return ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: [
      Text('${doc['title'] ?? 'Document'}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, height: 1.25)),
      const SizedBox(height: 12),
      ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Container(
          height: 140,
          color: snWash(context, tint, 0.1),
          child: Stack(fit: StackFit.expand, children: [
            if (thumbUrl == null)
              preview
            else
              Image.network(thumbUrl!, headers: headers, fit: BoxFit.cover, cacheWidth: 720, errorBuilder: (_, _, _) => preview),
            if (starred)
              const Positioned(left: 10, top: 10, child: FilesBadge('★ Starred', colour: Color(0xFFD97706), solid: true)),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 46)),
            onPressed: onOpen,
            icon: const Icon(Icons.visibility_outlined, size: 18),
            label: const Text('Open'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
            onPressed: onShare,
            icon: const Icon(Icons.share_outlined, size: 18),
            label: const Text('Share'),
          ),
        ),
      ]),
      const SizedBox(height: 18),
      Text('FILE DETAILS',
          style: TextStyle(
              fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 0.7, color: theme.colorScheme.onSurfaceVariant)),
      const SizedBox(height: 8),
      for (final (k, v) in rows)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(k, style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: 1),
            DefaultTextStyle.merge(style: const TextStyle(fontSize: 14.5), child: v),
          ]),
        ),
    ]);
  }
}
