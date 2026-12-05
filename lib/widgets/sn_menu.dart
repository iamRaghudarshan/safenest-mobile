/// The "⋯" menu and its action sheet — the phone half of the web's
/// `MoreMenu` / `Dropdown` (ui.tsx, `.mm-item`) and the `ActIc` icon set.
///
/// The web drops a small panel under the button. On a phone that panel is a
/// bottom sheet: within thumb reach, rows tall enough to tap (52dp), and the
/// same vocabulary — an icon, a word, an optional grey hint, and destructive
/// items in red, set apart by a rule so they are never the row a thumb lands
/// on by accident.
library;

import 'package:flutter/material.dart';

import '../theme.dart';

/// One row of [showSnMenu].
class SnMenuItem<T> {
  const SnMenuItem({
    required this.label,
    this.icon,
    this.value,
    this.onTap,
    this.danger = false,
    this.hint,
    this.enabled = true,
  });
  final String label;
  final IconData? icon;

  /// Returned by [showSnMenu] when this row is tapped.
  final T? value;

  /// Run after the sheet has closed.
  final VoidCallback? onTap;
  final bool danger;

  /// A grey line under the label.
  final String? hint;
  final bool enabled;
}

/// Common action icons, drawn the same everywhere (web `ActIc`).
class SnActIcons {
  SnActIcons._();
  static const edit = Icons.edit_outlined;
  static const trash = Icons.delete_outline_rounded;
  static const move = Icons.drive_file_move_outlined;
  static const rename = Icons.drive_file_rename_outline;
  static const folder = Icons.create_new_folder_outlined;
  static const upload = Icons.file_upload_outlined;
  static const scan = Icons.document_scanner_outlined;
  static const bin = Icons.delete_outline_rounded;
  static const copy = Icons.copy_rounded;
  static const pin = Icons.push_pin_outlined;
  static const archive = Icons.archive_outlined;
  static const restore = Icons.restore_rounded;
  static const eye = Icons.visibility_outlined;
  static const tag = Icons.sell_outlined;
  static const star = Icons.star_rounded;
  static const unstar = Icons.star_border_rounded;
  static const starLine = Icons.star_outline_rounded;
  static const download = Icons.file_download_outlined;
  static const share = Icons.share_outlined;
  static const albumAdd = Icons.add_photo_alternate_outlined;
  static const info = Icons.info_outline_rounded;
  static const scissors = Icons.content_cut_rounded;
  static const close = Icons.close_rounded;
  static const history = Icons.history_rounded;
  static const more = Icons.more_horiz_rounded;
}

/// Show an action sheet. Returns the tapped item's [SnMenuItem.value] (or
/// null if dismissed); a tapped item's [SnMenuItem.onTap] runs after the
/// sheet has closed, so it may open another sheet or dialog.
///
/// Null entries in [items] are skipped, so a call site can write
/// `if (canEdit) SnMenuItem(...)`-style conditionals inline as `cond ? item : null`.
Future<T?> showSnMenu<T>(
  BuildContext context, {
  required List<SnMenuItem<T>?> items,
  String? title,
  String? subtitle,
}) async {
  final list = items.whereType<SnMenuItem<T>>().toList();
  if (list.isEmpty) return null;
  final picked = await showModalBottomSheet<SnMenuItem<T>>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (ctx) => _SnMenuSheet<T>(items: list, title: title, subtitle: subtitle),
  );
  if (picked == null) return null;
  picked.onTap?.call();
  return picked.value;
}

class _SnMenuSheet<T> extends StatelessWidget {
  const _SnMenuSheet({required this.items, this.title, this.subtitle});
  final List<SnMenuItem<T>> items;
  final String? title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final firstDanger = items.indexWhere((i) => i.danger);
    return SingleChildScrollView(
      padding: EdgeInsets.only(bottom: 12 + MediaQuery.of(context).viewPadding.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              if (subtitle != null)
                Text(subtitle!, style: TextStyle(fontSize: 12.5, color: theme.colorScheme.onSurfaceVariant)),
            ]),
          ),
        for (var i = 0; i < items.length; i++) ...[
          if (i == firstDanger && i > 0)
            Divider(height: 9, indent: 20, endIndent: 20, color: theme.colorScheme.outlineVariant),
          _SnMenuRow<T>(item: items[i]),
        ],
      ]),
    );
  }
}

class _SnMenuRow<T> extends StatelessWidget {
  const _SnMenuRow({required this.item});
  final SnMenuItem<T> item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final fg = item.danger ? (dark ? const Color(0xFFF87171) : kDanger) : theme.colorScheme.onSurface;
    final iconC = item.danger ? fg : (dark ? const Color(0xFF94A3B8) : const Color(0xFF64748B));
    return Opacity(
      opacity: item.enabled ? 1 : 0.45,
      child: InkWell(
        onTap: item.enabled ? () => Navigator.of(context).pop(item) : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Row(children: [
              if (item.icon != null) ...[
                Icon(item.icon, size: 21, color: iconC),
                const SizedBox(width: 16),
              ],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(item.label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: fg)),
                  if (item.hint != null)
                    Text(item.hint!, style: TextStyle(fontSize: 12.5, color: theme.colorScheme.onSurfaceVariant)),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// `⋯` — a 44dp button that opens [showSnMenu] with [items].
class SnMoreButton<T> extends StatelessWidget {
  const SnMoreButton({
    super.key,
    required this.items,
    this.title,
    this.subtitle,
    this.tooltip = 'More actions',
    this.icon = Icons.more_horiz_rounded,
    this.color,
    this.onSelected,
  });
  final List<SnMenuItem<T>?> items;
  final String? title;
  final String? subtitle;
  final String tooltip;
  final IconData icon;
  final Color? color;

  /// Called with the tapped item's value (non-null values only).
  final ValueChanged<T>? onSelected;

  @override
  Widget build(BuildContext context) {
    if (items.every((i) => i == null)) return const SizedBox.shrink();
    return IconButton(
      tooltip: tooltip,
      icon: Icon(icon),
      color: color,
      style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
      onPressed: () async {
        final v = await showSnMenu<T>(context, items: items, title: title, subtitle: subtitle);
        if (v != null) onSelected?.call(v);
      },
    );
  }
}
