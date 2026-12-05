/// Days / Months / Years — how the Media timeline is grouped, the phone half
/// of the web's `GroupSwitch` + `PhotoTimeline` `group` prop (Gallery.tsx,
/// PhotoTimeline.tsx, bold.css `.ph-group` and the light `.ptl-head` bars).
///
/// Three pieces, kept apart so the rule has a test:
///   * [groupByDate] and [mediaGroupLabel] — pure: which bucket a photo falls
///     in and what its heading says.
///   * [MediaGroupPref] — the choice, remembered in SharedPreferences under the
///     same key the web keeps it in localStorage (`gallery.group`).
///   * [MediaGroupSwitch] and [MediaGroupHeader] — the segmented switch and the
///     light, compact heading with its "Select all N" button.
library;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sn_tone.dart';

enum MediaGroup { day, month, year }

/// One heading's worth of items.
class MediaBucket<T> {
  MediaBucket(this.key, this.items);

  /// The start of the day, month or year; epoch 0 for "No date".
  final DateTime key;
  final List<T> items;

  bool get undated => key.millisecondsSinceEpoch == 0;
}

/// The bucket a date falls in. Null dates go to epoch 0 ("No date").
DateTime mediaGroupKey(DateTime? t, MediaGroup g) {
  if (t == null) return DateTime.fromMillisecondsSinceEpoch(0);
  return switch (g) {
    MediaGroup.day => DateTime(t.year, t.month, t.day),
    MediaGroup.month => DateTime(t.year, t.month),
    MediaGroup.year => DateTime(t.year),
  };
}

/// Items into day / month / year buckets, newest first (or oldest first).
///
/// Items keep their incoming order inside a bucket. Undated items are never
/// dropped — a photo you cannot see is worse than one filed oddly — and sit
/// at the end of a newest-first timeline (the start of an oldest-first one).
List<MediaBucket<T>> groupByDate<T>(
  Iterable<T> items,
  DateTime? Function(T) dateOf,
  MediaGroup g, {
  bool oldestFirst = false,
}) {
  final map = <DateTime, List<T>>{};
  for (final it in items) {
    map.putIfAbsent(mediaGroupKey(dateOf(it), g), () => []).add(it);
  }
  final keys = map.keys.toList()
    ..sort((a, b) => oldestFirst ? a.compareTo(b) : b.compareTo(a));
  return [for (final k in keys) MediaBucket<T>(k, map[k]!)];
}

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', //
  'August', 'September', 'October', 'November', 'December',
];
const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// The heading, worded as the web words it: "Today", "Yesterday",
/// "Sat, 5 December" (plus the year when it is not this year);
/// "October 2026" or "December · this month"; "2026 · this year" or "2025".
String mediaGroupLabel(DateTime key, MediaGroup g, {DateTime? now}) {
  if (key.millisecondsSinceEpoch == 0) return 'No date';
  final n = now ?? DateTime.now();
  switch (g) {
    case MediaGroup.year:
      return key.year == n.year ? '${key.year} · this year' : '${key.year}';
    case MediaGroup.month:
      final m = _months[key.month - 1];
      return key.year == n.year && key.month == n.month ? '$m · this month' : '$m ${key.year}';
    case MediaGroup.day:
      final today = DateTime(n.year, n.month, n.day);
      final d = DateTime(key.year, key.month, key.day);
      final diff = today.difference(d).inHours / 24;
      if (diff.round() == 0) return 'Today';
      if (diff.round() == 1) return 'Yesterday';
      final s = '${_weekdays[d.weekday - 1]}, ${d.day} ${_months[d.month - 1]}';
      return d.year == n.year ? s : '$s ${d.year}';
  }
}

/// "312 photos · 14 videos" — under a month or year heading only.
String mediaMixLabel(int photos, int videos) => [
      if (photos > 0) '${_n(photos)} photo${photos == 1 ? '' : 's'}',
      if (videos > 0) '${_n(videos)} video${videos == 1 ? '' : 's'}',
    ].join(' · ');

String _n(int n) {
  final s = '$n';
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// The heading's colour — `--gc` in bold.css: blue days, violet months,
/// orange years.
Color mediaGroupColour(MediaGroup g) => switch (g) {
      MediaGroup.day => const Color(0xFF2563EB),
      MediaGroup.month => const Color(0xFF7C3AED),
      MediaGroup.year => const Color(0xFFEA580C),
    };

/// How much denser the grid gets per grouping — "a size down" per step, so a
/// year is a few flicks rather than a long scroll, on top of whatever the
/// pinch chose. Indexes into the grid's column choices.
int mediaGroupDensityStep(MediaGroup g) => switch (g) {
      MediaGroup.day => 0,
      MediaGroup.month => 1,
      MediaGroup.year => 2,
    };

/// The remembered choice. Every failure (no plugin in a test, a read-only
/// store) falls back to Days and is otherwise silent: it only costs the
/// preference, never the screen.
class MediaGroupPref {
  static const key = 'gallery.group';

  static MediaGroup parse(String? v) => switch (v) {
        'month' => MediaGroup.month,
        'year' => MediaGroup.year,
        _ => MediaGroup.day,
      };

  static Future<MediaGroup> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      return parse(p.getString(key));
    } catch (_) {
      return MediaGroup.day; // no store here: just this visit
    }
  }

  static Future<void> save(MediaGroup g) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(key, g.name);
    } catch (_) {
      // Not remembered, still applied.
    }
  }
}

/// `.ph-group` — Days | Months | Years, one segmented pill.
class MediaGroupSwitch extends StatelessWidget {
  const MediaGroupSwitch({super.key, required this.value, required this.onChanged});
  final MediaGroup value;
  final ValueChanged<MediaGroup> onChanged;

  static const _labels = {MediaGroup.day: 'Days', MediaGroup.month: 'Months', MediaGroup.year: 'Years'};

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    const ind = Color(0xFF4F46E5);
    return Semantics(
      label: 'Group photos by',
      container: true,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: dark ? ind.withValues(alpha: 0.18) : const Color(0xFFEEF2FF),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: dark ? ind.withValues(alpha: 0.4) : const Color(0xFFC7D2FE)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final g in MediaGroup.values)
            Semantics(
              button: true,
              selected: g == value,
              child: InkWell(
                key: ValueKey('media-group-${g.name}'),
                borderRadius: BorderRadius.circular(8),
                onTap: () => onChanged(g),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: g == value ? ind : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _labels[g]!,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: g == value
                          ? Colors.white
                          : (dark ? const Color(0xFFC7D2FE) : const Color(0xFF3730A3)),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// The light, compact heading over one day / month / year (`.ptl-head`, the
/// "light, compact date bars" block of bold.css): a tick, the label, an
/// optional photo/video mix, the count in a pill, and "Select all N" — or
/// "Deselect" once the whole group is picked.
///
/// Exactly [height] tall, always — the sticky header that hosts it declares
/// that extent, and a child that disagrees stops the viewport laying out
/// every sliver after it (see GalleryStickyHeader).
class MediaGroupHeader extends StatelessWidget {
  const MediaGroupHeader({
    super.key,
    required this.label,
    required this.group,
    required this.count,
    required this.allSelected,
    required this.onToggle,
    this.sub,
    this.height = 44,
  });

  final String label;
  final MediaGroup group;
  final int count;
  final bool allSelected;
  final VoidCallback onToggle;
  final String? sub;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final gc = mediaGroupColour(group);
    final ink = dark ? snMix(gc, 0.45, Colors.white) : snInk(gc);
    final size = switch (group) {
      MediaGroup.day => 13.5,
      MediaGroup.month => 14.5,
      MediaGroup.year => 15.5,
    };
    return SizedBox(
      height: height,
      child: ColoredBox(
        // Opaque: photos scroll underneath a pinned heading.
        color: theme.colorScheme.surface,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
          child: Material(
            // snWash is an opaque mix over the surface, so the bar is too.
            color: snWash(context, gc, dark ? 0.16 : 0.08),
            borderRadius: BorderRadius.circular(9),
            clipBehavior: Clip.antiAlias,
            child: Row(children: [
              Semantics(
                button: true,
                label: allSelected ? 'Deselect $label' : 'Select $label',
                excludeSemantics: true,
                child: InkResponse(
                  onTap: onToggle,
                  radius: 20,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 6, 0),
                    child: Icon(
                      allSelected ? Icons.check_circle : Icons.radio_button_unchecked,
                      size: 19,
                      color: allSelected ? gc : snMix(gc, 0.45, theme.colorScheme.surface),
                    ),
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: size,
                    fontWeight: group == MediaGroup.year ? FontWeight.w800 : FontWeight.w700,
                    color: ink,
                  ),
                ),
              ),
              if (sub != null && sub!.isNotEmpty) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    sub!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                decoration: BoxDecoration(
                  color: snWash(context, gc, dark ? 0.28 : 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(_n(count), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: ink)),
              ),
              const Spacer(),
              _SelectAll(
                label: allSelected ? 'Deselect' : 'Select all ${_n(count)}',
                on: allSelected,
                colour: gc,
                ink: ink,
                onTap: onToggle,
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _SelectAll extends StatelessWidget {
  const _SelectAll({required this.label, required this.on, required this.colour, required this.ink, required this.onTap});
  final String label;
  final bool on;
  final Color colour, ink;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(right: 4),
        // Ink on the heading's own Material rather than a nested Material, so
        // the heading stays one surface of exactly its declared height.
        child: Ink(
          decoration: ShapeDecoration(
            color: on ? colour : Theme.of(context).colorScheme.surface,
            shape: const StadiumBorder(),
          ),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: Container(
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              alignment: Alignment.center,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: on ? Colors.white : ink),
              ),
            ),
          ),
        ),
      );
}
