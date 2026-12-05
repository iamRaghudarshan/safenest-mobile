/// The note editor — the phone half of the web's `NoteEditor` (Notes.tsx,
/// `.ne-*`), as a full-screen page rather than a centred sheet.
///
/// The editor IS the note, as in Keep: borderless title and text on the
/// note's own colour, ticked lines folded under "N checked items", unticked
/// ones draggable by their grip, and a toolbar along the bottom. It saves on
/// close (back, the system back gesture, or Done), and an untouched new note
/// is simply dropped. It never talks to the server itself: it hands the
/// screen a body to save and, optionally, one thing to do next (archive,
/// delete, copy), so every request and every Undo lives in one place.
library;

import 'dart:convert';

import 'package:flutter/material.dart';

import 'notes_card.dart' show snNotesPinColour;
import 'notes_kit.dart';
import 'sn_menu.dart';

/// What the editor asks the screen to do once it closes.
class NoteEditorResult {
  const NoteEditorResult({this.body, this.then});

  /// The fields to save, or null when nothing changed (or a new note was
  /// left empty or discarded).
  final Map<String, dynamic>? body;

  /// 'archive', 'trash', 'copy' — run on the note after [body] is saved.
  final String? then;
}

/// Open the editor. [note] null starts a new note; [startList] makes that new
/// note a checklist.
Future<NoteEditorResult?> openNoteEditor(
  BuildContext context, {
  Map<String, dynamic>? note,
  bool startList = false,
  List<String> allLabels = const [],
}) =>
    Navigator.of(context).push<NoteEditorResult>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => NoteEditorPage(note: note, startList: startList, allLabels: allLabels),
    ));

class _Line {
  _Line(String text, this.checked)
      : id = _next++,
        c = TextEditingController(text: text),
        f = FocusNode();
  static int _next = 0;
  final int id;
  final TextEditingController c;
  final FocusNode f;
  bool checked;

  void dispose() {
    c.dispose();
    f.dispose();
  }
}

class NoteEditorPage extends StatefulWidget {
  const NoteEditorPage({super.key, this.note, this.startList = false, this.allLabels = const []});
  final Map<String, dynamic>? note;
  final bool startList;
  final List<String> allLabels;

  @override
  State<NoteEditorPage> createState() => _NoteEditorPageState();
}

class _NoteEditorPageState extends State<NoteEditorPage> {
  late final TextEditingController _title;
  late final TextEditingController _body;
  late String _kind;
  late String _color;
  late List<String> _labels;
  late bool _pinned;
  DateTime? _remindAt;
  late List<_Line> _lines;
  bool _showTicked = false;
  late final String _initial;
  bool _closing = false;

  Map<String, dynamic>? get _note => widget.note;
  bool get _isNew => _note == null;
  bool get _trashed => _note?['is_trashed'] == true || _note?['is_trashed'] == 1;

  @override
  void initState() {
    super.initState();
    final n = _note;
    _title = TextEditingController(text: '${n?['title'] ?? ''}');
    _body = TextEditingController(text: '${n?['body'] ?? ''}');
    _kind = n == null ? (widget.startList ? 'checklist' : 'note') : (n['kind'] == 'checklist' ? 'checklist' : 'note');
    _color = '${n?['color'] ?? 'default'}';
    _labels = [for (final l in (n?['labels'] as List? ?? const [])) '$l'];
    _pinned = n?['pinned'] == true;
    _remindAt = parseNoteReminder(n?['reminder_at']);
    _lines = [for (final it in noteItems(n?['items'])) _Line('${it['text']}', it['checked'] == true)];
    if (_lines.isEmpty) _lines = [_Line('', false)];
    _initial = jsonEncode(_payload());
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  Map<String, dynamic> _payload() => {
        'title': _title.text.trim(),
        'kind': _kind,
        'color': _color,
        'labels': _labels,
        'pinned': _pinned,
        // Empty clears it: an absent key would mean "leave it", which would
        // make a reminder impossible to take off.
        'reminder_at': _remindAt == null ? '' : noteReminderValue(_remindAt!),
        'body': _kind == 'note' ? _body.text : '',
        'items': _kind == 'checklist'
            ? [
                for (final l in _lines)
                  if (l.c.text.trim().isNotEmpty) {'text': l.c.text.trim(), 'checked': l.checked},
              ]
            : <Map<String, dynamic>>[],
      };

  bool get _empty =>
      _title.text.trim().isEmpty && _body.text.trim().isEmpty && !_lines.any((l) => l.c.text.trim().isNotEmpty);

  /// Keep saves on close. Unchanged saves nothing; an empty new note is dropped.
  void _close({String? then, bool discard = false}) {
    if (_closing) return;
    _closing = true;
    final p = _payload();
    Map<String, dynamic>? body;
    if (!discard && !(_isNew && _empty) && jsonEncode(p) != _initial) body = p;
    Navigator.of(context).pop(NoteEditorResult(body: body, then: then));
  }

  // ------------------------------------------------------------ checklist

  void _addAfter(int index) {
    final line = _Line('', false);
    setState(() => _lines.insert(index + 1, line));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) line.f.requestFocus();
    });
  }

  void _addAtEnd() => _addAfter(_lines.length - 1);

  void _remove(_Line l) {
    setState(() {
      _lines.remove(l);
      if (_lines.isEmpty) _lines.add(_Line('', false));
    });
    // Disposed after the frame: the field may still be mounted this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => l.dispose());
  }

  void _uncheckAll() => setState(() {
        for (final l in _lines) {
          l.checked = false;
        }
      });

  void _deleteChecked() {
    final gone = _lines.where((l) => l.checked).toList();
    setState(() {
      _lines.removeWhere((l) => l.checked);
      if (_lines.isEmpty) _lines.add(_Line('', false));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final l in gone) {
        l.dispose();
      }
    });
  }

  void _toChecklist() {
    final lines = noteBodyToLines(_body.text);
    for (final l in _lines) {
      l.dispose();
    }
    setState(() {
      _lines = lines.isEmpty ? [_Line('', false)] : [for (final t in lines) _Line(t, false)];
      _kind = 'checklist';
    });
  }

  void _toNote() {
    _body.text = noteLinesToBody(_lines.map((l) => l.c.text));
    setState(() => _kind = 'note');
  }

  // ------------------------------------------------------------ choosers

  Future<void> _pickReminder() async {
    final r = await showNotesReminderSheet(context, current: _remindAt);
    if (r != null && mounted) setState(() => _remindAt = r.at);
  }

  Future<void> _pickColour() async {
    final c = await showNotesPalette(context, current: _color);
    if (c != null && mounted) setState(() => _color = c);
  }

  Future<void> _pickLabels() async {
    final ls = await showNotesLabelPicker(context, all: widget.allLabels, chosen: _labels);
    if (ls != null && mounted) setState(() => _labels = ls);
  }

  Future<void> _more() async {
    final ticked = _lines.where((l) => l.checked).length;
    final list = _kind == 'checklist';
    await showSnMenu<void>(context, items: [
      if (list) SnMenuItem(label: 'Uncheck all items', icon: SnActIcons.restore, enabled: ticked > 0, onTap: _uncheckAll),
      if (list) SnMenuItem(label: 'Delete checked items', icon: Icons.playlist_remove_rounded, enabled: ticked > 0, onTap: _deleteChecked),
      if (list)
        SnMenuItem(label: 'Hide checkboxes', icon: Icons.notes_rounded, onTap: _toNote)
      else
        SnMenuItem(label: 'Show checkboxes', icon: Icons.check_box_outlined, onTap: _toChecklist),
      if (!_isNew) SnMenuItem(label: 'Make a copy', icon: SnActIcons.copy, onTap: () => _close(then: 'copy')),
      if (!_isNew && !_trashed)
        SnMenuItem(label: 'Delete note', icon: SnActIcons.trash, danger: true, onTap: () => _close(then: 'trash')),
      if (_isNew) SnMenuItem(label: 'Discard', icon: SnActIcons.trash, danger: true, onTap: () => _close(discard: true)),
    ]);
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bg = noteBg(_color);
    final surface = bg ?? theme.colorScheme.surface;
    final ink = bg != null ? kNoteInk : theme.colorScheme.onSurface;
    final soft = bg != null ? kNoteInkSoft : theme.colorScheme.onSurfaceVariant;
    final rem = _remindAt == null ? null : noteReminderLabel(noteReminderValue(_remindAt!));
    final past = _remindAt != null && _remindAt!.isBefore(DateTime.now());
    final archived = _note?['archived'] == true;
    final edited = DateTime.tryParse('${_note?['updated_at'] ?? ''}'.replaceFirst(' ', 'T'));

    InputDecoration plain(String hint, {double size = 16}) => InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: soft.withValues(alpha: 0.8), fontSize: size),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 10),
        );

    final open = [for (final l in _lines) if (!l.checked) l];
    final ticked = [for (final l in _lines) if (l.checked) l];

    Widget row(_Line l, {int? dragIndex}) => Row(
          key: ValueKey(l.id),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (dragIndex != null)
              ReorderableDragStartListener(
                index: dragIndex,
                child: Semantics(
                  label: 'Drag to reorder',
                  child: SizedBox(width: 32, height: 44, child: Icon(Icons.drag_indicator_rounded, size: 20, color: soft)),
                ),
              )
            else
              const SizedBox(width: 32),
            NotesTickBox(
              checked: l.checked,
              ink: ink,
              onTap: () => setState(() => l.checked = !l.checked),
            ),
            Expanded(
              // A field that grows with its text, so a long item wraps inside
              // the note instead of scrolling sideways out of sight.
              child: TextField(
                controller: l.c,
                focusNode: l.f,
                maxLines: null,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.next,
                textCapitalization: TextCapitalization.sentences,
                onSubmitted: (_) => _addAfter(_lines.indexOf(l)),
                style: TextStyle(
                  fontSize: 16,
                  color: l.checked ? soft : ink,
                  decoration: l.checked ? TextDecoration.lineThrough : null,
                ),
                cursorColor: ink,
                decoration: plain('List item'),
              ),
            ),
            IconButton(
              tooltip: 'Remove item',
              onPressed: () => _remove(l),
              icon: const Icon(Icons.close_rounded, size: 18),
              color: soft,
              style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
            ),
          ],
        );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
        backgroundColor: surface,
        appBar: AppBar(
          backgroundColor: surface,
          surfaceTintColor: Colors.transparent,
          foregroundColor: ink,
          elevation: 0,
          leading: IconButton(
            tooltip: 'Save and close',
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: _close,
          ),
          actions: [
            IconButton(
              tooltip: _pinned ? 'Unpin' : 'Pin',
              onPressed: () => setState(() => _pinned = !_pinned),
              icon: Icon(_pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined),
              color: _pinned ? snNotesPinColour(bg) : ink,
            ),
            IconButton(
              tooltip: 'Remind me',
              onPressed: _pickReminder,
              icon: Icon(_remindAt == null ? Icons.add_alert_outlined : Icons.notifications_active_outlined),
            ),
            if (!_isNew && !_trashed)
              IconButton(
                tooltip: archived ? 'Unarchive' : 'Archive',
                onPressed: () => _close(then: 'archive'),
                icon: Icon(archived ? Icons.unarchive_outlined : SnActIcons.archive),
              ),
            const SizedBox(width: 4),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(0, 0, 0, 24),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: TextField(
                controller: _title,
                autofocus: _isNew && _kind == 'note',
                maxLines: null,
                textCapitalization: TextCapitalization.sentences,
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: ink),
                cursorColor: ink,
                decoration: plain('Title', size: 22),
              ),
            ),
            if (_kind == 'note')
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: TextField(
                  controller: _body,
                  autofocus: false,
                  maxLines: null,
                  minLines: 6,
                  keyboardType: TextInputType.multiline,
                  textCapitalization: TextCapitalization.sentences,
                  style: TextStyle(fontSize: 16, height: 1.45, color: ink),
                  cursorColor: ink,
                  decoration: plain('Take a note…'),
                ),
              )
            else ...[
              ReorderableListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                padding: const EdgeInsets.only(left: 4, right: 8),
                itemCount: open.length,
                proxyDecorator: (child, _, _) => Material(color: surface, elevation: 4, child: child),
                onReorderItem: (from, to) {
                  setState(() => _lines = reorderOpenItems(_lines, (l) => l.checked, from, to));
                },
                itemBuilder: (_, i) => row(open[i], dragIndex: i),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 36),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _addAtEnd,
                    style: TextButton.styleFrom(foregroundColor: soft, minimumSize: const Size(44, 44)),
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('List item'),
                  ),
                ),
              ),
              if (ticked.isNotEmpty) ...[
                Divider(indent: 20, endIndent: 20, color: ink.withValues(alpha: 0.12)),
                InkWell(
                  onTap: () => setState(() => _showTicked = !_showTicked),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Row(children: [
                        AnimatedRotation(
                          turns: _showTicked ? 0.5 : 0,
                          duration: const Duration(milliseconds: 160),
                          child: Icon(Icons.expand_more_rounded, color: soft),
                        ),
                        const SizedBox(width: 8),
                        Text('${ticked.length} checked item${ticked.length == 1 ? '' : 's'}',
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: soft)),
                      ]),
                    ),
                  ),
                ),
                if (_showTicked)
                  Padding(
                    padding: const EdgeInsets.only(left: 4, right: 8),
                    child: Column(children: [for (final l in ticked) row(l)]),
                  ),
              ],
            ],
            if (rem != null || _labels.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Wrap(spacing: 6, runSpacing: 6, children: [
                  if (rem != null)
                    InputChip(
                      avatar: Icon(Icons.notifications_none_rounded, size: 16, color: ink),
                      label: Text(rem,
                          style: TextStyle(color: ink, decoration: past ? TextDecoration.lineThrough : null)),
                      backgroundColor: ink.withValues(alpha: 0.07),
                      side: BorderSide.none,
                      deleteIconColor: ink,
                      onPressed: _pickReminder,
                      onDeleted: () => setState(() => _remindAt = null),
                      deleteButtonTooltipMessage: 'Remove reminder',
                    ),
                  for (final l in _labels)
                    InputChip(
                      label: Text(l, style: TextStyle(color: ink)),
                      backgroundColor: ink.withValues(alpha: 0.07),
                      side: BorderSide.none,
                      deleteIconColor: ink,
                      onPressed: _pickLabels,
                      onDeleted: () => setState(() => _labels = [..._labels]..remove(l)),
                      deleteButtonTooltipMessage: 'Remove $l',
                    ),
                ]),
              ),
            if (edited != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: Text('Edited ${_editedText(edited)}',
                    textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: soft)),
              ),
          ],
        ),
        bottomNavigationBar: Material(
          color: surface,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 2, 8, 2),
              child: Row(children: [
                _BarBtn(icon: Icons.palette_outlined, tip: 'Background colour', ink: ink, onTap: _pickColour),
                _BarBtn(icon: SnActIcons.tag, tip: 'Labels', ink: ink, onTap: _pickLabels),
                _BarBtn(
                  icon: _kind == 'note' ? Icons.check_box_outlined : Icons.notes_rounded,
                  tip: _kind == 'note' ? 'Show checkboxes' : 'Hide checkboxes',
                  ink: ink,
                  onTap: _kind == 'note' ? _toChecklist : _toNote,
                ),
                _BarBtn(icon: Icons.more_vert_rounded, tip: 'More', ink: ink, onTap: _more),
                const Spacer(),
                TextButton(
                  onPressed: _close,
                  style: TextButton.styleFrom(
                    foregroundColor: bg != null ? kNoteInk : kNotesTone,
                    minimumSize: const Size(64, 44),
                    textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  child: const Text('Done'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  static String _editedText(DateTime d) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final now = DateTime.now();
    final clock = notesClock(d.hour, d.minute);
    if (d.year == now.year && d.month == now.month && d.day == now.day) return clock;
    return '${d.day} ${months[d.month - 1]}${d.year != now.year ? ' ${d.year}' : ''}, $clock';
  }
}

class _BarBtn extends StatelessWidget {
  const _BarBtn({required this.icon, required this.tip, required this.ink, required this.onTap});
  final IconData icon;
  final String tip;
  final Color ink;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tip,
        onPressed: onTap,
        icon: Icon(icon, size: 22),
        color: ink,
        style: IconButton.styleFrom(minimumSize: const Size(46, 46)),
      );
}
