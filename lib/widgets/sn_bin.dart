/// The recycle bin, shared by every module that has one — the phone half of
/// the web's `BinView` (screens/BinView.tsx, `.bin-*`).
///
/// A slate banner (count, Restore all, Empty bin), a note on what the bin is
/// for, then the items: a compact list for files and records, a photo grid
/// for media. Each item carries two small actions — Restore and Delete
/// forever — and deleting forever, or emptying the bin, asks first in a small
/// dialog that says exactly what will go.
///
/// The view is a scrollable body, not a Scaffold: put it in one
/// (`Scaffold(body: SnBinView(...))`), with or without an app bar — pass
/// [SnBinView.onBack] to get the banner's own back button instead.
library;

import 'package:flutter/material.dart';

import '../theme.dart';
import 'sn_banner.dart';
import 'sn_name_dialog.dart';
import 'sn_pickers.dart' show snRelativeDay;

class SnBinItem<K> {
  const SnBinItem({
    required this.id,
    required this.title,
    this.subtitle,
    this.thumb,
    this.size,
    this.deletedAt,
    this.deletedLabel,
  });
  final K id;
  final String title;
  final String? subtitle;

  /// A picture or icon, sized by the view (44dp in the list, square in the grid).
  final Widget? thumb;

  /// "2.4 MB", shown after the deleted time.
  final String? size;
  final DateTime? deletedAt;

  /// Overrides the wording made from [deletedAt].
  final String? deletedLabel;

  String? get deletedText {
    if (deletedLabel != null) return deletedLabel;
    final d = deletedAt;
    if (d == null) return null;
    final r = snRelativeDay(d);
    return r == 'Today' || r == 'Yesterday' ? 'Deleted ${r.toLowerCase()}' : 'Deleted $r';
  }
}

enum SnBinLayout { list, grid }

class SnBinView<K> extends StatefulWidget {
  const SnBinView({
    super.key,
    required this.items,
    required this.onRestore,
    required this.onDeleteForever,
    this.onRestoreAll,
    this.onEmpty,
    this.title = 'Bin',
    this.noun = 'item',
    this.layout = SnBinLayout.list,
    this.canEdit = true,
    this.onBack,
    this.onRefresh,
    this.colours = SnBannerColours.bin,
    this.retentionDays = 30,
  });

  /// Null while loading.
  final List<SnBinItem<K>>? items;
  final Future<void> Function(K id) onRestore;
  final Future<void> Function(K id) onDeleteForever;

  /// "Restore all" shows only when set (and there is something to restore).
  final Future<void> Function()? onRestoreAll;

  /// "Empty bin" shows only when set.
  final Future<void> Function()? onEmpty;
  final String title;

  /// Singular: "file" → "3 files", "Delete 3 files forever".
  final String noun;
  final SnBinLayout layout;
  final bool canEdit;
  final VoidCallback? onBack;
  final Future<void> Function()? onRefresh;
  final SnBannerColours colours;
  final int retentionDays;

  @override
  State<SnBinView<K>> createState() => _SnBinViewState<K>();
}

class _SnBinViewState<K> extends State<SnBinView<K>> {
  bool _busy = false;

  String _plural(int n) => '$n ${widget.noun}${n == 1 ? '' : 's'}';

  Future<void> _run(Future<void> Function() fn) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await fn();
    } catch (e) {
      // Said, not swallowed: the item is still in the bin, and the person
      // should know the tap did not take.
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(const SnackBar(content: Text("That didn't work. Please try again.")));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmDelete(SnBinItem<K> it) async {
    final ok = await showSnConfirm(
      context,
      title: 'Delete forever?',
      confirmLabel: 'Delete forever',
      leading: Row(children: [
        _Thumb(size: 52, radius: 12, child: it.thumb),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(it.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            if (it.subtitle != null)
              Text(it.subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ]),
        ),
      ]),
      message: 'This ${widget.noun} is removed for good. This can’t be undone.',
    );
    if (ok) await _run(() => widget.onDeleteForever(it.id));
  }

  Future<void> _confirmEmpty(int count) async {
    final ok = await showSnConfirm(
      context,
      title: 'Empty the bin?',
      confirmLabel: 'Delete all $count',
      message: TextSpan(children: [
        const TextSpan(text: 'All '),
        TextSpan(text: _plural(count), style: const TextStyle(fontWeight: FontWeight.w800)),
        const TextSpan(text: ' in the bin are removed for good. This can’t be undone.'),
      ]),
    );
    if (ok) await _run(widget.onEmpty!);
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final count = items?.length ?? 0;
    final edit = widget.canEdit && count > 0;
    final theme = Theme.of(context);

    final children = <Widget>[
      SnModuleBanner(
        title: widget.title,
        icon: Icons.delete_outline_rounded,
        subtitle: items == null ? 'Loading…' : (count == 0 ? 'Empty' : _plural(count)),
        colours: widget.colours,
        onBack: widget.onBack,
        // On a phone the two bin actions get their own row of equal halves
        // rather than squeezing the title out of the banner's first line.
        bottom: edit && (widget.onRestoreAll != null || widget.onEmpty != null)
            ? Row(children: [
                if (widget.onRestoreAll != null)
                  Expanded(
                    child: SnBannerButton(
                      label: 'Restore all',
                      icon: Icons.restore_rounded,
                      onTap: _busy ? null : () => _run(widget.onRestoreAll!),
                    ),
                  ),
                if (widget.onRestoreAll != null && widget.onEmpty != null) const SizedBox(width: 8),
                if (widget.onEmpty != null)
                  Expanded(
                    child: SnBannerButton(
                      label: 'Empty bin',
                      icon: Icons.delete_forever_outlined,
                      primary: true,
                      ink: kDanger,
                      onTap: _busy ? null : () => _confirmEmpty(count),
                    ),
                  ),
              ])
            : null,
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: theme.brightness == Brightness.dark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(children: [
            Icon(Icons.info_outline_rounded, size: 16, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Items here are removed for good after ${widget.retentionDays} days. '
                'Restore puts them back where they were.',
                style: TextStyle(fontSize: 13, color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ]),
        ),
      ),
      if (_busy) const Padding(padding: EdgeInsets.symmetric(horizontal: 14), child: LinearProgressIndicator(minHeight: 2)),
      if (items == null)
        const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
      else if (count == 0)
        _EmptyState(retentionDays: widget.retentionDays)
      else if (widget.layout == SnBinLayout.list)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Material(
            color: theme.colorScheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: theme.colorScheme.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) Divider(height: 1, color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
                _BinRow<K>(
                  item: items[i],
                  canEdit: widget.canEdit,
                  busy: _busy,
                  onRestore: () => _run(() => widget.onRestore(items[i].id)),
                  onDelete: () => _confirmDelete(items[i]),
                ),
              ],
            ]),
          ),
        )
      else
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: LayoutBuilder(builder: (context, c) {
            final cols = (c.maxWidth / 130).floor().clamp(2, 6);
            final w = (c.maxWidth - (cols - 1) * 8) / cols;
            return Wrap(spacing: 8, runSpacing: 8, children: [
              for (final it in items)
                SizedBox(
                  width: w,
                  child: _BinTile<K>(
                    item: it,
                    canEdit: widget.canEdit,
                    busy: _busy,
                    onRestore: () => _run(() => widget.onRestore(it.id)),
                    onDelete: () => _confirmDelete(it),
                  ),
                ),
            ]);
          }),
        ),
      SizedBox(height: 24 + MediaQuery.of(context).viewPadding.bottom),
    ];

    final list = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      children: children,
    );
    return widget.onRefresh == null ? list : RefreshIndicator(onRefresh: widget.onRefresh!, child: list);
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.size, required this.radius, this.child});
  final double size, radius;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Theme.of(context).brightness == Brightness.dark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(radius),
        ),
        clipBehavior: Clip.antiAlias,
        alignment: Alignment.center,
        child: child ?? Icon(Icons.insert_drive_file_outlined, color: Theme.of(context).colorScheme.onSurfaceVariant),
      );
}

/// `.bin-restore` — tonal blue, 40dp tall; [compact] drops the word.
class _RestoreButton extends StatelessWidget {
  const _RestoreButton({required this.onTap, this.compact = false});
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fg = dark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8);
    final btn = Material(
      color: dark ? const Color(0xFF1D4ED8).withValues(alpha: 0.22) : const Color(0xFFEFF6FF),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: dark ? const Color(0xFF1E40AF) : const Color(0xFFBFDBFE)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          height: 40,
          constraints: const BoxConstraints(minWidth: 44),
          padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 12),
          alignment: Alignment.center,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.restore_rounded, size: 17, color: fg),
            if (!compact) ...[
              const SizedBox(width: 6),
              Text('Restore', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: fg)),
            ],
          ]),
        ),
      ),
    );
    return Opacity(opacity: onTap == null ? 0.5 : 1, child: compact ? Tooltip(message: 'Restore', child: btn) : btn);
  }
}

class _DeleteButton extends StatelessWidget {
  const _DeleteButton({required this.onTap, required this.label});
  final VoidCallback? onTap;
  final String label;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Delete forever',
        onPressed: onTap,
        icon: Icon(Icons.delete_outline_rounded, semanticLabel: label),
        color: kDanger,
        style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
      );
}

class _BinRow<K> extends StatelessWidget {
  const _BinRow({required this.item, required this.canEdit, required this.busy, required this.onRestore, required this.onDelete});
  final SnBinItem<K> item;
  final bool canEdit, busy;
  final VoidCallback onRestore, onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final meta = [if (item.subtitle != null) item.subtitle!, if (item.deletedText != null) item.deletedText!, if (item.size != null) item.size!]
        .join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      child: Row(children: [
        _Thumb(size: 44, radius: 10, child: item.thumb),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
            if (meta.isNotEmpty)
              Text(meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant)),
          ]),
        ),
        if (canEdit) ...[
          const SizedBox(width: 6),
          _RestoreButton(onTap: busy ? null : onRestore),
          _DeleteButton(onTap: busy ? null : onDelete, label: 'Delete ${item.title} forever'),
        ],
      ]),
    );
  }
}

class _BinTile<K> extends StatelessWidget {
  const _BinTile({required this.item, required this.canEdit, required this.busy, required this.onRestore, required this.onDelete});
  final SnBinItem<K> item;
  final bool canEdit, busy;
  final VoidCallback onRestore, onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AspectRatio(
          aspectRatio: 1,
          child: Container(
            color: theme.brightness == Brightness.dark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF1F5F9),
            child: item.thumb ?? Icon(Icons.image_outlined, color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
          child: Text(item.deletedText ?? item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant)),
        ),
        if (canEdit)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 2, 2, 4),
            child: Row(children: [
              Expanded(child: _RestoreButton(onTap: busy ? null : onRestore, compact: true)),
              _DeleteButton(onTap: busy ? null : onDelete, label: 'Delete ${item.title} forever'),
            ]),
          )
        else
          const SizedBox(height: 8),
      ]),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.retentionDays});
  final int retentionDays;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
      child: Column(children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: theme.brightness == Brightness.dark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF1F5F9),
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.delete_outline_rounded, size: 30, color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        const Text('The bin is empty', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          'Anything you delete waits here for $retentionDays days before it is gone.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: theme.colorScheme.onSurfaceVariant),
        ),
      ]),
    );
  }
}
