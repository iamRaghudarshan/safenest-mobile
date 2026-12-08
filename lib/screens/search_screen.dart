/// Search everything at once: what a person keeps, and where the app can go.
///
/// Two sources, merged on one screen (design SA, "Aurora search", 7 Dec 2026):
///
///  * `/api/search` — records, files, notes, photos, albums, habits, memories,
///    matched forgivingly on the computer (any word order, small typos) and
///    already grouped and ranked:
///      {query, total, relaxed?, groups: [{kind, label, count, items:[…]}]}
///  * `matchDestinations` — the app's own screens and settings, matched on the
///    phone at every keystroke, so "dark mode" works with the computer asleep.
///
/// A tapped result opens THE THING, not its module: a note opens in the editor,
/// a photo in the viewer, an expense in its form. A search that ends on a list
/// you have to search again has not finished.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api.dart';
import '../memory/dictation.dart';
import '../modules.dart';
import '../search_destinations.dart';
import '../session.dart';
import '../theme.dart';
import '../update.dart';
import '../widgets/aurora_header.dart' show kAurora;
import '../widgets/brand_button.dart';
import '../widgets/home_shortcuts_sheet.dart';
import 'activity_screen.dart';
import 'app_lock_settings_screen.dart';
import 'backup_screen.dart';
import 'doc_preview.dart';
import 'gallery_screen.dart' show Photo;
import 'habits_screen.dart';
import 'library_tabs.dart';
import 'masters_screen.dart';
import 'module_list_screen.dart';
import 'notes_screen.dart';
import 'notifications_screen.dart';
import 'offline_screen.dart';
import 'photo_viewer.dart';
import 'storage_screen.dart';
import 'sync_screen.dart';
import 'two_step_settings_screen.dart';

/// The filter chips, and which result kinds each one holds.
const _cats = <(String, String, IconData, Set<String>)>[
  ('photos', 'Photos', Icons.photo_outlined, {'photos', 'albums', 'people'}),
  ('files', 'Files', Icons.description_outlined, {'documents', 'folders'}),
  ('notes', 'Notes', Icons.sticky_note_2_outlined, {'notes'}),
  (
    'money',
    'Money',
    Icons.currency_rupee,
    {'expenses', 'cards', 'loans', 'insurance', 'investments'},
  ),
  (
    'plans',
    'Reminders',
    Icons.notifications_none,
    {'reminders', 'todos', 'habits'},
  ),
  ('more', 'More', Icons.more_horiz, {'memories', 'vault'}),
];

String _catOf(String kind) {
  for (final c in _cats) {
    if (c.$4.contains(kind)) return c.$1;
  }
  return 'more';
}

/// The deepest "Show more" goes, per kind (the server's own ceiling).
const _maxDepth = 200;

const _kRecent = 'search_recent_v1';
const _maxRecent = 10;

class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.onOpen,
    this.initialResults,
    this.allowed,
    this.appName = 'SafeNest',
    this.dictation,
    this.initialFilter,
    this.fetch,
  });

  /// For tests — start on a filter chip.
  final String? initialFilter;

  /// For tests — answer GET requests without a server.
  final Future<dynamic> Function(String path, Map<String, String> query)? fetch;

  /// Opens a module by key, for results that have no screen of their own.
  final void Function(String key) onOpen;

  /// For tests — render results without a server.
  final Map<String, dynamic>? initialResults;

  /// Modules this account may open, so "Go to" never offers a barred one.
  final Set<String>? allowed;
  final String appName;

  /// The microphone; a fake in tests.
  final Dictation? dictation;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _field = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;
  late final Dictation _mic = widget.dictation ?? PlatformDictation();
  bool _micReady = false;

  Map<String, dynamic>? _results;
  List<Map<String, dynamic>> _people = const [];
  List<Destination> _places = const [];
  List<String> _recent = const [];

  bool _loading = false;
  String? _error;
  String _query = '';

  /// 'all', or one of [_cats]' keys, or 'settings'.
  String _filter = 'all';

  /// Newest request; a slow early answer must not overwrite a later one.
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _loadRecent();
    _mic.available().then((ok) {
      if (mounted) setState(() => _micReady = ok);
    });
    if (widget.initialResults != null) {
      _results = widget.initialResults;
      _query = '${_results!['query'] ?? ''}';
      _filter = widget.initialFilter ?? _filter;
      _field.text = _query;
      _places = _match(_query);
      return;
    }
    // Straight to the keyboard. Somebody who opened search is going to type.
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _mic.cancel();
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  // ── recent searches ─────────────────────────────────────────────────────────

  Future<void> _loadRecent() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_kRecent);
      final list = raw == null ? const [] : (jsonDecode(raw) as List);
      if (mounted) setState(() => _recent = [for (final s in list) '$s']);
    } catch (_) {
      // No preference store (a test) or a damaged value: start with none.
    }
  }

  Future<void> _saveRecent(List<String> list) async {
    setState(() => _recent = list);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_kRecent, jsonEncode(list));
    } catch (_) {
      /* remembering is a convenience */
    }
  }

  /// Remembered only when the person ACTED on it — tapped a result or pressed
  /// search — so the list holds finished searches, not every half-typed word.
  void _remember() {
    final q = _query.trim();
    if (q.length < 2) return;
    final list = [
      q,
      ..._recent.where((r) => r.toLowerCase() != q.toLowerCase()),
    ];
    _saveRecent(list.take(_maxRecent).toList());
  }

  // ── searching ───────────────────────────────────────────────────────────────

  List<Destination> _match(String v) => matchDestinations(
    v,
    allowed: widget.allowed,
    android: defaultTargetPlatform == TargetPlatform.android,
  );

  void _typed(String v) {
    setState(() => _places = _match(v));
    _debounce?.cancel();
    // A request per keystroke would search five times for "HDFC".
    _debounce = Timer(const Duration(milliseconds: 300), () => _run(v.trim()));
  }

  /// Put [q] in the box and search it now (a recent search, a suggestion,
  /// something spoken).
  void _searchFor(String q) {
    _field.text = q;
    _field.selection = TextSelection.collapsed(offset: q.length);
    setState(() {
      _places = _match(q);
      _filter = 'all';
    });
    _run(q, force: true).then((_) => _remember());
  }

  Future<void> _run(String q, {bool force = false}) async {
    if (q == _query && !force) return;
    final mine = ++_seq;
    setState(() {
      if (q != _query) {
        _depth = 25;
        _ended.clear();
      }
      _moreBusy = false;
      _query = q;
      _error = null;
      if (q.isEmpty) {
        _results = null;
        _people = const [];
        _filter = 'all';
      }
    });
    if (q.isEmpty) return;
    setState(() => _loading = true);
    try {
      final api = context.read<Session>().api;
      // Both at once. People is a small query and waiting for it serially would
      // add a round trip to every search.
      final both = await Future.wait([
        api.get('/api/search', {
          'q': q,
          // A chosen filter shows one kind, so it can afford to show more.
          if (_filter != 'all') 'limit': '$_depth',
        }),
        api
            .get('/api/people', {'q': q, 'limit': '12'})
            .catchError((_) => <String, dynamic>{}),
      ]);
      if (!mounted || mine != _seq) return;
      final ppl = both[1];
      setState(() {
        _results = both[0] is Map
            ? Map<String, dynamic>.from(both[0] as Map)
            : null;
        _people = ppl is Map
            ? [
                for (final p in (ppl['people'] as List? ?? const []))
                  Map<String, dynamic>.from(p as Map),
              ]
            : const [];
        _loading = false;
      });
    } on ApiError catch (e) {
      if (mounted && mine == _seq) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  /// "Show more": the same question with a larger limit. The server returns
  /// one ranking, longer, so the list only ever grows at its end.
  int _depth = 25;
  bool _moreBusy = false;

  /// Kinds a bigger request did not lengthen (an older server caps at 25).
  final Set<String> _ended = {};

  Future<void> _showMore(String kind, int had) async {
    if (_moreBusy || _depth >= _maxDepth) return;
    final next = (_depth * 2).clamp(25, _maxDepth);
    final mine = ++_seq;
    setState(() => _moreBusy = true);
    try {
      final out = await _get('/api/search', {'q': _query, 'limit': '$next'});
      if (!mounted || mine != _seq) return;
      final groups = (out is Map ? out['groups'] as List? : null) ?? const [];
      final got = groups
          .whereType<Map>()
          .where((g) => '${g['kind']}' == kind)
          .map((g) => ((g['items'] as List?) ?? const []).length)
          .fold<int>(0, (a, b) => b);
      setState(() {
        if (got <= had) _ended.add(kind);
        if (out is Map) _results = Map<String, dynamic>.from(out);
        _depth = next;
        _moreBusy = false;
      });
    } on ApiError catch (_) {
      if (mounted && mine == _seq) setState(() => _moreBusy = false);
    }
  }

  Future<dynamic> _get(String path, Map<String, String> query) =>
      widget.fetch?.call(path, query) ??
      context.read<Session>().api.get(path, query);

  void _setFilter(String f) {
    if (f == _filter) return;
    setState(() {
      _filter = f;
      _depth = 25;
      _ended.clear();
    });
    // More rows for one kind; back to the summary for All.
    if (_query.isNotEmpty) _run(_query, force: true);
  }

  // ── voice ───────────────────────────────────────────────────────────────────

  Future<void> _listen() async {
    _focus.unfocus();
    final words = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _VoiceSheet(mic: _mic),
    );
    if (!mounted) return;
    if (words != null && words.trim().isNotEmpty) _searchFor(words.trim());
  }

  // ── opening things ──────────────────────────────────────────────────────────

  Future<void> _push(Widget page, {String? colour}) =>
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => colour == null
              ? page
              : ModuleColours(module: colour, child: page),
        ),
      );

  Future<void> _openItem(
    String kind,
    Map<String, dynamic> item, {
    List<Map<String, dynamic>> siblings = const [],
  }) async {
    _remember();
    final id = (item['id'] as num?)?.toInt();
    final title = '${item['title'] ?? ''}';
    // Tell the server what was chosen, so it ranks first for these words next
    // time. Not awaited, and any failure (offline, no session in a test) is
    // dropped: learning must never stand between a tap and the item.
    if (id != null && _query.trim().isNotEmpty) {
      try {
        context
            .read<Session>()
            .api
            .post('/api/search/opened', {'q': _query.trim(), 'kind': kind, 'id': id})
            .catchError((_) => null);
      } catch (_) {}
    }
    switch (kind) {
      case 'photos':
        // The whole row of photo results, so the viewer swipes through them.
        final pics = [
          for (final p in siblings.isEmpty ? [item] : siblings)
            if ('${p['url'] ?? ''}'.isNotEmpty) Photo.fromJson(p),
        ];
        final at = pics.indexWhere((p) => p.id == id);
        if (pics.isEmpty) return widget.onOpen('gallery');
        await _push(PhotoViewer(photos: pics, initialIndex: at < 0 ? 0 : at));
      case 'albums':
        await _push(
          CollectionScreen(
            title: title,
            path: '/api/gallery?album=$id',
            albumId: id,
          ),
        );
      case 'people':
        await _push(
          CollectionScreen(title: title, path: '/api/people/$id/photos'),
        );
      case 'documents':
        if (id == null) return widget.onOpen('documents');
        await _push(
          DocPreviewScreen(
            api: context.read<Session>().api,
            id: id,
            title: title,
          ),
          colour: 'documents',
        );
      case 'notes':
        await _push(NotesScreen(openId: id), colour: 'notes');
      case 'habits':
        await _push(HabitsScreen(openId: id), colour: 'habits');
      case 'memories':
        widget.onOpen('memory');
      case 'vault':
        widget.onOpen('vault');
      case 'folders':
        widget.onOpen('documents');
      default:
        final spec = moduleByKey(kind);
        if (spec == null) return;
        await _push(
          ModuleListScreen(spec: spec, openId: id),
          colour: spec.key,
        );
    }
  }

  /// Follow a "Go to" row.
  Future<void> _go(Destination d) async {
    _remember();
    final t = d.target;
    if (t.startsWith('open:')) return widget.onOpen(t.substring(5));
    if (t == 'profile') return widget.onOpen('profile');
    Widget? page;
    switch (t) {
      case 'screen:twostep':
        page = const TwoStepSettingsScreen();
      case 'screen:applock':
        page = const AppLockSettingsScreen();
      case 'screen:offline':
        page = const OfflineScreen();
      case 'screen:sync':
        page = const SyncScreen();
      case 'screen:backup':
        page = const BackupScreen();
      case 'screen:masters':
        page = const MastersScreen();
      case 'screen:notifications':
        page = const NotificationsScreen();
      case 'screen:activity':
        page = const ActivityScreen();
      case 'screen:storage':
        page = StorageScreen(appName: widget.appName);
      case 'screen:shortcuts':
        await showHomeShortcutsSheet(context, allowed: widget.allowed);
        return;
      case 'screen:updates':
        await checkForUpdate(context, context.read<Session>(), announce: true);
        return;
    }
    if (page != null && mounted) await _push(page);
  }

  // ── look ────────────────────────────────────────────────────────────────────

  ({Color colour, IconData icon}) _lookOf(String kind) {
    final t = context.skin;
    Color m(String k) => t.module(k);
    switch (kind) {
      case 'photos':
      case 'people':
        return (colour: m('gallery'), icon: Icons.photo_outlined);
      case 'albums':
        return (colour: m('gallery'), icon: Icons.photo_album_outlined);
      case 'documents':
        return (colour: m('documents'), icon: Icons.description_outlined);
      case 'folders':
        return (colour: m('documents'), icon: Icons.folder_outlined);
      case 'notes':
        return (colour: m('notes'), icon: Icons.sticky_note_2_outlined);
      case 'habits':
        return (colour: m('habits'), icon: Icons.repeat);
      case 'memories':
        return (colour: m('memory'), icon: Icons.mic_none);
      case 'vault':
        return (colour: m('vault'), icon: Icons.lock_outline);
    }
    final spec = moduleByKey(kind);
    if (spec != null) return (colour: m(spec.key), icon: spec.icon);
    return (colour: t.brand, icon: Icons.search);
  }

  List<String> get _terms => [
    for (final w in _query.toLowerCase().split(RegExp(r'[^a-z0-9]+')))
      if (w.length >= 2) w,
  ];

  @override
  Widget build(BuildContext context) {
    final groups = <Map<String, dynamic>>[
      for (final g in (_results?['groups'] as List?) ?? const [])
        if (g is Map && g['kind'] != 'people') Map<String, dynamic>.from(g),
    ];
    final counts = <String, int>{};
    for (final g in groups) {
      final c = _catOf('${g['kind']}');
      counts[c] = (counts[c] ?? 0) + ((g['count'] as num?)?.toInt() ?? 0);
    }
    if (_people.isNotEmpty) {
      counts['photos'] = (counts['photos'] ?? 0) + _people.length;
    }
    if (_places.isNotEmpty) counts['settings'] = _places.length;
    final all = counts.values.fold<int>(0, (a, b) => a + b);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Theme.of(context).brightness == Brightness.dark
            ? null
            : const Color(0xFFF5F3FC),
        body: Column(
          children: [
            _header(counts, all),
            Expanded(
              child: _query.isEmpty && _field.text.trim().isEmpty
                  ? _emptyState()
                  : _resultsView(groups),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(Map<String, int> counts, int all) {
    final canPop = Navigator.of(context).canPop();
    final hasQuery = _field.text.isNotEmpty;
    final chips = hasQuery
        ? <(String, String, IconData?, int?)>[
            ('all', 'All', null, all),
            if ((counts['settings'] ?? 0) > 0)
              ('settings', 'Go to', Icons.near_me_outlined, counts['settings']),
            for (final c in _cats)
              if ((counts[c.$1] ?? 0) > 0) (c.$1, c.$2, c.$3, counts[c.$1]),
          ]
        : <(String, String, IconData?, int?)>[
            for (final c in _cats.take(5)) (c.$1, c.$2, c.$3, null),
          ];
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: kAurora,
        ),
      ),
      padding: EdgeInsets.fromLTRB(
        14,
        MediaQuery.of(context).padding.top + 10,
        14,
        14,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (canPop) ...[
                _GlassButton(
                  icon: Icons.arrow_back,
                  tooltip: 'Back',
                  onTap: () => Navigator.of(context).maybePop(),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Container(
                  height: 48,
                  padding: const EdgeInsets.only(left: 12, right: 6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x40000000),
                        blurRadius: 18,
                        offset: Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.search,
                        color: Color(0xFF64748B),
                        size: 22,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          key: const Key('search-field'),
                          controller: _field,
                          focusNode: _focus,
                          onChanged: _typed,
                          onSubmitted: (v) {
                            _run(v.trim()).then((_) => _remember());
                          },
                          textInputAction: TextInputAction.search,
                          style: const TextStyle(
                            color: Color(0xFF0F172A),
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                          ),
                          cursorColor: const Color(0xFF7C3AED),
                          decoration: const InputDecoration(
                            hintText: 'Search everything, or a setting',
                            hintStyle: TextStyle(
                              color: Color(0xFF94A3B8),
                              fontWeight: FontWeight.w600,
                            ),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            filled: false,
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(vertical: 12),
                          ),
                        ),
                      ),
                      if (hasQuery)
                        IconButton(
                          tooltip: 'Clear',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(
                            Icons.close,
                            size: 20,
                            color: Color(0xFF94A3B8),
                          ),
                          onPressed: () {
                            _field.clear();
                            setState(() => _places = const []);
                            _run('');
                            _focus.requestFocus();
                          },
                        ),
                      if (_micReady)
                        Tooltip(
                          message: 'Search by voice',
                          child: InkWell(
                            key: const Key('search-mic'),
                            onTap: _listen,
                            borderRadius: BorderRadius.circular(12),
                            child: Ink(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [
                                    Color(0xFF7C3AED),
                                    Color(0xFFDB2777),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Icon(
                                Icons.mic,
                                color: Colors.white,
                                size: 19,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 34,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: chips.length,
              separatorBuilder: (_, _) => const SizedBox(width: 7),
              itemBuilder: (_, i) {
                final c = chips[i];
                final on = hasQuery && _filter == c.$1;
                return _Chip(
                  label: c.$2,
                  icon: c.$3,
                  count: c.$4,
                  on: on,
                  onTap: hasQuery
                      ? () => _setFilter(c.$1)
                      : () => _searchFor(c.$2.toLowerCase()),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // ── empty: recent, suggestions, jump to ─────────────────────────────────────

  Widget _emptyState() {
    final sug = <(String, String, String, List<Color>)>[
      (
        '🏖',
        'beach photos',
        'by what’s in them',
        const [Color(0xFF2563EB), Color(0xFF06B6D4)],
      ),
      (
        '🪪',
        'aadhaar',
        'reads inside scans',
        const [Color(0xFF15803D), Color(0xFF65A30D)],
      ),
      (
        '⚡',
        'bills last month',
        'dates understood',
        const [Color(0xFFC2410C), Color(0xFFF59E0B)],
      ),
      (
        '🌙',
        'dark mode',
        'jumps to settings',
        const [Color(0xFF7C3AED), Color(0xFFDB2777)],
      ),
    ];
    final jump = [..._match('photos').take(1), ..._match('files').take(1)];
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 28),
      children: [
        if (_recent.isNotEmpty) ...[
          _Label(
            'Recent',
            action: 'Clear',
            onAction: () => _saveRecent(const []),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final r in _recent)
                _RecentChip(
                  text: r,
                  onTap: () => _searchFor(r),
                  onRemove: () => _saveRecent([..._recent]..remove(r)),
                ),
            ],
          ),
          const SizedBox(height: 20),
        ],
        const _Label('Try searching'),
        const SizedBox(height: 8),
        GridView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          // A fixed height, not a ratio: on a 320dp phone a ratio left the
          // card a fraction of a pixel short of its two lines.
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 9,
            crossAxisSpacing: 9,
            mainAxisExtent: 84,
          ),
          children: [
            for (final s in sug)
              _TryCard(
                emoji: s.$1,
                label: s.$2,
                note: s.$3,
                colours: s.$4,
                onTap: () => _searchFor(s.$2),
              ),
          ],
        ),
        if (jump.isNotEmpty) ...[
          const SizedBox(height: 20),
          const _Label('Jump to'),
          const SizedBox(height: 8),
          _WhiteCard(
            children: [
              for (final d in jump)
                _Row(
                  leading: _IconTile(
                    icon: d.icon,
                    colour: context.skin.module(d.colourKey ?? 'gallery'),
                  ),
                  title: Text(d.title, style: _titleStyle),
                  sub: 'Open ${d.title}',
                  trailing: const Icon(
                    Icons.chevron_right,
                    color: Color(0xFF94A3B8),
                  ),
                  onTap: () => _go(d),
                ),
            ],
          ),
        ],
      ],
    );
  }

  // ── results ─────────────────────────────────────────────────────────────────

  Widget _resultsView(List<Map<String, dynamic>> groups) {
    final theme = Theme.of(context);
    final shown = [
      for (final g in groups)
        if (_filter == 'all' || _catOf('${g['kind']}') == _filter) g,
    ];
    final showPlaces =
        _places.isNotEmpty && (_filter == 'all' || _filter == 'settings');
    final showPeople =
        _people.isNotEmpty && (_filter == 'all' || _filter == 'photos');
    final relaxed = _results?['relaxed'] == true;

    // The best match leads, as its own card; it is then left out of its group
    // so it is not shown twice.
    Map<String, dynamic>? top;
    String? topKind;
    if (_filter == 'all' && shown.isNotEmpty) {
      final items = (shown.first['items'] as List?) ?? const [];
      if (items.isNotEmpty && shown.first['kind'] != 'photos') {
        top = Map<String, dynamic>.from(items.first as Map);
        topKind = '${shown.first['kind']}';
      }
    }

    final children = <Widget>[
      if (_loading && _results == null)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 36),
          child: Center(child: CircularProgressIndicator()),
        ),
      if (_error != null)
        _Message(
          icon: Icons.wifi_off_rounded,
          title: 'Can’t reach your computer',
          note: _places.isEmpty
              ? _error!
              : '$_error\nScreens and settings below still work.',
          onRetry: () => _run(_query, force: true),
        ),
      if (relaxed && shown.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            'Nothing matched every word — these match most of them',
            style: theme.textTheme.bodySmall,
          ),
        ),
      if (top != null) ...[
        _TopCard(
          kind: topKind!,
          item: top,
          look: _lookOf(topKind),
          onTap: () => _openItem(topKind!, top!),
        ),
        const SizedBox(height: 16),
      ],
      if (showPeople) ...[
        _SectionHead(
          'People',
          count: _people.length,
          colour: context.skin.module('gallery'),
        ),
        const SizedBox(height: 8),
        _peopleRow(),
        const SizedBox(height: 16),
      ],
      if (showPlaces) ...[
        _SectionHead(
          'Go to',
          count: _places.length,
          colour: context.skin.brand,
        ),
        const SizedBox(height: 8),
        _WhiteCard(
          children: [
            for (final d in _places)
              _Row(
                leading: _IconTile(
                  icon: d.icon,
                  colour: d.colourKey == null
                      ? context.skin.brand
                      : context.skin.module(d.colourKey!),
                ),
                title: _Highlight(d.title, _terms),
                sub: d.where,
                trailing: const Icon(
                  Icons.chevron_right,
                  color: Color(0xFF94A3B8),
                ),
                onTap: () => _go(d),
              ),
          ],
        ),
        const SizedBox(height: 16),
      ],
      for (final g in shown)
        ..._group(g, skip: identical(g, shown.first) ? top : null),
    ];

    final nothing =
        !_loading &&
        _error == null &&
        _results != null &&
        shown.isEmpty &&
        !showPlaces &&
        !showPeople;
    if (nothing) {
      children.add(
        _Message(
          icon: Icons.search_off_rounded,
          title: 'Nothing found for “$_query”',
          note: _filter == 'all'
              ? 'Try another word, or fewer words.'
              : 'Nothing of this kind. Tap All to see everything.',
        ),
      );
    }

    return Stack(
      children: [
        ListView(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: children,
        ),
        if (_loading && _results != null)
          const Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: LinearProgressIndicator(minHeight: 2),
          ),
      ],
    );
  }

  List<Widget> _group(Map<String, dynamic> g, {Map<String, dynamic>? skip}) {
    final kind = '${g['kind']}';
    final look = _lookOf(kind);
    final all = [
      for (final i in (g['items'] as List?) ?? const [])
        Map<String, dynamic>.from(i as Map),
    ];
    final items = [
      for (final i in all)
        if (skip == null || i['id'] != skip['id']) i,
    ];
    final count = (g['count'] as num?)?.toInt() ?? all.length;
    if (items.isEmpty) return const [];
    final cat = _catOf(kind);
    return [
      _SectionHead(
        '${g['label'] ?? kind}',
        count: count,
        colour: look.colour,
        action: _filter == 'all' && count > all.length ? 'See all' : null,
        onAction: () => _setFilter(cat),
      ),
      const SizedBox(height: 8),
      if (kind == 'photos')
        GridView.count(
          crossAxisCount: 4,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
          children: [
            for (final p in items)
              _PhotoTile(
                item: p,
                colour: look.colour,
                onTap: () => _openItem(kind, p, siblings: all),
              ),
          ],
        )
      else
        _WhiteCard(
          children: [
            for (final it in items)
              _Row(
                leading: _Thumb(item: it, look: look),
                title: _Highlight('${it['title'] ?? 'Untitled'}', _terms),
                sub: '${it['sub'] ?? ''}',
                why: _whyOf(it),
                trailing: _trailing(it),
                onTap: () => _openItem(kind, it),
              ),
          ],
        ),
      if (_filter != 'all' && count > all.length)
        if (_depth >= _maxDepth || _ended.contains(kind))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Center(
              child: Text(
                'Showing the best ${all.length} of $count',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: SizedBox(
              width: double.infinity,
              height: 48,
              child: OutlinedButton(
                key: Key('search-more-$kind'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: look.colour,
                  side: BorderSide(color: look.colour.withValues(alpha: .4)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: _moreBusy ? null : () => _showMore(kind, all.length),
                child: Text(
                  _moreBusy
                      ? 'Loading…'
                      : 'Show more ${'${g['label'] ?? kind}'.toLowerCase()}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ),
      const SizedBox(height: 16),
    ];
  }

  Widget? _trailing(Map<String, dynamic> it) {
    final amt = (it['amount'] as num?)?.toDouble();
    if (amt != null && amt > 0) {
      return Text(
        fmtRupees(amt),
        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
      );
    }
    final when = '${it['when'] ?? ''}';
    if (when.isNotEmpty) {
      return Text(
        when,
        style: const TextStyle(
          fontSize: 12,
          color: Color(0xFF64748B),
          fontWeight: FontWeight.w600,
        ),
      );
    }
    return null;
  }

  /// Faces whose name matches, as circles — the same shape as the People tab.
  Widget _peopleRow() {
    final base = context.read<Session>().baseUrl ?? '';
    return SizedBox(
      height: 92,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _people.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (ctx, i) {
          final p = _people[i];
          final cover = '${p['cover_url'] ?? ''}';
          final n = '${p['name'] ?? 'Someone'}';
          return GestureDetector(
            onTap: () {
              _remember();
              Navigator.of(ctx).push(
                MaterialPageRoute(
                  builder: (_) => CollectionScreen(
                    title: n,
                    path: '/api/people/${p['id']}/photos',
                  ),
                ),
              );
            },
            child: SizedBox(
              width: 66,
              child: Column(
                children: [
                  Container(
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2.5),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x22000000),
                          blurRadius: 8,
                          offset: Offset(0, 3),
                        ),
                      ],
                      color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: cover.isEmpty
                        ? Icon(
                            Icons.person,
                            color: Theme.of(ctx).colorScheme.outline,
                          )
                        : Image.network(
                            cover.startsWith('http') ? cover : '$base$cover',
                            fit: BoxFit.cover,
                            cacheWidth: 180,
                            errorBuilder: (_, _, _) => Icon(
                              Icons.person,
                              color: Theme.of(ctx).colorScheme.outline,
                            ),
                          ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    n,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Why a row matched, when it is not the title.
String _whyOf(Map raw) => raw['inside'] == true
    ? 'inside the scan'
    : raw['matched'] == 'looks'
    ? 'looks similar'
    : '${raw['why'] ?? ''}';

/// ₹ with Indian grouping: 1,23,456.
String fmtRupees(double v) {
  final neg = v < 0;
  final n = v.abs().round().toString();
  if (n.length <= 3) return '${neg ? '-' : ''}₹$n';
  final last3 = n.substring(n.length - 3);
  var rest = n.substring(0, n.length - 3);
  final parts = <String>[];
  while (rest.length > 2) {
    parts.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) parts.insert(0, rest);
  return '${neg ? '-' : ''}₹${parts.join(',')},$last3';
}

const _titleStyle = TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700);

// ── pieces ────────────────────────────────────────────────────────────────────

/// The title with the words searched for marked, so it is plain at a glance
/// why a row is there.
class _Highlight extends StatelessWidget {
  const _Highlight(this.text, this.terms);
  final String text;
  final List<String> terms;

  @override
  Widget build(BuildContext context) {
    final low = text.toLowerCase();
    final marks = List<bool>.filled(text.length, false);
    final wordChar = RegExp(r'[a-z0-9]');
    for (final t in terms) {
      var i = low.indexOf(t);
      while (i >= 0) {
        // Only from the start of a word: "card" inside "Scard" is not a match
        // anybody would recognise.
        if (i == 0 || !wordChar.hasMatch(low[i - 1])) {
          for (var k = i; k < i + t.length && k < text.length; k++) {
            marks[k] = true;
          }
        }
        i = low.indexOf(t, i + 1);
      }
    }
    final spans = <TextSpan>[];
    var start = 0;
    for (var i = 1; i <= text.length; i++) {
      if (i == text.length || marks[i] != marks[start]) {
        final part = text.substring(start, i);
        spans.add(
          marks[start]
              ? TextSpan(
                  text: part,
                  style: const TextStyle(
                    backgroundColor: Color(0xFFFEF08A),
                    color: Color(0xFF0F172A),
                  ),
                )
              : TextSpan(text: part),
        );
        start = i;
      }
    }
    return Text.rich(
      TextSpan(style: _titleStyle, children: spans),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _GlassButton extends StatelessWidget {
  const _GlassButton({
    required this.icon,
    required this.onTap,
    required this.tooltip,
  });
  final IconData icon;
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: Colors.white.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(13),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(13),
        child: SizedBox(
          width: 42,
          height: 42,
          child: Icon(icon, color: Colors.white, size: 21),
        ),
      ),
    ),
  );
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.on,
    required this.onTap,
    this.icon,
    this.count,
  });
  final String label;
  final IconData? icon;
  final int? count;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = on ? const Color(0xFF5B21B6) : Colors.white;
    return Material(
      color: on ? Colors.white : Colors.white.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 15, color: fg),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (count != null) ...[
                const SizedBox(width: 5),
                Text(
                  '$count',
                  style: TextStyle(
                    color: fg.withValues(alpha: 0.75),
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text, {this.action, this.onAction});
  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 30,
    child: Row(
      children: [
        Text(
          text,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w800,
            color: Color(0xFF64748B),
          ),
        ),
        const Spacer(),
        if (action != null)
          InkWell(
            onTap: onAction,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                action!,
                style: const TextStyle(
                  color: Color(0xFF7C3AED),
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _RecentChip extends StatelessWidget {
  const _RecentChip({
    required this.text,
    required this.onTap,
    required this.onRemove,
  });
  final String text;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).cardColor,
    elevation: 0.5,
    shadowColor: const Color(0x331E1B4B),
    borderRadius: BorderRadius.circular(999),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.history, size: 16, color: Color(0xFF94A3B8)),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200),
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            InkWell(
              onTap: onRemove,
              customBorder: const CircleBorder(),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  Icons.close,
                  size: 14,
                  color: const Color(0xFF94A3B8),
                  semanticLabel: 'Remove $text',
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _TryCard extends StatelessWidget {
  const _TryCard({
    required this.emoji,
    required this.label,
    required this.note,
    required this.colours,
    required this.onTap,
  });
  final String emoji, label, note;
  final List<Color> colours;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    borderRadius: BorderRadius.circular(16),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: colours,
          ),
        ),
        padding: const EdgeInsets.all(11),
        // Scaled as one piece, so large phone text shrinks the card's words
        // rather than pushing them out of it.
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.topLeft,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(emoji, style: const TextStyle(fontSize: 18)),
              const SizedBox(height: 6),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                note,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.88),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _SectionHead extends StatelessWidget {
  const _SectionHead(
    this.title, {
    required this.count,
    required this.colour,
    this.action,
    this.onAction,
  });
  final String title;
  final int count;
  final Color colour;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 30,
    child: Row(
      children: [
        Container(
          width: 4,
          height: 18,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [colour, colour.withValues(alpha: 0.5)],
            ),
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: colour.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            '$count',
            style: TextStyle(
              color: colour,
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const Spacer(),
        if (action != null)
          Material(
            color: colour.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(999),
            child: InkWell(
              onTap: onAction,
              borderRadius: BorderRadius.circular(999),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 5,
                ),
                child: Text(
                  action!,
                  style: TextStyle(
                    color: colour,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _WhiteCard extends StatelessWidget {
  const _WhiteCard({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final divider = Theme.of(context).dividerColor.withValues(alpha: 0.35);
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0F1E1B4B),
            blurRadius: 10,
            offset: Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) Divider(height: 1, indent: 64, color: divider),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.leading,
    required this.title,
    required this.onTap,
    this.sub = '',
    this.why = '',
    this.trailing,
  });
  final Widget leading;
  final Widget title;
  final String sub;
  final String why;
  final Widget? trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Row(
        children: [
          leading,
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                title,
                if (sub.isNotEmpty || why.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      if (sub.isNotEmpty)
                        Flexible(
                          child: Text(
                            sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ),
                      if (sub.isNotEmpty && why.isNotEmpty)
                        const SizedBox(width: 6),
                      if (why.isNotEmpty)
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEEF2FF),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              why,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF4338CA),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    ),
  );
}

class _IconTile extends StatelessWidget {
  const _IconTile({required this.icon, required this.colour});
  final IconData icon;
  final Color colour;

  @override
  Widget build(BuildContext context) => Container(
    width: 40,
    height: 40,
    decoration: BoxDecoration(
      color: colour.withValues(alpha: 0.13),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Icon(icon, size: 20, color: colour),
  );
}

/// A result's picture where it has one (album cover), else its module's mark.
class _Thumb extends StatelessWidget {
  const _Thumb({required this.item, required this.look});
  final Map<String, dynamic> item;
  final ({Color colour, IconData icon}) look;

  @override
  Widget build(BuildContext context) {
    final base = context.read<Session>().baseUrl ?? '';
    final t = '${item['thumb_url'] ?? ''}';
    final tile = _IconTile(icon: look.icon, colour: look.colour);
    if (t.isEmpty) return tile;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.network(
        t.startsWith('http') ? t : '$base$t',
        width: 40,
        height: 40,
        fit: BoxFit.cover,
        cacheWidth: 120,
        errorBuilder: (_, _, _) => tile,
      ),
    );
  }
}

class _PhotoTile extends StatelessWidget {
  const _PhotoTile({
    required this.item,
    required this.colour,
    required this.onTap,
  });
  final Map<String, dynamic> item;
  final Color colour;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final base = context.read<Session>().baseUrl ?? '';
    final t = '${item['thumb_url'] ?? ''}';
    final looks = item['matched'] == 'looks';
    final video = item['kind'] == 'video' || item['video'] == true;
    return Material(
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      color: colour.withValues(alpha: 0.12),
      child: InkWell(
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (t.isNotEmpty)
              Image.network(
                t.startsWith('http') ? t : '$base$t',
                fit: BoxFit.cover,
                cacheWidth: 240,
                errorBuilder: (_, _, _) => Icon(Icons.photo, color: colour),
              ),
            if (video)
              const Positioned(
                right: 5,
                top: 5,
                child: Icon(
                  Icons.play_circle_fill,
                  color: Colors.white,
                  size: 18,
                ),
              ),
            if (looks)
              Positioned(
                left: 5,
                bottom: 5,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0x8C0F172A),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'similar',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

const _kindNames = {
  'expenses': 'Expense',
  'documents': 'File',
  'folders': 'Folder',
  'notes': 'Note',
  'reminders': 'Reminder',
  'todos': 'Task',
  'cards': 'Card',
  'loans': 'Loan',
  'insurance': 'Insurance',
  'investments': 'Investment',
  'habits': 'Habit',
  'memories': 'Memory',
  'vault': 'Password',
  'albums': 'Album',
};

class _TopCard extends StatelessWidget {
  const _TopCard({
    required this.kind,
    required this.item,
    required this.look,
    required this.onTap,
  });
  final String kind;
  final Map<String, dynamic> item;
  final ({Color colour, IconData icon}) look;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = look.colour;
    final light = Color.lerp(c, const Color(0xFFF59E0B), 0.35)!;
    final amt = (item['amount'] as num?)?.toDouble();
    final bits = [
      if (amt != null && amt > 0) fmtRupees(amt),
      if ('${item['when'] ?? ''}'.isNotEmpty) '${item['when']}',
      if ('${item['sub'] ?? ''}'.isNotEmpty) '${item['sub']}',
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: c.withValues(alpha: 0.32),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Material(
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('search-top-result'),
          onTap: onTap,
          child: Ink(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [c, light],
              ),
            ),
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Icon(look.icon, color: Colors.white, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Top result · ${_kindNames[kind] ?? kind}',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.88),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${item['title'] ?? ''}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (bits.isNotEmpty)
                        Text(
                          bits.join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.92),
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'Open',
                    style: TextStyle(
                      color: c,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.title,
    required this.note,
    this.onRetry,
  });
  final IconData icon;
  final String title;
  final String note;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 32, 12, 20),
    child: Column(
      children: [
        Container(
          width: 62,
          height: 62,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF7C3AED), Color(0xFFDB2777)],
            ),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Icon(icon, color: Colors.white, size: 28),
        ),
        const SizedBox(height: 14),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          note,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.5,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        if (onRetry != null) ...[
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 180),
            child: BrandButton(label: 'Try again', onPressed: onRetry),
          ),
        ],
      ],
    ),
  );
}

/// "Listening…" — what is heard shows as it arrives; it searches when the
/// person stops speaking, or on Search.
class _VoiceSheet extends StatefulWidget {
  const _VoiceSheet({required this.mic});
  final Dictation mic;

  @override
  State<_VoiceSheet> createState() => _VoiceSheetState();
}

class _VoiceSheetState extends State<_VoiceSheet> {
  String _words = '';
  String? _problem;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    widget.mic.start(
      onHeard: (h) {
        if (!mounted || _done) return;
        setState(() => _words = h.words);
        if (h.settled && h.words.trim().isNotEmpty) {
          _done = true;
          Navigator.of(context).pop(h.words);
        }
      },
      onProblem: (p) {
        if (!mounted) return;
        setState(
          () => _problem = switch (p) {
            DictationProblem.notAllowed =>
              'Allow the microphone for this app in your phone’s settings, then try again.',
            DictationProblem.unavailable =>
              'This phone has no speech recogniser for your language. Type instead.',
            DictationProblem.stopped =>
              'Listening stopped. Tap the mic to try again.',
          },
        );
      },
    );
  }

  @override
  void dispose() {
    widget.mic.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Container(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: kAurora,
      ),
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    padding: EdgeInsets.fromLTRB(
      22,
      20,
      22,
      22 + MediaQuery.of(context).padding.bottom,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: Colors.white38,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(height: 22),
        Container(
          width: 78,
          height: 78,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white,
            boxShadow: [
              BoxShadow(
                color: Colors.white.withValues(alpha: 0.35),
                blurRadius: 28,
                spreadRadius: 6,
              ),
            ],
          ),
          child: Icon(
            _problem == null ? Icons.mic : Icons.mic_off,
            size: 36,
            color: const Color(0xFF7C3AED),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          _problem != null ? 'Couldn’t listen' : 'Listening…',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 19,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _problem ??
              (_words.isEmpty ? 'Say what you’re looking for' : '“$_words”'),
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.92),
            fontSize: 15,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white54),
                  minimumSize: const Size.fromHeight(46),
                ),
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
            ),
            if (_problem == null && _words.trim().isNotEmpty) ...[
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFF5B21B6),
                    minimumSize: const Size.fromHeight(46),
                  ),
                  onPressed: () {
                    _done = true;
                    Navigator.of(context).pop(_words);
                  },
                  child: const Text('Search'),
                ),
              ),
            ],
          ],
        ),
      ],
    ),
  );
}
