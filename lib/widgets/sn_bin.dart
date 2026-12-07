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
    this.bleed = false,
  });

  /// Edge-to-edge banner under a [SnBandSafeArea] (no app bar above it).
  final bool bleed;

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

    // LAZY. A bin is where a whole year of deleted photos can sit, and the
    // first version built every row (and every thumbnail) up front inside a
    // plain ListView/Wrap — a few hundred photos was a few hundred image
    // decodes before the first frame. Slivers build only what is on screen.
    final header = <Widget>[
      SnModuleBanner(
        title: widget.title,
        icon: Icons.delete_outline_rounded,
        subtitle: items == null ? 'Loading…' : (count == 0 ? 'Empty' : _plural(count)),
        colours: widget.colours,
        bleed: widget.bleed,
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
    ];

    final Widget body;
    if (items == null) {
      body = const SliverToBoxAdapter(
        child: Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
      );
    } else if (count == 0) {
      body = SliverToBoxAdapter(child: _EmptyState(retentionDays: widget.retentionDays));
    } else if (widget.layout == SnBinLayout.list) {
      // One card around the whole list, drawn a slice per row so the rows can
      // be built lazily: the first slice carries the top corners, the last
      // the bottom ones, and every slice the two sides.
      final side = BorderSide(color: theme.colorScheme.outlineVariant);
      final divider = theme.colorScheme.outlineVariant.withValues(alpha: 0.6);
      body = SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        sliver: SliverList.builder(
          itemCount: items.length,
          itemBuilder: (context, i) {
            final it = items[i];
            return Material(
              color: theme.colorScheme.surface,
              shape: _SliceBorder(
                side: side,
                radius: 16,
                first: i == 0,
                last: i == items.length - 1,
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (i > 0) Divider(height: 1, color: divider),
                _BinRow<K>(
                  item: it,
                  canEdit: widget.canEdit,
                  busy: _busy,
                  onRestore: () => _run(() => widget.onRestore(it.id)),
                  onDelete: () => _confirmDelete(it),
                ),
              ]),
            );
          },
        ),
      );
    } else {
      // A grid built a ROW at a time, so each row keeps the natural height
      // its tiles ask for (as the Wrap it replaces did) while off-screen rows
      // are never built.
      body = SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        sliver: SliverLayoutBuilder(builder: (context, c) {
          final width = c.crossAxisExtent;
          final cols = (width / 130).floor().clamp(2, 6);
          final w = (width - (cols - 1) * 8) / cols;
          final rows = (items.length + cols - 1) ~/ cols;
          return SliverList.builder(
            itemCount: rows,
            itemBuilder: (context, r) => Padding(
              padding: EdgeInsets.only(top: r == 0 ? 0 : 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (var k = 0; k < cols; k++) ...[
                  if (k > 0) const SizedBox(width: 8),
                  SizedBox(
                    width: w,
                    child: r * cols + k < items.length
                        ? _BinTile<K>(
                            item: items[r * cols + k],
                            canEdit: widget.canEdit,
                            busy: _busy,
                            onRestore: () => _run(() => widget.onRestore(items[r * cols + k].id)),
                            onDelete: () => _confirmDelete(items[r * cols + k]),
                          )
                        : null,
                  ),
                ],
              ]),
            ),
          );
        }),
      );
    }

    final list = CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverList.list(children: header),
        body,
        SliverToBoxAdapter(child: SizedBox(height: 24 + MediaQuery.of(context).viewPadding.bottom)),
      ],
    );
    return widget.onRefresh == null ? list : RefreshIndicator(onRefresh: widget.onRefresh!, child: list);
  }
}

/// One horizontal slice of a rounded, outlined card: both sides always, the
/// top edge and corners only on the [first] slice, the bottom only on the
/// [last]. Stacked, the slices draw exactly the single card the bin list used
/// to be, without needing every row built at once.
class _SliceBorder extends ShapeBorder {
  const _SliceBorder({required this.side, required this.radius, required this.first, required this.last});
  final BorderSide side;
  final double radius;
  final bool first, last;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  RRect _rrect(Rect r) => RRect.fromRectAndCorners(
        r,
        topLeft: first ? Radius.circular(radius) : Radius.zero,
        topRight: first ? Radius.circular(radius) : Radius.zero,
        bottomLeft: last ? Radius.circular(radius) : Radius.zero,
        bottomRight: last ? Radius.circular(radius) : Radius.zero,
      );

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => Path()..addRRect(_rrect(rect));

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(_rrect(rect.deflate(side.width)));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none || side.width == 0) return;
    final paint = side.toPaint();
    final h = side.width / 2;
    final r = rect.deflate(h);
    final rad = radius - h;
    final p = Path();
    if (first) {
      p.moveTo(r.left, r.top + rad);
      p.arcToPoint(Offset(r.left + rad, r.top), radius: Radius.circular(rad));
      p.lineTo(r.right - rad, r.top);
      p.arcToPoint(Offset(r.right, r.top + rad), radius: Radius.circular(rad));
    } else {
      p.moveTo(r.right, rect.top);
    }
    if (last) {
      p.lineTo(r.right, r.bottom - rad);
      p.arcToPoint(Offset(r.right - rad, r.bottom), radius: Radius.circular(rad));
      p.lineTo(r.left + rad, r.bottom);
      p.arcToPoint(Offset(r.left, r.bottom - rad), radius: Radius.circular(rad));
    } else {
      p.lineTo(r.right, rect.bottom);
      p.moveTo(r.left, rect.bottom);
    }
    p.lineTo(r.left, first ? r.top + rad : rect.top);
    canvas.drawPath(p, paint);
  }

  @override
  ShapeBorder scale(double t) =>
      _SliceBorder(side: side.scale(t), radius: radius * t, first: first, last: last);

  @override
  bool operator ==(Object other) =>
      other is _SliceBorder && other.side == side && other.radius == radius && other.first == first && other.last == last;

  @override
  int get hashCode => Object.hash(side, radius, first, last);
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
