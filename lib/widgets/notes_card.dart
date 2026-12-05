/// One note on the Notes grid — the phone half of the web's `NoteCard`
/// (Notes.tsx, `.nt-card`).
///
/// The web shows a hover toolbar; a phone has no hover, so the card keeps the
/// two things worth one tap — Pin at the top, the ⋮ menu at the bottom — and
/// everything else is a long-press (select) or a tap (open). Checklist lines
/// can be ticked straight on the card, the way Keep does on the web.
library;

import 'package:flutter/material.dart';

import 'notes_kit.dart';

class NoteCard extends StatelessWidget {
  const NoteCard({
    super.key,
    required this.note,
    this.selected = false,
    this.onTap,
    this.onLongPress,
    this.onTick,
    this.onPin,
    this.onMore,
    this.wide = false,
  });

  final Map<String, dynamic> note;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Tick line [index] of the note's full item list. Null hides nothing but
  /// makes the boxes inert (the bin).
  final void Function(int index)? onTick;
  final VoidCallback? onPin;
  final VoidCallback? onMore;

  /// The list view: one card the width of the screen, so more of it shows.
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bg = noteBg(note['color']);
    final ink = bg != null ? kNoteInk : theme.colorScheme.onSurface;
    final soft = bg != null ? kNoteInkSoft : theme.colorScheme.onSurfaceVariant;
    final title = '${note['title'] ?? ''}'.trim();
    final body = '${note['body'] ?? ''}';
    final items = noteItems(note['items']);
    final isList = note['kind'] == 'checklist';
    final pinned = note['pinned'] == true;
    final labels = [for (final l in (note['labels'] as List? ?? const [])) '$l'];
    final rem = noteReminderLabel(note['reminder_at']);
    final past = noteReminderPast(note['reminder_at']);
    final open = [
      for (var i = 0; i < items.length; i++)
        if (items[i]['checked'] != true) i,
    ];
    final ticked = items.length - open.length;
    final maxOpen = wide ? 12 : 8;

    return Padding(
      padding: const EdgeInsets.all(4),
      child: Material(
        color: bg ?? theme.colorScheme.surface,
        elevation: 0,
        // NO borderRadius beside shape: Material asserts they are never both
        // given, and only a debug build says so.
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            // A SELECTED CARD IS OUTLINED, not tinted: the card already wears
            // a colour the person chose, and a tint would fight it.
            color: selected
                ? kNotesTone
                : bg == null
                    ? theme.colorScheme.outlineVariant
                    : Colors.transparent,
            width: selected ? 2.4 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Stack(children: [
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 12, top: 10, bottom: 2),
                      child: title.isEmpty
                          ? const SizedBox.shrink()
                          : Text(title,
                              maxLines: wide ? 3 : 4,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, height: 1.25, color: ink)),
                    ),
                  ),
                  if (onPin != null)
                    IconButton(
                      tooltip: pinned ? 'Unpin note' : 'Pin note',
                      onPressed: onPin,
                      icon: Icon(pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined, size: 19),
                      color: pinned ? snNotesPinColour(bg) : soft,
                      style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
                    )
                  else
                    const SizedBox(height: 12),
                ]),
                Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    if (isList) ...[
                      // KEEP'S SIGNATURE: what is still to do comes first; what
                      // is done is counted, not listed.
                      // Each box is a full 44dp target, so the row starts at the
                      // card's edge and the box's own padding lines it up.
                      for (final i in open.take(maxOpen))
                        Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            NotesTickBox(
                              checked: false,
                              ink: ink,
                              size: 16,
                              label: 'Tick ${items[i]['text']}',
                              onTap: onTick == null ? null : () => onTick!(i),
                            ),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(top: 12, bottom: 4),
                                child: Text('${items[i]['text']}',
                                    style: TextStyle(fontSize: 13.5, height: 1.3, color: ink)),
                              ),
                            ),
                          ]),
                        ),
                      if (open.length > maxOpen)
                        Padding(
                          padding: const EdgeInsets.only(left: 14),
                          child: Text('+ ${open.length - maxOpen} more', style: TextStyle(fontSize: 12, color: soft)),
                        ),
                      if (ticked > 0)
                        Padding(
                          padding: const EdgeInsets.only(left: 14, top: 2),
                          child: Text('+ $ticked checked item${ticked == 1 ? '' : 's'}',
                              style: TextStyle(fontSize: 12, color: soft)),
                        ),
                      if (open.isEmpty && items.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(left: 14, top: 2),
                          child: Text('All done', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: soft)),
                        ),
                    ] else if (body.trim().isNotEmpty)
                      // Wraps, never overflows: a Text in a Column breaks long
                      // words at the edge rather than running off the card.
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(body,
                            maxLines: wide ? 8 : 12,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13.5, height: 1.35, color: ink)),
                      ),
                  ]),
                Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 12, top: 8, bottom: 10),
                      child: Wrap(spacing: 5, runSpacing: 5, children: [
                        if (rem != null)
                          _Tag(
                            icon: Icons.notifications_none_rounded,
                            text: rem,
                            ink: ink,
                            strike: past,
                          ),
                        for (final l in labels) _Tag(text: l, ink: ink),
                      ]),
                    ),
                  ),
                  if (onMore != null)
                    IconButton(
                      tooltip: 'Note actions',
                      onPressed: onMore,
                      icon: const Icon(Icons.more_vert_rounded, size: 19),
                      color: soft,
                      style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
                    )
                  else
                    const SizedBox(width: 12),
                ]),
              ]),
            ),
            if (selected)
              Positioned(
                left: 6,
                top: 6,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: const BoxDecoration(color: kNotesTone, shape: BoxShape.circle),
                  child: const Icon(Icons.check_rounded, size: 16, color: Colors.white),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// The pin's "on" colour: the module amber on a plain card, the note's own
/// ink on a pastel one (amber on Sand would vanish).
Color snNotesPinColour(Color? bg) => bg == null ? kNotesTone : kNoteInk;

class _Tag extends StatelessWidget {
  const _Tag({required this.text, required this.ink, this.icon, this.strike = false});
  final String text;
  final Color ink;
  final IconData? icon;
  final bool strike;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: ink.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 12, color: ink), const SizedBox(width: 3)],
          // Flexible: half a 320dp phone is not much, and a bare Text in a Row
          // overflows rather than shortening.
          Flexible(
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: ink,
                  decoration: strike ? TextDecoration.lineThrough : null,
                )),
          ),
        ]),
      );
}
