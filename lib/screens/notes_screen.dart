/// Notes — SafeNest's Google Keep, on the phone. The port of the web's
/// screens/Notes.tsx.
///
/// What Keep does, and so what this does:
///   * the banner every module has: name and count, one search, and ONE
///     "New" that asks Note or List (no separate take-a-note bar)
///   * Notes / Reminders / Archive / Bin and the labels as one chip row, with
///     Edit labels at its end; a grid/list toggle that is remembered
///   * a masonry of coloured cards, pinned ones on top; tick a checklist line
///     straight on the card; pin on the card, everything else under its ⋮
///   * long-press to select several and act on them at once from a floating
///     bar (pin, colour, label, archive, delete)
///   * Undo after archive, delete and colour, because Keep's speed depends on it
///   * a full-screen editor that is the note itself — see notes_editor.dart
///
/// Every request lives here; the editor and the sheets only say what was
/// chosen. Unfiltered Notes is read through OfflineRecords, so the list the
/// phone holds is what shows with no signal; buckets, labels and search ask the
/// computer, which is the one that knows what is archived.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../alarms.dart';
import '../api.dart';
import '../memory/reminders.dart' show noteAlarmId;
import '../offline/notice.dart';
import '../offline/records.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/notes_card.dart';
import '../widgets/notes_editor.dart';
import '../widgets/notes_kit.dart';
import '../widgets/sn_banner.dart';
import '../widgets/sn_menu.dart';
import '../widgets/sn_name_dialog.dart';
import '../widgets/sn_selection_bar.dart';
import '../widgets/sn_tone.dart';

/// Where the grid/list choice is remembered (the web's `notes.view`).
const _kViewPref = 'notes.view';

class NotesScreen extends StatefulWidget {
  const NotesScreen({super.key, this.debugNotes, this.onBulk, this.openId});

  /// A record to open as soon as the list has loaded — set when a search
  /// result is tapped, so the tap lands on the thing found and not on a list
  /// the person must search a second time.
  final int? openId;


  /// The notes to draw instead of fetching them, and a hook on what a bulk
  /// action would have sent. The same door the rest of this app uses for
  /// screens that cannot be stood up without a server — see
  /// LifeMemoryScreen.debugRows. With [debugNotes] every change is applied to
  /// the local list only; nothing reaches a network, a disk or an alarm.
  final List<Map<String, dynamic>>? debugNotes;
  final void Function(String action, List<int> ids)? onBulk;

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

/// The four buckets, with the web's chip colours.
const _buckets = <(String, String, Color)>[
  ('active', 'Notes', kNotesTone),
  ('reminders', 'Reminders', Color(0xFF2563EB)),
  ('archived', 'Archive', Color(0xFF0D9488)),
  ('trashed', 'Bin', Color(0xFFE11D48)),
];

class _NotesScreenState extends State<NotesScreen> {
  List<Map<String, dynamic>> _notes = [];
  List<String> _serverLabels = [];
  String _bucket = 'active';
  String _label = '';
  String _query = '';
  bool _loading = true;
  bool _fromCache = false;
  Loaded? _cacheInfo;
  bool _grid = true;
  final _search = TextEditingController();
  Timer? _searchDebounce;

  /// SELECTING SEVERAL AT ONCE. Long-press starts it; once anything is
  /// selected a plain tap selects too, because opening the editor mid-selection
  /// is the commonest way a multi-select is lost.
  final Set<int> _picked = <int>{};
  bool get _selecting => _picked.isNotEmpty;

  bool get _debug => widget.debugNotes != null;
  Api get _api => context.read<Session>().api;
  OfflineRecords get _records => context.read<OfflineRecords>();

  @override
  void initState() {
    super.initState();
    _restoreView();
    if (_debug) {
      _notes = [for (final n in widget.debugNotes!) Map<String, dynamic>.from(n)];
      _loading = false;
      return;
    }
    _load();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  // ═══════════════════════════════════════════════════════════ loading

  Future<void> _restoreView() async {
    try {
      final p = await SharedPreferences.getInstance();
      final list = p.getString(_kViewPref) == 'list';
      if (mounted && list == _grid) setState(() => _grid = !list);
    } catch (_) {
      // No preference store (a widget test): the grid it is.
    }
  }

  Future<void> _setGrid(bool grid) async {
    setState(() => _grid = grid);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_kViewPref, grid ? 'grid' : 'list');
    } catch (_) {
      // Remembering is a convenience; the toggle has already happened.
    }
  }


  bool _openedTarget = false;

  /// Opens [widget.openId] once, after the first load that contains it.
  void _openTarget() {
    final id = widget.openId;
    if (id == null || _openedTarget || !mounted) return;
    _openedTarget = true;
    for (final r in _notes) {
      if ('${r['id']}' == '$id') {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openEditor(r);
        });
        return;
      }
    }
  }

  Future<void> _load() async {
    if (_debug) return;
    setState(() => _loading = true);
    try {
      final plain = _bucket == 'active' && _label.isEmpty && _query.isEmpty;
      if (plain) {
        final loaded = await _records.list(_api, 'notes');
        if (!mounted) return;
        setState(() {
          _notes = [for (final r in loaded.rows) Map<String, dynamic>.from(r)];
          _fromCache = loaded.fromCache;
          _cacheInfo = loaded;
          _loading = false;
        });
        _openTarget();
        return;
      }
      // The server has no "reminders" bucket: it is the live notes that carry
      // one, soonest first — exactly what the web asks for.
      final d = await _api.get('/api/notes', {
        'bucket': _bucket == 'reminders' ? 'active' : _bucket,
        if (_label.isNotEmpty) 'label': _label,
        if (_query.isNotEmpty) 'q': _query,
      });
      if (!mounted) return;
      var items = [
        for (final e in ((d as Map)['items'] as List? ?? const [])) Map<String, dynamic>.from(e as Map),
      ];
      if (_bucket == 'reminders') {
        items = items.where((n) => parseNoteReminder(n['reminder_at']) != null).toList()
          ..sort((a, b) => '${a['reminder_at']}'.compareTo('${b['reminder_at']}'));
      }
      setState(() {
        _notes = items;
        _serverLabels = [for (final l in (d['labels'] as List? ?? const [])) '$l'];
        _fromCache = false;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Every label in use: what the server last said, plus any on the notes in
  /// hand (the cached plain view carries no label list of its own).
  List<String> get _labels {
    final all = <String>{..._serverLabels};
    if (_bucket != 'trashed') {
      for (final n in _notes) {
        for (final l in (n['labels'] as List? ?? const [])) {
          all.add('$l');
        }
      }
    }
    return all.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  void _onSearch(String v) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), () => _runSearch(v));
  }

  void _runSearch(String v) {
    _searchDebounce?.cancel();
    final q = v.trim();
    if (q == _query) return;
    setState(() {
      _query = q;
      _picked.clear();
    });
    _load();
  }

  void _setBucket(String b) {
    setState(() {
      _bucket = b;
      _label = '';
      _picked.clear();
    });
    _load();
  }

  void _setLabel(String l) {
    setState(() {
      _label = _label == l ? '' : l;
      _picked.clear();
    });
    _load();
  }

  // ═══════════════════════════════════════════════════════════ helpers

  int _idOf(Map<String, dynamic> n) => (n['id'] as num?)?.toInt() ?? 0;

  Map<String, dynamic>? _find(int id) {
    for (final n in _notes) {
      if (_idOf(n) == id) return n;
    }
    return null;
  }

  void _patchLocal(int id, Map<String, dynamic> p) => setState(() {
        _notes = [for (final n in _notes) _idOf(n) == id ? {...n, ...p} : n];
      });

  void _dropLocal(Iterable<int> ids) => setState(() {
        final gone = ids.toSet();
        _notes = [for (final n in _notes) if (!gone.contains(_idOf(n))) n];
      });

  void _snack(String text, {Future<void> Function()? undo}) {
    final m = ScaffoldMessenger.maybeOf(context);
    if (m == null) return;
    m.hideCurrentSnackBar();
    m.showSnackBar(SnackBar(
      content: Text(text),
      behavior: SnackBarBehavior.floating,
      duration: Duration(seconds: undo == null ? 3 : 6),
      action: undo == null
          ? null
          : SnackBarAction(
              label: 'Undo',
              onPressed: () async {
                try {
                  await undo();
                } catch (_) {
                  // The list still shows what is true after the reload.
                }
                if (mounted) await _load();
              },
            ),
    ));
  }

  /// Put a note's reminder in the phone's alarm queue, or take it out. Best
  /// effort: the note is saved either way, and a phone that refuses exact
  /// alarms must not make saving fail.
  Future<void> _syncAlarm(int id, Map<String, dynamic> n) async {
    if (_debug || id <= 0) return;
    try {
      final at = parseNoteReminder(n['reminder_at']);
      final binned = n['is_trashed'] == true || n['is_trashed'] == 1;
      if (at == null || binned) {
        await Alarms.instance.cancel(noteAlarmId(id));
        return;
      }
      final title = '${n['title'] ?? ''}'.trim();
      final open = noteItems(n['items']).where((i) => i['checked'] != true).length;
      final body = '${n['body'] ?? ''}'.trim();
      await Alarms.instance.schedule(
        id: noteAlarmId(id),
        title: title.isEmpty ? 'Note' : title,
        body: n['kind'] == 'checklist'
            ? '$open still to do'
            : body.isEmpty
                ? 'You asked to be reminded about this.'
                : body,
        when: at,
      );
    } catch (e) {
      debugPrint('[notes] could not set the reminder: $e');
    }
  }

  // ═══════════════════════════════════════════════════════════ one note

  /// Change some fields of one note, shown at once and sent behind it.
  Future<bool> _saveFields(int id, Map<String, dynamic> fields) async {
    final before = _find(id);
    _patchLocal(id, fields);
    if (_debug) return true;
    try {
      await _records.save(_api, 'notes', id: id, body: fields);
      if (fields.containsKey('reminder_at')) {
        await _syncAlarm(id, {...?before, ...fields});
      }
      return true;
    } catch (_) {
      _snack('Could not save that');
      await _load();
      return false;
    }
  }

  Future<void> _act(int id, String path) async {
    final n = _find(id);
    if (_debug) {
      if (path == 'pin') {
        _patchLocal(id, {'pinned': n?['pinned'] != true});
      } else {
        _dropLocal([id]);
      }
    } else {
      try {
        await _records.act(_api, 'notes', id, path);
        if (path == 'trash' || path == 'restore') {
          await _syncAlarm(id, {...?n, 'is_trashed': path == 'trash'});
        }
        await _load();
      } catch (_) {
        _snack('Could not do that');
        return;
      }
    }
    if (!mounted) return;
    // UNDO ON ARCHIVE AND BIN. Archive is a toggle on the server, so the same
    // call puts it back; the bin is not — /trash always bins — so its undo is
    // /restore.
    if (path == 'archive') {
      final was = _bucket == 'archived';
      _snack(was ? 'Note unarchived' : 'Note archived',
          undo: _debug ? () async {} : () => _records.act(_api, 'notes', id, 'archive'));
    } else if (path == 'trash') {
      _snack('Note moved to the bin', undo: _debug ? () async {} : () async {
        await _records.act(_api, 'notes', id, 'restore');
        await _syncAlarm(id, {...?n, 'is_trashed': false});
      });
    } else if (path == 'restore') {
      _snack('Note restored');
    }
  }

  Future<void> _deleteForever(int id) async {
    final n = _find(id);
    final ok = await showSnConfirm(
      context,
      title: 'Delete forever?',
      message: '“${_titleOf(n)}” is removed for good. This can’t be undone.',
      confirmLabel: 'Delete forever',
    );
    if (!ok) return;
    if (_debug) {
      _dropLocal([id]);
      return;
    }
    try {
      await _records.remove(_api, 'notes', id);
      try {
        await Alarms.instance.cancel(noteAlarmId(id));
      } catch (_) {/* no alarm to cancel */}
      _snack('Deleted for good');
      await _load();
    } catch (_) {
      _snack('Could not delete that');
    }
  }

  Future<void> _copy(int id) async {
    if (_debug) {
      final n = _find(id);
      if (n != null) {
        setState(() => _notes = [
              {...n, 'id': -DateTime.now().microsecondsSinceEpoch, 'pinned': false, 'reminder_at': null},
              ..._notes,
            ]);
      }
      _snack('Copy made');
      return;
    }
    try {
      await _api.post('/api/notes/$id/copy');
      await _load();
      _snack('Copy made');
    } catch (_) {
      _snack('Could not copy that — the computer did not answer.');
    }
  }

  Future<void> _tick(Map<String, dynamic> n, int index) =>
      _saveFields(_idOf(n), {'items': toggleNoteItem(noteItems(n['items']), index)});

  Future<void> _setColour(Map<String, dynamic> n, String colour) async {
    final id = _idOf(n);
    final before = '${n['color'] ?? 'default'}';
    if (before == colour) return;
    if (await _saveFields(id, {'color': colour})) {
      _snack('Colour changed', undo: () => _saveFields(id, {'color': before}));
    }
  }

  Future<void> _pickReminder(Map<String, dynamic> n) async {
    final r = await showNotesReminderSheet(context, current: parseNoteReminder(n['reminder_at']));
    if (r == null) return;
    await _saveFields(_idOf(n), {'reminder_at': r.at == null ? '' : noteReminderValue(r.at!)});
  }

  Future<void> _pickColour(Map<String, dynamic> n) async {
    final c = await showNotesPalette(context, current: '${n['color'] ?? 'default'}');
    if (c != null) await _setColour(n, c);
  }

  Future<void> _pickLabels(Map<String, dynamic> n) async {
    final mine = [for (final l in (n['labels'] as List? ?? const [])) '$l'];
    final ls = await showNotesLabelPicker(context, all: _labels, chosen: mine);
    if (ls != null) await _saveFields(_idOf(n), {'labels': ls});
  }

  Future<void> _noteMenu(Map<String, dynamic> n) async {
    final id = _idOf(n);
    final items = noteItems(n['items']);
    final ticked = items.where((i) => i['checked'] == true).length;
    final list = n['kind'] == 'checklist';
    final archived = _bucket == 'archived' || n['archived'] == true;
    final labels = (n['labels'] as List? ?? const []);
    await showSnMenu<void>(context, title: _titleOf(n), items: [
      SnMenuItem(label: 'Remind me', icon: Icons.add_alert_outlined, onTap: () => _pickReminder(n)),
      SnMenuItem(label: 'Background colour', icon: Icons.palette_outlined, onTap: () => _pickColour(n)),
      SnMenuItem(
        label: archived ? 'Unarchive' : 'Archive',
        icon: archived ? Icons.unarchive_outlined : SnActIcons.archive,
        onTap: () => _act(id, 'archive'),
      ),
      SnMenuItem(label: labels.isEmpty ? 'Add label' : 'Change labels', icon: SnActIcons.tag, onTap: () => _pickLabels(n)),
      SnMenuItem(label: 'Make a copy', icon: SnActIcons.copy, onTap: () => _copy(id)),
      if (list && ticked > 0)
        SnMenuItem(
          label: 'Uncheck all items',
          icon: SnActIcons.restore,
          onTap: () => _saveFields(id, {'items': uncheckAllNoteItems(items)}),
        ),
      if (list && ticked > 0)
        SnMenuItem(
          label: 'Delete checked items',
          icon: Icons.playlist_remove_rounded,
          onTap: () => _saveFields(id, {'items': deleteCheckedNoteItems(items)}),
        ),
      SnMenuItem(label: 'Delete note', icon: SnActIcons.trash, danger: true, onTap: () => _act(id, 'trash')),
    ]);
  }

  Future<void> _binMenu(Map<String, dynamic> n) async {
    final id = _idOf(n);
    await showSnMenu<void>(context, title: _titleOf(n), items: [
      SnMenuItem(label: 'Restore', icon: SnActIcons.restore, onTap: () => _act(id, 'restore')),
      SnMenuItem(label: 'Delete forever', icon: Icons.delete_forever_outlined, danger: true, onTap: () => _deleteForever(id)),
    ]);
  }

  String _titleOf(Map<String, dynamic>? n) {
    if (n == null) return 'Note';
    final t = '${n['title'] ?? ''}'.trim();
    if (t.isNotEmpty) return t;
    final b = '${n['body'] ?? ''}'.trim();
    if (b.isNotEmpty) return b.split('\n').first;
    final first = noteItems(n['items']).map((i) => '${i['text']}').firstWhere((s) => s.trim().isNotEmpty, orElse: () => '');
    return first.isEmpty ? 'Untitled note' : first;
  }

  // ═══════════════════════════════════════════════════════════ the editor

  Future<void> _new() async {
    final kind = await showNotesNewChooser(context);
    if (kind == null || !mounted) return;
    await _openEditor(null, list: kind == 'list');
  }

  Future<void> _openEditor(Map<String, dynamic>? note, {bool list = false}) async {
    final r = await openNoteEditor(context, note: note, startList: list, allLabels: _labels);
    if (r == null || !mounted) return;
    final id = note == null ? null : _idOf(note);
    if (r.body != null) await _saveNote(r.body!, id);
    if (id != null && r.then != null && mounted) {
      if (r.then == 'copy') {
        await _copy(id);
      } else {
        await _act(id, r.then!);
      }
    }
  }

  Future<void> _saveNote(Map<String, dynamic> body, int? id) async {
    if (_debug) {
      if (id != null) {
        _patchLocal(id, body);
      } else {
        setState(() => _notes = [
              {...body, 'id': -DateTime.now().microsecondsSinceEpoch, 'archived': false},
              ..._notes,
            ]);
      }
      return;
    }
    try {
      if (id != null) {
        final saved = await _records.save(_api, 'notes', id: id, body: body);
        await _syncAlarm(id, body);
        if (saved == Saved.queued) _snack('Saved on this phone — it goes to your computer when it is back');
      } else {
        await _create(body);
      }
    } catch (_) {
      _snack('Could not save the note');
    }
    await _load();
  }

  /// A new note. The server's create ignores `reminder_at` (only an edit sets
  /// it), and only the answer to a create says the new id — which the alarm
  /// needs. So a new note WITH a reminder is created directly, then given its
  /// reminder; without one it goes through the offline queue like any edit.
  Future<void> _create(Map<String, dynamic> body) async {
    final remind = '${body['reminder_at'] ?? ''}';
    if (remind.isNotEmpty) {
      try {
        final r = await _api.post('/api/notes', body);
        final id = ((r as Map)['item'] as Map?)?['id'];
        if (id is num) {
          await _api.put('/api/notes/${id.toInt()}', {'reminder_at': remind});
          await _syncAlarm(id.toInt(), body);
        }
        return;
      } on ApiError catch (e) {
        if (e.status > 0) rethrow;
        // Unreachable: save it on the phone below, without the reminder.
      }
      final saved = await _records.save(_api, 'notes', body: body);
      if (saved == Saved.queued) {
        _snack('Saved on this phone. Set the reminder again once your computer is back.');
      }
      return;
    }
    final saved = await _records.save(_api, 'notes', body: body);
    if (saved == Saved.queued) _snack('Saved on this phone — it goes to your computer when it is back');
  }

  // ═══════════════════════════════════════════════════════════ several

  Future<void> _bulk(
    String action, {
    Object? value,
    String? colour,
    List<String>? labels,
    String? done,
    Map<String, dynamic>? undoBody,
  }) async {
    final ids = _picked.toList();
    if (ids.isEmpty) return;
    setState(() => _picked.clear());
    widget.onBulk?.call(action, ids);
    if (_debug) {
      for (final id in ids) {
        final n = _find(id);
        if (n == null) continue;
        switch (action) {
          case 'pin':
            _patchLocal(id, {'pinned': value == true});
          case 'color':
            _patchLocal(id, {'color': colour});
          case 'label':
            final have = [for (final l in (n['labels'] as List? ?? const [])) '$l'];
            _patchLocal(id, {'labels': {...have, ...?labels}.toList()});
          case 'archive':
          case 'trash':
            _dropLocal([id]);
        }
      }
      _snack(done ?? _said(action, ids.length), undo: undoBody == null ? null : () async {});
      return;
    }
    try {
      await _api.post('/api/notes/bulk', {
        'action': action,
        'ids': ids,
        'value': ?value,
        'color': ?colour,
        'labels': ?labels,
      });
      if (action == 'trash') {
        for (final id in ids) {
          await _syncAlarm(id, {...?_find(id), 'is_trashed': value == true});
        }
      }
      await _load();
      // UNDO: a mis-tap that archives eleven notes cannot be unpicked by hand
      // afterwards — you no longer know which eleven.
      _snack(done ?? _said(action, ids.length),
          undo: undoBody == null
              ? null
              : () => _api.post('/api/notes/bulk', {'action': action, 'ids': ids, ...undoBody}));
    } catch (_) {
      _snack('Could not reach your SafeNest — nothing changed.');
    }
  }

  String _said(String action, int n) {
    final what = n == 1 ? 'note' : 'notes';
    return switch (action) {
      'archive' => '$n $what archived',
      'trash' => '$n $what moved to the bin',
      'pin' => '$n $what pinned',
      'color' => '$n $what recoloured',
      'label' => '$n $what labelled',
      _ => '$n $what changed',
    };
  }

  Future<void> _bulkColour() async {
    final c = await showNotesPalette(context);
    if (c != null) await _bulk('color', colour: c);
  }

  Future<void> _bulkLabel() async {
    final ls = await showNotesLabelPicker(context, all: _labels, multi: false, title: 'Add a label');
    if (ls == null || ls.isEmpty) return;
    final l = ls.first;
    await _bulk('label', labels: [l], done: 'Label “$l” added', undoBody: {'action': 'unlabel', 'labels': [l]});
  }

  Future<void> _bulkDeleteForever() async {
    final ids = _picked.toList();
    final ok = await showSnConfirm(
      context,
      title: 'Delete forever?',
      message: '${ids.length} note${ids.length == 1 ? '' : 's'} will be removed for good. This can’t be undone.',
      confirmLabel: 'Delete forever',
    );
    if (!ok || !mounted) return;
    setState(() => _picked.clear());
    if (_debug) {
      _dropLocal(ids);
      return;
    }
    var failed = 0;
    for (final id in ids) {
      try {
        await _records.remove(_api, 'notes', id);
        try {
          await Alarms.instance.cancel(noteAlarmId(id));
        } catch (_) {/* no alarm to cancel */}
      } catch (_) {
        failed++;
      }
    }
    await _load();
    _snack(failed == 0 ? 'Deleted for good' : 'Could not delete $failed of them');
  }

  Future<void> _emptyBin() async {
    final ids = [for (final n in _notes) _idOf(n)];
    if (ids.isEmpty) return;
    setState(() => _picked
      ..clear()
      ..addAll(ids));
    await _bulkDeleteForever();
    if (mounted) setState(_picked.clear);
  }

  // ═══════════════════════════════════════════════════════════ labels

  /// Every note (live and archived) carrying [label].
  Future<List<int>> _idsWithLabel(String label) async {
    if (_debug) {
      return [
        for (final n in _notes)
          if ((n['labels'] as List? ?? const []).contains(label)) _idOf(n),
      ];
    }
    final ids = <int>[];
    for (final b in ['active', 'archived']) {
      final d = await _api.get('/api/notes', {'bucket': b, 'label': label});
      for (final e in ((d as Map)['items'] as List? ?? const [])) {
        final id = (e as Map)['id'];
        if (id is num) ids.add(id.toInt());
      }
    }
    return ids;
  }

  Future<void> _renameLabel(String from, String to) async {
    final ids = await _idsWithLabel(from);
    if (_debug) {
      for (final id in ids) {
        final have = [for (final l in (_find(id)?['labels'] as List? ?? const [])) '$l'];
        _patchLocal(id, {'labels': {for (final l in have) l == from ? to : l}.toList()});
      }
    } else if (ids.isNotEmpty) {
      await _api.post('/api/notes/bulk', {'action': 'label', 'ids': ids, 'labels': [to]});
      await _api.post('/api/notes/bulk', {'action': 'unlabel', 'ids': ids, 'labels': [from]});
    }
    _serverLabels = [for (final l in _serverLabels) if (l != from) l, if (!_serverLabels.contains(to)) to];
    if (_label == from) _label = to;
    await _load();
    if (mounted) setState(() {});
  }

  Future<void> _deleteLabel(String name) async {
    final ids = await _idsWithLabel(name);
    if (_debug) {
      for (final id in ids) {
        final have = [for (final l in (_find(id)?['labels'] as List? ?? const [])) '$l'];
        _patchLocal(id, {'labels': [for (final l in have) if (l != name) l]});
      }
    } else if (ids.isNotEmpty) {
      await _api.post('/api/notes/bulk', {'action': 'unlabel', 'ids': ids, 'labels': [name]});
    }
    _serverLabels = [for (final l in _serverLabels) if (l != name) l];
    if (_label == name) _label = '';
    await _load();
    if (mounted) setState(() {});
  }

  // ═══════════════════════════════════════════════════════════ build

  String get _countLine {
    if (_loading) return 'Loading…';
    final n = _notes.length;
    return switch (_bucket) {
      'trashed' => '$n in the bin',
      'archived' => '$n archived',
      'reminders' => '$n with reminders',
      _ => '$n ${n == 1 ? 'note' : 'notes'}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    final selNotes = _notes.where((n) => _picked.contains(_idOf(n))).toList();
    final allPinned = selNotes.isNotEmpty && selNotes.every((n) => n['pinned'] == true);
    final binned = _bucket == 'trashed';
    final archived = _bucket == 'archived';
    final labels = _labels;

    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selecting) setState(_picked.clear);
      },
      child: Scaffold(
        body: SnBandSafeArea(
          colours: SnBannerColours.fromTone(kNotesTone),
          bottom: false,
          child: Stack(children: [
            Column(children: [
              SnModuleBanner(
                bleed: true,
                title: 'Notes',
                icon: Icons.lightbulb_outline_rounded,
                subtitle: _countLine,
                colours: SnBannerColours.fromTone(kNotesTone),
                onBack: canPop ? () => Navigator.of(context).maybePop() : null,
                onNew: _new,
                actions: [
                  SnBannerButton(
                    label: _grid ? 'List view' : 'Grid view',
                    icon: _grid ? Icons.view_agenda_outlined : Icons.grid_view_rounded,
                    showLabel: false,
                    onTap: () => _setGrid(!_grid),
                  ),
                ],
                searchHint: 'Search notes and checklists',
                searchController: _search,
                onSearchChanged: _onSearch,
                onSearchSubmitted: _runSearch,
              ),
              SnChipRow(children: [
                for (final b in _buckets)
                  SnChip(
                    label: b.$2,
                    colour: b.$3,
                    selected: _bucket == b.$1,
                    count: _bucket == b.$1 && !_loading ? _notes.length : null,
                    onTap: () => _setBucket(b.$1),
                  ),
                for (final l in labels)
                  SnChip(
                    label: l,
                    icon: SnActIcons.tag,
                    colour: kNotesLabelTone,
                    selected: _label == l,
                    onTap: () => _setLabel(l),
                  ),
                SnChip(
                  label: 'Edit labels',
                  icon: SnActIcons.rename,
                  colour: const Color(0xFF475569),
                  onTap: () => showNotesEditLabels(context, labels: labels, onRename: _renameLabel, onDelete: _deleteLabel),
                ),
              ]),
              if (_fromCache && !_loading)
                OfflineNotice(
                  why: _cacheInfo?.why,
                  asOf: _cacheInfo?.asOf,
                  detail: _cacheInfo?.detail,
                  onRetry: _load,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                ),
              Expanded(child: _body()),
            ]),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SnSelectionBar(
                visible: _selecting,
                count: _picked.length,
                onClose: () => setState(_picked.clear),
                actions: binned
                    ? [
                        SnSelAction(
                          icon: SnActIcons.restore,
                          label: 'Restore',
                          onTap: () => _bulk('trash', value: false, done: 'Notes restored'),
                        ),
                        SnSelAction(icon: Icons.delete_forever_outlined, label: 'Delete', danger: true, onTap: _bulkDeleteForever),
                      ]
                    : [
                        SnSelAction(
                          icon: allPinned ? Icons.push_pin_rounded : SnActIcons.pin,
                          label: allPinned ? 'Unpin' : 'Pin',
                          onTap: () => _bulk('pin',
                              value: !allPinned,
                              done: allPinned ? '${_picked.length} unpinned' : null,
                              undoBody: {'value': allPinned}),
                        ),
                        SnSelAction(icon: Icons.palette_outlined, label: 'Colour', onTap: _bulkColour),
                        SnSelAction(icon: SnActIcons.tag, label: 'Label', onTap: _bulkLabel),
                        SnSelAction(
                          icon: archived ? Icons.unarchive_outlined : SnActIcons.archive,
                          label: archived ? 'Unarchive' : 'Archive',
                          onTap: () => _bulk('archive',
                              value: !archived,
                              done: archived ? 'Notes unarchived' : null,
                              undoBody: {'value': archived}),
                        ),
                        SnSelAction(
                          icon: SnActIcons.trash,
                          label: 'Delete',
                          danger: true,
                          onTap: () => _bulk('trash', value: true, undoBody: {'value': false}),
                        ),
                      ],
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final binned = _bucket == 'trashed';
    final pinned = _notes.where((n) => n['pinned'] == true).toList();
    final others = _notes.where((n) => n['pinned'] != true).toList();
    final bottomPad = 24 + MediaQuery.of(context).viewPadding.bottom + (_selecting ? 90 : 0);
    final theme = Theme.of(context);

    final children = <Widget>[
      if (binned && _notes.isNotEmpty)
        Container(
          margin: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
          decoration: BoxDecoration(
            color: theme.brightness == Brightness.dark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(children: [
            Icon(SnActIcons.info, size: 16, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(
              child: Text('Notes in the bin can be restored, or deleted for good from each note’s menu.',
                  style: TextStyle(fontSize: 12.5, color: theme.colorScheme.onSurfaceVariant)),
            ),
            TextButton(
              onPressed: _emptyBin,
              style: TextButton.styleFrom(foregroundColor: kDanger, minimumSize: const Size(44, 44)),
              child: const Text('Empty bin'),
            ),
          ]),
        ),
      if (_notes.isEmpty)
        _empty()
      else if (_bucket == 'active' && pinned.isNotEmpty) ...[
        _section('Pinned', icon: Icons.push_pin_outlined),
        _layout(pinned),
        if (others.isNotEmpty) ...[_section('Others'), _layout(others)],
      ] else
        _layout(_notes),
    ];

    return RefreshIndicator(
      onRefresh: _debug ? () async {} : _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(10, 4, 10, bottomPad),
        children: children,
      ),
    );
  }

  Widget _section(String t, {IconData? icon}) {
    final c = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: Row(children: [
        if (icon != null) ...[Icon(icon, size: 14, color: c), const SizedBox(width: 4)],
        Text(t.toUpperCase(),
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: c)),
      ]),
    );
  }

  Widget _empty() {
    final theme = Theme.of(context);
    final (icon, title, hint) = switch (_bucket) {
      _ when _query.isNotEmpty => (Icons.search_off_rounded, 'No notes match that', ''),
      'reminders' => (Icons.notifications_none_rounded, 'Notes with upcoming reminders appear here', 'Open a note and tap the bell to set one.'),
      'archived' => (SnActIcons.archive, 'Your archived notes appear here', ''),
      'trashed' => (SnActIcons.trash, 'No notes in the bin', ''),
      _ => (Icons.lightbulb_outline_rounded, 'Notes you add appear here', 'Tap New for a note or a checklist.'),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
      child: Column(children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(color: snWash(context, kNotesTone, 0.14), shape: BoxShape.circle),
          child: Icon(icon, size: 34, color: snInk(kNotesTone)),
        ),
        const SizedBox(height: 14),
        Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        if (hint.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(hint, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: theme.colorScheme.onSurfaceVariant)),
        ],
      ]),
    );
  }

  /// Grid: a two-column masonry, each card placed in the shorter column so
  /// uneven heights interleave like Keep. List: one card the screen's width.
  Widget _layout(List<Map<String, dynamic>> notes) {
    if (!_grid) {
      return Column(children: [for (final n in notes) _card(n, wide: true)]);
    }
    final left = <Widget>[], right = <Widget>[];
    var hl = 0.0, hr = 0.0;
    for (final n in notes) {
      final w = noteCardWeight(n);
      if (hl <= hr) {
        left.add(_card(n));
        hl += w;
      } else {
        right.add(_card(n));
        hr += w;
      }
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: Column(children: left)),
      Expanded(child: Column(children: right)),
    ]);
  }

  Widget _card(Map<String, dynamic> n, {bool wide = false}) {
    final id = _idOf(n);
    final binned = _bucket == 'trashed';
    void toggle() => setState(() {
          if (!_picked.remove(id)) _picked.add(id);
        });
    return NoteCard(
      key: ValueKey('note-$id'),
      note: n,
      wide: wide,
      selected: _picked.contains(id),
      onTap: _selecting ? toggle : () => binned ? _binMenu(n) : _openEditor(n),
      onLongPress: toggle,
      onTick: binned || _selecting ? null : (i) => _tick(n, i),
      onPin: binned ? null : () => _act(id, 'pin'),
      onMore: () => binned ? _binMenu(n) : _noteMenu(n),
    );
  }
}
