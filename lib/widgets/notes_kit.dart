/// The pieces of the Notes screen that are not the screen itself — the phone
/// half of the web's Notes.tsx helpers (`COLORS`, `reminderLabel`, `Palette`,
/// `LabelPicker`, `ReminderPicker`, `NewChooser`, `EditLabels`).
///
/// The pure helpers at the top (colours, reminder wording, checklist edits)
/// carry no Flutter state so they can be pinned by plain unit tests; the
/// sheets below them are the choosers, each a bottom sheet within thumb reach
/// where the web drops a small panel under the button.
library;

import 'package:flutter/material.dart';

import 'sn_menu.dart';
import 'sn_name_dialog.dart';
import 'sn_pickers.dart';
import 'sn_tone.dart';

/// Notes' amber (web `--mod: #ca8a04`).
const Color kNotesTone = Color(0xFFCA8A04);

/// The labels' violet (web `--cc: #7c3aed`).
const Color kNotesLabelTone = Color(0xFF7C3AED);

/// Ink forced onto a pastel card, whatever the theme: a note's colour is its
/// identity and reads the same in light and dark, so its text must too.
const Color kNoteInk = Color(0xFF202124);
const Color kNoteInkSoft = Color(0xFF5F6368);

/// One of Keep's pastels.
class NoteColour {
  const NoteColour(this.key, this.bg, this.name);
  final String key;

  /// Null for "default" — the theme's own card colour.
  final Color? bg;
  final String name;
}

/// The server's palette, in the web's order and with the web's names. A key
/// outside it is stored by the server as 'default', so nothing else is offered.
const List<NoteColour> kNoteColours = [
  NoteColour('default', null, 'Default'),
  NoteColour('red', Color(0xFFFAAFA8), 'Coral'),
  NoteColour('orange', Color(0xFFF39F76), 'Peach'),
  NoteColour('yellow', Color(0xFFFFF8B8), 'Sand'),
  NoteColour('green', Color(0xFFE2F6D3), 'Mint'),
  NoteColour('teal', Color(0xFFB4DDD3), 'Sage'),
  NoteColour('blue', Color(0xFFD4E4ED), 'Fog'),
  NoteColour('darkblue', Color(0xFFAECCDC), 'Storm'),
  NoteColour('purple', Color(0xFFD3BFDB), 'Dusk'),
  NoteColour('pink', Color(0xFFF6E2DD), 'Blossom'),
  NoteColour('brown', Color(0xFFE9E3D4), 'Clay'),
  NoteColour('grey', Color(0xFFEFEFF1), 'Chalk'),
];

/// The pastel behind a note, or null for the theme's card colour.
Color? noteBg(Object? key) {
  for (final c in kNoteColours) {
    if (c.key == key) return c.bg;
  }
  return null;
}

// ═════════════════════════════════════════════════════════════ reminders

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// "9:00 am", "6:30 pm" — the web's `prettyTime`.
String notesClock(int h, int m) {
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12:${m.toString().padLeft(2, '0')} ${h < 12 ? 'am' : 'pm'}';
}

/// Read a stored reminder. The web writes `2026-12-06T09:00`, older phones
/// wrote `2026-12-06 09:00:00`, and a bare date means "that day".
DateTime? parseNoteReminder(Object? raw) {
  final s = '${raw ?? ''}'.trim();
  if (s.isEmpty || s == 'null') return null;
  return DateTime.tryParse(s.replaceFirst(' ', 'T'));
}

/// What the server is sent: the web's own shape, `YYYY-MM-DDTHH:MM`.
String noteReminderValue(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}T${d.hour.toString().padLeft(2, '0')}:'
    '${d.minute.toString().padLeft(2, '0')}';

/// "Today, 9:00 am", "Tomorrow, 8:00 am", "Mon 8 Dec, 6:00 pm" — the web's
/// `reminderLabel`, with [now] passed in so a test does not depend on the day.
String? noteReminderLabel(Object? raw, {DateTime? now}) {
  final s = '${raw ?? ''}'.trim();
  final d = parseNoteReminder(s);
  if (d == null) return null;
  final n = now ?? DateTime.now();
  final diff = DateTime(d.year, d.month, d.day).difference(DateTime(n.year, n.month, n.day)).inHours;
  final days = (diff / 24).round();
  final day = switch (days) {
    0 => 'Today',
    1 => 'Tomorrow',
    -1 => 'Yesterday',
    _ => '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}'
        '${d.year != n.year ? ' ${d.year}' : ''}',
  };
  // A bare date carries no time, and inventing midnight would be a lie.
  final hasTime = s.length > 10;
  return hasTime ? '$day, ${notesClock(d.hour, d.minute)}' : day;
}

/// Whether the reminder has already gone off. A bare date counts as the end
/// of that day, as on the web.
bool noteReminderPast(Object? raw, {DateTime? now}) {
  final s = '${raw ?? ''}'.trim();
  var d = parseNoteReminder(s);
  if (d == null) return false;
  if (s.length <= 10) d = DateTime(d.year, d.month, d.day, 23, 59);
  return d.isBefore(now ?? DateTime.now());
}

// ═════════════════════════════════════════════════════════════ checklists

/// A note's checklist lines as clean `{text, checked}` maps.
List<Map<String, dynamic>> noteItems(Object? raw) => [
      for (final it in (raw is List ? raw : const []))
        if (it is Map) {'text': '${it['text'] ?? ''}', 'checked': it['checked'] == true},
    ];

/// Tick or untick line [index].
List<Map<String, dynamic>> toggleNoteItem(List<Map<String, dynamic>> items, int index) => [
      for (var i = 0; i < items.length; i++)
        i == index ? {...items[i], 'checked': items[i]['checked'] != true} : items[i],
    ];

/// Keep's "Uncheck all items".
List<Map<String, dynamic>> uncheckAllNoteItems(List<Map<String, dynamic>> items) => [
      for (final it in items) {...it, 'checked': false},
    ];

/// Keep's "Delete checked items".
List<Map<String, dynamic>> deleteCheckedNoteItems(List<Map<String, dynamic>> items) => [
      for (final it in items)
        if (it['checked'] != true) it,
    ];

/// Move one UNTICKED line from [from] to [to], both counted among the
/// unticked lines only — which is all the editor's drag list shows.
///
/// The ticked lines keep the very slots they had. Reordering only the open
/// sublist and writing it back into the open slots is what stops a drag in
/// the visible list from silently reshuffling the folded-away ticked ones.
List<T> reorderOpenItems<T>(List<T> items, bool Function(T) isChecked, int from, int to) {
  final slots = [
    for (var i = 0; i < items.length; i++)
      if (!isChecked(items[i])) i,
  ];
  if (from < 0 || from >= slots.length || to < 0 || to >= slots.length || from == to) {
    return List<T>.of(items);
  }
  final open = [for (final s in slots) items[s]];
  final moved = open.removeAt(from);
  open.insert(to, moved);
  final out = List<T>.of(items);
  for (var k = 0; k < slots.length; k++) {
    out[slots[k]] = open[k];
  }
  return out;
}

/// "Show checkboxes": each non-blank line of the text becomes an item.
List<String> noteBodyToLines(String body) => [
      for (final l in body.split('\n'))
        if (l.trim().isNotEmpty) l.trim(),
    ];

/// "Hide checkboxes": the items' text, one per line.
String noteLinesToBody(Iterable<String> lines) => lines.where((l) => l.trim().isNotEmpty).join('\n');

/// A rough height for masonry placement: lines a card will draw.
double noteCardWeight(Map<String, dynamic> n) {
  var w = 2.0;
  if ('${n['title'] ?? ''}'.isNotEmpty) w += 1.4;
  if (n['kind'] == 'checklist') {
    final items = noteItems(n['items']);
    final open = items.where((i) => i['checked'] != true).length;
    w += (open > 8 ? 9 : open) * 1.6 + (items.length > open ? 1 : 0);
  } else {
    final body = '${n['body'] ?? ''}';
    w += ((body.length / 22).ceil() + '\n'.allMatches(body).length).clamp(0, 12).toDouble();
  }
  if ((n['labels'] as List?)?.isNotEmpty == true || parseNoteReminder(n['reminder_at']) != null) w += 1.4;
  return w;
}

// ═════════════════════════════════════════════════════════════ sheets

ShapeBorder get _sheetShape => const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24)));

Widget _sheetTitle(BuildContext context, String text) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      child: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
    );

/// The one "New" asks what to make. Returns 'note', 'list', or null.
Future<String?> showNotesNewChooser(BuildContext context) => showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      shape: _sheetShape,
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _sheetTitle(ctx, 'What would you like to make?'),
            _NewOption(
              icon: Icons.sticky_note_2_outlined,
              colour: kNotesTone,
              title: 'Note',
              hint: 'Free text: ideas, details, anything',
              onTap: () => Navigator.pop(ctx, 'note'),
            ),
            _NewOption(
              icon: Icons.check_box_outlined,
              colour: const Color(0xFF16A34A),
              title: 'List',
              hint: 'A checklist you tick off',
              onTap: () => Navigator.pop(ctx, 'list'),
            ),
          ]),
        ),
      ),
    );

class _NewOption extends StatelessWidget {
  const _NewOption({required this.icon, required this.colour, required this.title, required this.hint, required this.onTap});
  final IconData icon;
  final Color colour;
  final String title, hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Row(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: snWash(context, colour, 0.16), borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, color: snInk(colour), size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
                Text(hint, style: TextStyle(fontSize: 12.5, color: theme.colorScheme.onSurfaceVariant)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Keep's palette. Returns the chosen key, or null if dismissed.
Future<String?> showNotesPalette(BuildContext context, {String current = ''}) => showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      shape: _sheetShape,
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(0, 0, 0, 18),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _sheetTitle(ctx, 'Background colour'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(spacing: 10, runSpacing: 12, children: [
                for (final c in kNoteColours) _Swatch(colour: c, on: current == c.key, onTap: () => Navigator.pop(ctx, c.key)),
              ]),
            ),
          ]),
        ),
      ),
    );

class _Swatch extends StatelessWidget {
  const _Swatch({required this.colour, required this.on, required this.onTap});
  final NoteColour colour;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: on,
      label: colour.name,
      child: Tooltip(
        message: colour.name,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: colour.bg ?? theme.colorScheme.surface,
              shape: BoxShape.circle,
              border: Border.all(color: on ? kNotesTone : theme.colorScheme.outlineVariant, width: on ? 2.6 : 1.2),
            ),
            child: on
                ? Icon(Icons.check_rounded, size: 22, color: colour.bg != null ? kNoteInk : theme.colorScheme.onSurface)
                : colour.bg == null
                    // "No colour" has to say so, or it reads as a missing swatch.
                    ? Icon(Icons.format_color_reset_outlined, size: 19, color: theme.colorScheme.onSurfaceVariant)
                    : null,
          ),
        ),
      ),
    );
  }
}

/// Pick labels.
///
/// With [multi], each label toggles and the sheet returns the whole chosen
/// list on Done (a note's own labels). Without, a tap returns that one label
/// (the selection's "add a label"). Typing a name not yet used offers to
/// create it, as on the web. Returns null if dismissed.
Future<List<String>?> showNotesLabelPicker(
  BuildContext context, {
  required List<String> all,
  List<String> chosen = const [],
  bool multi = true,
  String title = 'Labels',
}) =>
    showModalBottomSheet<List<String>>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      shape: _sheetShape,
      builder: (_) => _LabelSheet(all: all, chosen: chosen, multi: multi, title: title),
    );

class _LabelSheet extends StatefulWidget {
  const _LabelSheet({required this.all, required this.chosen, required this.multi, required this.title});
  final List<String> all, chosen;
  final bool multi;
  final String title;

  @override
  State<_LabelSheet> createState() => _LabelSheetState();
}

class _LabelSheetState extends State<_LabelSheet> {
  final _c = TextEditingController();
  late final List<String> _all = {...widget.all, ...widget.chosen}.toList();
  late final List<String> _chosen = [...widget.chosen];

  @override
  void initState() {
    super.initState();
    _c.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _pick(String l) {
    if (!widget.multi) {
      Navigator.pop(context, [l]);
      return;
    }
    setState(() => _chosen.contains(l) ? _chosen.remove(l) : _chosen.add(l));
  }

  void _create(String name) {
    if (!widget.multi) {
      Navigator.pop(context, [name]);
      return;
    }
    setState(() {
      if (!_all.contains(name)) _all.add(name);
      if (!_chosen.contains(name)) _chosen.add(name);
      _c.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = _c.text.trim();
    final shown = _all.where((l) => l.toLowerCase().contains(name.toLowerCase())).toList();
    final exists = _all.any((l) => l.toLowerCase() == name.toLowerCase());
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.75),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _sheetTitle(context, widget.title),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: TextField(
              controller: _c,
              autofocus: _all.isEmpty,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              onSubmitted: (v) {
                final t = v.trim();
                if (t.isEmpty) return;
                final hit = _all.where((l) => l.toLowerCase() == t.toLowerCase());
                hit.isNotEmpty ? _pick(hit.first) : _create(t);
              },
              decoration: InputDecoration(
                hintText: 'Enter label name',
                prefixIcon: const Icon(SnActIcons.tag, size: 20),
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final l in shown)
                InkWell(
                  onTap: () => _pick(l),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 50),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                      child: Row(children: [
                        Icon(
                          widget.multi
                              ? (_chosen.contains(l) ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded)
                              : SnActIcons.tag,
                          color: widget.multi && _chosen.contains(l) ? kNotesLabelTone : theme.colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 14),
                        Expanded(child: Text(l, style: const TextStyle(fontSize: 15))),
                      ]),
                    ),
                  ),
                ),
              if (name.isNotEmpty && !exists)
                InkWell(
                  onTap: () => _create(name),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 50),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                      child: Row(children: [
                        const Icon(Icons.add_rounded, color: kNotesLabelTone),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text('Create “$name”',
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kNotesLabelTone)),
                        ),
                      ]),
                    ),
                  ),
                ),
              if (shown.isEmpty && name.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                  child: Text('No labels yet. Type a name to make one.',
                      style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
                ),
            ]),
          ),
          if (widget.multi)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                child: SnDialogButton(label: 'Done', primary: true, tone: kNotesLabelTone, onTap: () => Navigator.pop(context, _chosen)),
              ),
            )
          else
            SizedBox(height: 12 + MediaQuery.of(context).viewPadding.bottom),
        ]),
      ),
    );
  }
}

/// What the reminder sheet chose. [at] null means "remove the reminder";
/// the sheet itself returns null when dismissed.
class NoteReminderChoice {
  const NoteReminderChoice(this.at);
  final DateTime? at;
}

/// Keep's "Remind me": later today, tomorrow, next week, or a date and time.
Future<NoteReminderChoice?> showNotesReminderSheet(BuildContext context, {DateTime? current}) async {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final tomorrow = today.add(const Duration(days: 1));
  // Next Monday, as the web reckons it.
  final nextWeek = today.add(Duration(days: 8 - now.weekday));
  final laterToday = now.hour < 20 ? DateTime(today.year, today.month, today.day, 20) : null;
  final picked = await showSnMenu<String>(
    context,
    title: 'Remind me',
    subtitle: current == null ? 'Rings on this phone, with or without a signal' : 'Now: ${noteReminderLabel(noteReminderValue(current))}',
    items: [
      if (laterToday != null) const SnMenuItem(label: 'Later today', hint: '8:00 pm', icon: Icons.schedule_rounded, value: 'today'),
      const SnMenuItem(label: 'Tomorrow', hint: '8:00 am', icon: Icons.wb_sunny_outlined, value: 'tomorrow'),
      SnMenuItem(label: 'Next week', hint: '${_days[nextWeek.weekday - 1]}, 8:00 am', icon: Icons.date_range_outlined, value: 'week'),
      const SnMenuItem(label: 'Pick date & time', icon: Icons.edit_calendar_outlined, value: 'pick'),
      if (current != null) const SnMenuItem(label: 'Remove reminder', icon: Icons.notifications_off_outlined, value: 'off', danger: true),
    ],
  );
  switch (picked) {
    case 'today':
      return NoteReminderChoice(laterToday);
    case 'tomorrow':
      return NoteReminderChoice(DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 8));
    case 'week':
      return NoteReminderChoice(DateTime(nextWeek.year, nextWeek.month, nextWeek.day, 8));
    case 'off':
      return const NoteReminderChoice(null);
    case 'pick':
      if (!context.mounted) return null;
      final day = await showSnDatePicker(
        context,
        initial: current ?? tomorrow,
        // Yesterday is not offered: a reminder in the past cannot ring.
        first: today,
        last: DateTime(now.year + 5),
        tone: kNotesTone,
        label: 'Remind me on',
      );
      if (day == null || !context.mounted) return null;
      final t = await showSnTimePicker(
        context,
        initial: TimeOfDay.fromDateTime(current ?? DateTime(now.year, now.month, now.day, 9)),
        tone: kNotesTone,
        label: 'At what time?',
      );
      if (t == null) return null;
      return NoteReminderChoice(DateTime(day.year, day.month, day.day, t.hour, t.minute));
  }
  return null;
}

/// Edit labels: rename or delete each one across every note.
///
/// The sheet keeps its own copy of the list and changes it only once the
/// caller's [onRename] / [onDelete] has succeeded, so what it shows is what
/// the server holds.
Future<void> showNotesEditLabels(
  BuildContext context, {
  required List<String> labels,
  required Future<void> Function(String from, String to) onRename,
  required Future<void> Function(String name) onDelete,
}) =>
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      shape: _sheetShape,
      builder: (_) => _EditLabelsSheet(labels: labels, onRename: onRename, onDelete: onDelete),
    );

class _EditLabelsSheet extends StatefulWidget {
  const _EditLabelsSheet({required this.labels, required this.onRename, required this.onDelete});
  final List<String> labels;
  final Future<void> Function(String from, String to) onRename;
  final Future<void> Function(String name) onDelete;

  @override
  State<_EditLabelsSheet> createState() => _EditLabelsSheetState();
}

class _EditLabelsSheetState extends State<_EditLabelsSheet> {
  late final List<String> _labels = [...widget.labels];
  bool _busy = false;

  Future<void> _run(Future<void> Function() fn) async {
    setState(() => _busy = true);
    try {
      await fn();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Could not change that label')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rename(String l) async {
    final to = await showSnNameDialog(
      context,
      title: 'Rename label',
      label: 'Label name',
      initial: l,
      cta: 'Rename',
      icon: SnActIcons.tag,
      iconBg: const Color(0xFFEDE9FE),
      iconFg: kNotesLabelTone,
      tone: kNotesLabelTone,
      maxLength: 60,
    );
    if (to == null || to == l) return;
    await _run(() async {
      await widget.onRename(l, to);
      if (!mounted) return;
      setState(() {
        final i = _labels.indexOf(l);
        if (_labels.contains(to)) {
          _labels.remove(l);
        } else if (i >= 0) {
          _labels[i] = to;
        }
      });
    });
  }

  Future<void> _delete(String l) async {
    final ok = await showSnConfirm(
      context,
      title: 'Delete label?',
      message: 'Remove the label “$l” from every note? The notes stay.',
      confirmLabel: 'Delete label',
    );
    if (!ok) return;
    await _run(() async {
      await widget.onDelete(l);
      if (mounted) setState(() => _labels.remove(l));
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.75),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _sheetTitle(context, 'Edit labels'),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        Flexible(
          child: _labels.isEmpty
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
                  child: Text('No labels yet. Add one from a note’s menu or the note editor.',
                      style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
                )
              : ListView(shrinkWrap: true, children: [
                  for (final l in _labels)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
                      child: Row(children: [
                        const Icon(SnActIcons.tag, color: kNotesLabelTone, size: 20),
                        const SizedBox(width: 14),
                        Expanded(child: Text(l, style: const TextStyle(fontSize: 15))),
                        IconButton(
                          tooltip: 'Rename $l',
                          onPressed: _busy ? null : () => _rename(l),
                          icon: const Icon(SnActIcons.rename),
                          style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
                        ),
                        IconButton(
                          tooltip: 'Delete label $l',
                          onPressed: _busy ? null : () => _delete(l),
                          icon: const Icon(SnActIcons.trash),
                          color: theme.colorScheme.error,
                          style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
                        ),
                      ]),
                    ),
                ]),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
            child: SnDialogButton(label: 'Done', onTap: () => Navigator.pop(context)),
          ),
        ),
      ]),
    );
  }
}

/// Keep's square tick box, drawn in the note's ink so it shows on a pastel
/// card in a dark theme. The tap target is 44dp whatever the box size.
class NotesTickBox extends StatelessWidget {
  const NotesTickBox({super.key, required this.checked, required this.onTap, required this.ink, this.label, this.size = 18});
  final bool checked;
  final VoidCallback? onTap;
  final Color ink;
  final String? label;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        checked: checked,
        label: label ?? (checked ? 'Untick' : 'Tick'),
        excludeSemantics: true,
        child: InkResponse(
          onTap: onTap,
          radius: 22,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Center(
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: checked ? ink.withValues(alpha: 0.75) : Colors.transparent,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: ink.withValues(alpha: checked ? 0 : 0.6), width: 1.8),
                ),
                child: checked
                    ? Icon(Icons.check_rounded,
                        size: size - 4, color: ink.computeLuminance() > 0.5 ? Colors.black : Colors.white)
                    : null,
              ),
            ),
          ),
        ),
      );
}
