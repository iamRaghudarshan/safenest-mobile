/// Home as "Horizon" — canvas "SafeNest Home round 4", option R2-2 + R3
/// merged, picked 16 Dec 2026.
///
///   sky         a time-of-day sky with hills; greeting, bell, avatar, the
///               "N moments. All safe at home." headline and the search box
///   sheet       a light sheet that rides up over the sky, carrying:
///     connection  Wi-Fi or internet, tap to choose (connection_card.dart)
///     tiles       Media, Files, Reminders, Due this week (2 × 2, colourful)
///     recent      the memory plus the newest photos as a mosaic
///     shortcuts   up to 8, any module or action, chosen in "Edit shortcuts"
///                 and kept in preferences under `home.shortcuts`
///     coming up   the next dues with Pay, and the card to spend on today
///     files       the three newest files
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../session.dart';
import '../thumb_cache.dart';
import 'aurora_bento.dart' show auroraMoney, dueWhen;
import 'avatar.dart';
import 'connection_card.dart';
import 'files_kit.dart' show filesSize;
import 'photo_tile.dart' show absoluteMedia;
import 'widget_home.dart' show DayPart, dayPartOf, greetingOf;

const kHorizonPage = Color(0xFFF3F5FA);
const _ink = Color(0xFF0F172A);
const _muted = Color(0xFF475569);

/// The avatar reads the Session; tests draw Home without one.
bool _hasSession(BuildContext context) {
  try {
    context.read<Session>();
    return true;
  } catch (_) {
    return false;
  }
}

num? _n(Object? v) => v is num ? v : num.tryParse('${v ?? ''}');

String _count(int? v) {
  if (v == null) return '—';
  final s = v.toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

const _wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _mon = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

// ── shortcuts ──────────────────────────────────────────────────────────────

/// One thing Home can put on a shortcut: a module to open, or an action.
class HomeShortcut {
  const HomeShortcut(this.key, this.label, this.icon, this.colours, this.perm, {this.action = false});

  /// What home_screen's `_open` is called with.
  final String key;
  final String label;
  final IconData icon;
  final List<Color> colours;

  /// The module permission it needs.
  final String perm;
  final bool action;
}

const _blue = [Color(0xFF60A5FA), Color(0xFF1D4ED8)];
const _green = [Color(0xFF34D399), Color(0xFF047857)];
const _orange = [Color(0xFFFB923C), Color(0xFFC2410C)];
const _yellow = [Color(0xFFFACC15), Color(0xFFCA8A04)];
const _violet = [Color(0xFFA78BFA), Color(0xFF6D28D9)];
const _rose = [Color(0xFFFB7185), Color(0xFFBE123C)];
const _slate = [Color(0xFF94A3B8), Color(0xFF334155)];
const _teal = [Color(0xFF2DD4BF), Color(0xFF0F766E)];
const _indigo = [Color(0xFF818CF8), Color(0xFF4338CA)];
const _amber = [Color(0xFFFBBF24), Color(0xFFB45309)];
const _sky = [Color(0xFF38BDF8), Color(0xFF0369A1)];

/// Everything the edit sheet offers, actions first.
const kShortcutCatalog = <HomeShortcut>[
  HomeShortcut('act:backup', 'Back up', Icons.cloud_upload_outlined, _sky, 'gallery', action: true),
  HomeShortcut('act:scan', 'Scan', Icons.document_scanner_outlined, _blue, 'documents', action: true),
  HomeShortcut('act:upload', 'Upload', Icons.upload_rounded, _green, 'documents', action: true),
  HomeShortcut('act:spend', 'Add spend', Icons.add_rounded, _orange, 'expenses', action: true),
  HomeShortcut('act:reminder', 'New reminder', Icons.notification_add_outlined, _violet, 'reminders', action: true),
  HomeShortcut('act:todo', 'New to-do', Icons.add_task_rounded, _teal, 'todos', action: true),
  HomeShortcut('gallery', 'Photos', Icons.photo_outlined, _blue, 'gallery'),
  HomeShortcut('documents', 'Files', Icons.folder_outlined, _green, 'documents'),
  HomeShortcut('sheets', 'Sheets', Icons.grid_on_outlined, _teal, 'documents'),
  HomeShortcut('docs', 'Docs', Icons.description_outlined, _indigo, 'documents'),
  HomeShortcut('expenses', 'Expenses', Icons.account_balance_wallet_outlined, _orange, 'expenses'),
  HomeShortcut('loans', 'Loans', Icons.account_balance_outlined, _amber, 'loans'),
  HomeShortcut('cards', 'Cards', Icons.credit_card_rounded, _rose, 'cards'),
  HomeShortcut('insurance', 'Insurance', Icons.shield_outlined, _sky, 'insurance'),
  HomeShortcut('investments', 'Investments', Icons.trending_up_rounded, _green, 'investments'),
  HomeShortcut('reminders', 'Reminders', Icons.notifications_outlined, _violet, 'reminders'),
  HomeShortcut('todos', 'To-do', Icons.check_circle_outline_rounded, _blue, 'todos'),
  HomeShortcut('habits', 'Habits', Icons.local_fire_department_outlined, _orange, 'habits'),
  HomeShortcut('notes', 'Notes', Icons.sticky_note_2_outlined, _yellow, 'notes'),
  HomeShortcut('vault', 'Vault', Icons.lock_outline_rounded, _slate, 'vault'),
];

const kMaxShortcuts = 8;

/// The shortcuts a fresh install starts with.
const kDefaultShortcuts = [
  'act:scan', 'act:upload', 'act:spend', 'notes', //
  'act:backup', 'cards', 'vault', 'act:reminder',
];

const kShortcutsPref = 'home.shortcuts';

HomeShortcut? shortcutByKey(String k) {
  for (final s in kShortcutCatalog) {
    if (s.key == k) return s;
  }
  return null;
}

/// What a saved list means: unknown keys and repeats dropped, at most eight.
/// Nothing saved yet is the defaults; a saved empty list is the person's
/// choice and stays empty.
List<String> shortcutsFrom(List<String>? saved) {
  if (saved == null) return List.of(kDefaultShortcuts);
  final out = <String>[];
  for (final k in saved) {
    if (out.length >= kMaxShortcuts) break;
    if (shortcutByKey(k) != null && !out.contains(k)) out.add(k);
  }
  return out;
}

// ── the page ────────────────────────────────────────────────────────────────

class HorizonHome extends StatefulWidget {
  const HorizonHome({
    super.key,
    required this.name,
    this.lastRun,
    this.memoryTitle,
    this.memoryImage,
    this.photoTotal,
    this.docTotal,
    this.allowed,
    this.onOpen,
    this.onOpenPhotos,
    this.onOpenFiles,
    this.debug,
    this.now,
  });

  final String name;
  final DateTime? lastRun;
  final String? memoryTitle;
  final String? memoryImage;
  final int? photoTotal;
  final int? docTotal;
  final Set<String>? allowed;
  final void Function(String key)? onOpen;
  final VoidCallback? onOpenPhotos;
  final VoidCallback? onOpenFiles;

  /// Answers to draw instead of asking a server (tests): keys dashboard,
  /// briefing, documents, gallery, best.
  final Map<String, dynamic>? debug;
  final DateTime? now;

  @override
  State<HorizonHome> createState() => HorizonHomeState();
}

class HorizonHomeState extends State<HorizonHome> {
  Map<String, dynamic>? _totals;
  List<Map<String, dynamic>> _dues = const [], _docs = const [];
  List<String> _thumbs = const [];
  Map<String, dynamic>? _best;
  int? _docTotal;
  bool _loaded = false;
  List<String> _shortcuts = List.of(kDefaultShortcuts);

  bool _may(String k) => widget.allowed == null || widget.allowed!.contains(k);

  Session? get _session {
    try {
      return context.read<Session>();
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _docTotal = widget.docTotal;
    _restoreShortcuts();
    final d = widget.debug;
    if (d != null) {
      _apply(d['dashboard'], d['briefing'], d['documents'], d['gallery'], d['best'], '', now: true);
    } else {
      reload();
    }
  }

  Future<void> _restoreShortcuts() async {
    try {
      final p = await SharedPreferences.getInstance();
      final saved = shortcutsFrom(p.getStringList(kShortcutsPref));
      if (mounted) setState(() => _shortcuts = saved);
    } catch (_) {/* no prefs: the defaults */}
  }

  Future<void> _saveShortcuts(List<String> keys) async {
    setState(() => _shortcuts = List.of(keys));
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(kShortcutsPref, keys);
    } catch (_) {/* kept for this session only */}
  }

  /// Home's pull-to-refresh calls this.
  Future<void> reload() async {
    final session = _session;
    if (session == null) {
      if (mounted) setState(() => _loaded = true);
      return;
    }
    Future<dynamic> one(String path, [Map<String, String>? q]) async {
      try {
        return await session.api.get(path, q);
      } catch (e) {
        debugPrint('[home] $path: $e'); // that part shows "—"; the rest carry on
        return null;
      }
    }

    Future<dynamic> none() => Future<dynamic>.value(null);
    final r = await Future.wait<dynamic>([
      one('/api/dashboard'),
      one('/api/briefing'),
      _may('documents') ? one('/api/documents', {'limit': '3'}) : none(),
      _may('gallery') ? one('/api/gallery', {'limit': '5'}) : none(),
      _may('cards') ? one('/api/cards/best') : none(),
    ]);
    if (!mounted) return;
    _apply(r[0], r[1], r[2], r[3], r[4], session.baseUrl ?? '');
  }

  void _apply(Object? dash, Object? brief, Object? docs, Object? gallery, Object? best, String base,
      {bool now = false}) {
    List<Map<String, dynamic>> list(Object? v, String k) => [
          for (final e in (v is Map ? (v[k] as List? ?? const []) : const []))
            if (e is Map) Map<String, dynamic>.from(e),
        ];
    void set() {
      if (dash is Map && dash['moduleTotals'] is Map) {
        _totals = Map<String, dynamic>.from(dash['moduleTotals'] as Map);
      }
      _dues = list(brief, 'dues');
      _docs = list(docs, 'items').take(3).toList();
      if (docs is Map && docs['total'] is num) _docTotal = (docs['total'] as num).toInt();
      _thumbs = [
        for (final p in list(gallery, 'items'))
          if ('${p['thumb_url'] ?? ''}'.isNotEmpty)
            base.isEmpty ? '${p['thumb_url']}' : absoluteMedia('${p['thumb_url']}', base),
      ];
      final cards = list(best, 'cards');
      _best = cards.isEmpty || (_n(cards.first['days']) ?? 0) <= 0 ? null : cards.first;
      _loaded = true;
    }

    now ? set() : setState(set);
  }

  Future<void> _pay(Map<String, dynamic> d) async {
    final session = _session;
    if (session == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final kind = d['payType'] == 'card' ? 'cards' : 'loans';
    try {
      await session.api.post('/api/$kind/${d['id']}/pay', const <String, dynamic>{});
      messenger.showSnackBar(const SnackBar(content: Text('Marked paid')));
      await reload();
    } catch (e) {
      messenger.showSnackBar(const SnackBar(content: Text('Could not mark it paid. Try again.')));
    }
  }

  void _open(String k) => widget.onOpen?.call(k);

  void _editShortcuts() {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          void change(List<String> next) {
            _saveShortcuts(next);
            setSheet(() {});
          }

          final mine = _shortcuts;
          final full = mine.length >= kMaxShortcuts;
          Widget pick(HomeShortcut s) {
            final added = mine.contains(s.key);
            return _ShortcutTile(
              key: ValueKey('shortcut-add-${s.key}'),
              s: s,
              size: 40,
              badge: added ? _Badge.added : _Badge.plus,
              dim: added || full,
              onTap: added || full ? null : () => change([...mine, s.key]),
            );
          }

          final offered = kShortcutCatalog.where((s) => _may(s.perm));
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * .85),
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
                Row(children: [
                  const Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Edit shortcuts', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _ink)),
                      Text('Up to 8 on Home. Tap one to remove it.',
                          style: TextStyle(fontSize: 12, color: _muted)),
                    ]),
                  ),
                  FilledButton(
                    key: const ValueKey('shortcuts-done'),
                    onPressed: () => Navigator.of(ctx).pop(),
                    // The theme's buttons are full width; this one sits in a row.
                    style: FilledButton.styleFrom(minimumSize: const Size(72, 40)),
                    child: const Text('Done'),
                  ),
                ]),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF5F3FF),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFC4B5FD)),
                  ),
                  child: mine.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(8),
                          child: Text('No shortcuts. Add some below.',
                              textAlign: TextAlign.center, style: TextStyle(color: _muted)),
                        )
                      : _Grid(cols: 4, gap: 12, children: [
                          for (final k in mine)
                            if (shortcutByKey(k) case final s?)
                              _ShortcutTile(
                                key: ValueKey('shortcut-remove-$k'),
                                s: s,
                                size: 46,
                                badge: _Badge.minus,
                                onTap: () => change([...mine]..remove(k)),
                              ),
                        ]),
                ),
                const SizedBox(height: 14),
                const _SheetLabel('ACTIONS', 'Tap + to add'),
                const SizedBox(height: 8),
                _Grid(cols: 5, gap: 10, children: [for (final s in offered.where((s) => s.action)) pick(s)]),
                const SizedBox(height: 14),
                const _SheetLabel('MODULES', 'Open a module in one tap'),
                const SizedBox(height: 8),
                _Grid(cols: 5, gap: 10, children: [for (final s in offered.where((s) => !s.action)) pick(s)]),
                const SizedBox(height: 12),
                Text(
                  full
                      ? '${mine.length} of $kMaxShortcuts used. Remove one to add another.'
                      : '${mine.length} of $kMaxShortcuts used.',
                  key: const ValueKey('shortcuts-used'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 11.5, color: _muted),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now ?? DateTime.now();
    final top = MediaQuery.paddingOf(context).top;
    final part = dayPartOf(now.hour);
    final soon = _dues.where((d) => (_n(d['days']) ?? 99) <= 7).toList();

    final shortcuts = [
      for (final k in _shortcuts)
        if (shortcutByKey(k) case final s? when _may(s.perm)) s,
    ];

    final sheet = <Widget>[
      _TileGrid(
        media: widget.photoTotal,
        files: _docTotal,
        reminders: _n(_totals?['reminders'])?.toInt(),
        soon: soon,
        loaded: _loaded,
        now: now,
        may: _may,
        onMedia: widget.onOpenPhotos,
        onFiles: widget.onOpenFiles,
        onOpen: _open,
      ),
      if (_may('gallery') && (_thumbs.isNotEmpty || (widget.memoryImage ?? '').isNotEmpty)) ...[
        _Head('Recent media', action: 'See all', onAction: widget.onOpenPhotos),
        _Mosaic(
          lead: (widget.memoryImage ?? '').isNotEmpty ? widget.memoryImage! : _thumbs.first,
          leadLabel: widget.memoryTitle ?? 'Your newest',
          thumbs: (widget.memoryImage ?? '').isNotEmpty ? _thumbs : _thumbs.skip(1).toList(),
          more: (widget.photoTotal ?? 0) - 5,
          onTap: widget.onOpenPhotos,
        ),
      ],
      _ShortcutsCard(shortcuts: shortcuts, onOpen: _open, onEdit: _editShortcuts),
      if (_dues.isNotEmpty || _best != null) ...[
        const _Head('Coming up'),
        _ComingUp(dues: _dues.take(3).toList(), best: _best, now: now, onPay: _pay, onOpen: _open),
      ],
      if (_may('documents') && _docs.isNotEmpty) ...[
        _Head('Recent files', action: 'See all', onAction: widget.onOpenFiles),
        _Files(docs: _docs, onTap: widget.onOpenFiles),
      ],
    ];

    return Column(key: const ValueKey('horizon-home'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      CustomPaint(
        painter: _SkyPainter(part),
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, top + 12, 16, 58),
          child: _SkyContent(
            name: widget.name,
            now: now,
            part: part,
            lastRun: widget.lastRun,
            photos: widget.photoTotal,
            bell: soon.length,
            onBell: () => _open('reminders'),
            onSearch: () => _open('search'),
            onProfile: () => _open('profile'),
          ),
        ),
      ),
      Transform.translate(
        offset: const Offset(0, -30),
        child: Container(
          decoration: const BoxDecoration(
            color: kHorizonPage,
            borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
            boxShadow: [BoxShadow(color: Color(0x5C1E1B4B), blurRadius: 36, offset: Offset(0, -12), spreadRadius: -18)],
          ),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(
              child: Container(
                  width: 38,
                  height: 5,
                  decoration:
                      BoxDecoration(color: const Color(0xFFCBD5E1), borderRadius: BorderRadius.circular(3))),
            ),
            const SizedBox(height: 10),
            // How the phone reaches the computer: Wi-Fi (direct) or the
            // internet, folded to one line, tap to choose. It was on the
            // widget Home (11 Dec) and was lost when Horizon replaced it.
            const ConnectionCard(),
            const SizedBox(height: 12),
            for (final (i, w) in sheet.indexed) ...[
              if (i > 0) const SizedBox(height: 12),
              w,
            ],
          ]),
        ),
      ),
    ]);
  }
}

// ── the sky ────────────────────────────────────────────────────────────────

class _SkyPainter extends CustomPainter {
  const _SkyPainter(this.part);
  final DayPart part;

  @override
  void paint(Canvas canvas, Size size) {
    final (stops, hill1, hill2, sun) = switch (part) {
      DayPart.morning => (
          const [Color(0xFF3B82F6), Color(0xFF60A5FA), Color(0xFFF9A8D4), Color(0xFFFDE68A)],
          const Color(0xFF93C5FD),
          const Color(0xFF2563EB),
          const Color(0xFFFFF7D6),
        ),
      DayPart.afternoon => (
          const [Color(0xFF1D4ED8), Color(0xFF3B82F6), Color(0xFF7DD3FC), Color(0xFFBAE6FD)],
          const Color(0xFF60A5FA),
          const Color(0xFF1E40AF),
          const Color(0xFFFFFBEB),
        ),
      DayPart.evening => (
          const [Color(0xFF1E1B4B), Color(0xFF6D28D9), Color(0xFFEC4899), Color(0xFFFDBA74)],
          const Color(0x99A855F7),
          const Color(0xFF5B21B6),
          const Color(0xFFFFF1E6),
        ),
      DayPart.night => (
          const [Color(0xFF020617), Color(0xFF1E1B4B), Color(0xFF312E81), Color(0xFF4338CA)],
          const Color(0xFF3730A3),
          const Color(0xFF1E1B4B),
          const Color(0xFFE0E7FF),
        ),
    };
    final w = size.width, h = size.height;
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: stops,
          stops: const [0, .45, .78, 1],
        ).createShader(rect),
    );
    final sunAt = Offset(w * .77, h * .7);
    canvas.drawCircle(
      sunAt,
      w * .4,
      Paint()
        ..shader = RadialGradient(colors: [sun.withValues(alpha: .7), sun.withValues(alpha: 0)])
            .createShader(Rect.fromCircle(center: sunAt, radius: w * .4)),
    );
    canvas.drawCircle(sunAt, 22, Paint()..color = sun);
    if (part == DayPart.evening || part == DayPart.night) {
      final star = Paint()..color = Colors.white.withValues(alpha: .8);
      for (final (x, y, r) in const [(.1, .12, 1.2), (.38, .09, 1.0), (.59, .2, 1.3), (.9, .13, 1.0), (.25, .28, 1.0)]) {
        canvas.drawCircle(Offset(w * x, h * y), r, star);
      }
    }
    // The hills, from the canvas's 390 × 340: stretched across, and kept at
    // their real height above the bottom edge (the sheet covers 30 of it).
    double x(double v) => v / 390 * w;
    double y(double v) => h - (340 - v);
    final back = Path()
      ..moveTo(0, y(262))
      ..cubicTo(x(60), y(238), x(110), y(248), x(160), y(260))
      ..cubicTo(x(220), y(276), x(270), y(238), w, y(252))
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(back, Paint()..color = hill1);
    final front = Path()
      ..moveTo(0, y(286))
      ..cubicTo(x(80), y(266), x(150), y(280), x(210), y(290))
      ..cubicTo(x(280), y(302), x(330), y(276), w, y(284))
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(front, Paint()..color = hill2);
  }

  @override
  bool shouldRepaint(_SkyPainter old) => old.part != part;
}

class _SkyContent extends StatelessWidget {
  const _SkyContent({
    required this.name,
    required this.now,
    required this.part,
    required this.lastRun,
    required this.photos,
    required this.bell,
    required this.onBell,
    required this.onSearch,
    required this.onProfile,
  });
  final String name;
  final DateTime now;
  final DayPart part;
  final DateTime? lastRun;
  final int? photos;
  final int bell;
  final VoidCallback onBell, onSearch, onProfile;

  @override
  Widget build(BuildContext context) {
    const white = TextStyle(color: Colors.white);
    final age = lastRun == null ? null : now.difference(lastRun!);
    final (dot, state) = age == null
        ? (const Color(0xFFCBD5E1), 'backup off')
        : age.inHours < 48
            ? (const Color(0xFF4ADE80), 'all backed up')
            : (const Color(0xFFFBBF24), 'backup due');
    final date = '${_wd[now.weekday - 1]} ${now.day} ${_mon[now.month - 1]}';
    final greet = name.isEmpty ? greetingOf(part) : '${greetingOf(part)}, $name';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(width: 7, height: 7, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
              const SizedBox(width: 6),
              Flexible(
                child: Text('$date · $state',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: white.copyWith(fontSize: 12, color: Colors.white.withValues(alpha: .9))),
              ),
            ]),
            Text(greet,
                key: const ValueKey('horizon-greeting'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: white.copyWith(fontSize: 18, fontWeight: FontWeight.w800)),
          ]),
        ),
        const SizedBox(width: 10),
        Semantics(
          button: true,
          label: bell == 0 ? 'Reminders' : '$bell due this week',
          child: InkWell(
            key: const ValueKey('horizon-bell'),
            onTap: onBell,
            borderRadius: BorderRadius.circular(12),
            child: Stack(clipBehavior: Clip.none, children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .16),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white.withValues(alpha: .35)),
                ),
                child: const Icon(Icons.notifications_none_rounded, color: Colors.white, size: 20),
              ),
              if (bell > 0)
                Positioned(
                  top: -5,
                  right: -5,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 18),
                    height: 18,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: const Color(0xFFE11D48), borderRadius: BorderRadius.circular(9)),
                    child: Text(bell > 9 ? '9+' : '$bell',
                        style: white.copyWith(fontSize: 10, fontWeight: FontWeight.w800)),
                  ),
                ),
            ]),
          ),
        ),
        const SizedBox(width: 10),
        if (_hasSession(context))
          Avatar(size: 40, onTap: onProfile)
        else
          InkWell(
            onTap: onProfile,
            customBorder: const CircleBorder(),
            child: Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: const BoxDecoration(color: Color(0xFFFDE68A), shape: BoxShape.circle),
              child: Text(name.isEmpty ? '?' : name[0].toUpperCase(),
                  style: const TextStyle(color: Color(0xFF92400E), fontWeight: FontWeight.w800)),
            ),
          ),
      ]),
      const SizedBox(height: 16),
      Text(
        photos == null || photos == 0 ? 'Your moments.\nAll safe at home.' : '${_count(photos)} moments.\nAll safe at home.',
        key: const ValueKey('horizon-headline'),
        style: white.copyWith(fontSize: 30, fontWeight: FontWeight.w800, height: 1.1, letterSpacing: -.8),
      ),
      const SizedBox(height: 14),
      Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        elevation: 0,
        child: InkWell(
          key: const ValueKey('horizon-search'),
          onTap: onSearch,
          borderRadius: BorderRadius.circular(14),
          child: const SizedBox(
            height: 46,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 14),
              child: Row(children: [
                Icon(Icons.search_rounded, color: Color(0xFF6D28D9), size: 20),
                SizedBox(width: 10),
                Expanded(
                  child: Text('Search media, files, people and notes',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: _muted, fontSize: 14)),
                ),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }
}

// ── the four tiles ─────────────────────────────────────────────────────────

class _TileGrid extends StatelessWidget {
  const _TileGrid({
    required this.media,
    required this.files,
    required this.reminders,
    required this.soon,
    required this.loaded,
    required this.now,
    required this.may,
    required this.onMedia,
    required this.onFiles,
    required this.onOpen,
  });
  final int? media, files, reminders;
  final List<Map<String, dynamic>> soon;
  final bool loaded;
  final DateTime now;
  final bool Function(String) may;
  final VoidCallback? onMedia, onFiles;
  final void Function(String) onOpen;

  @override
  Widget build(BuildContext context) {
    final first = soon.isEmpty ? null : soon.first;
    String dueSub() {
      if (first == null) return loaded ? 'Nothing due' : '…';
      final d = now.add(Duration(days: (_n(first['days']) ?? 0).toInt()));
      return '${first['title'] ?? ''} · ${d.day} ${_mon[d.month - 1]}';
    }

    final tiles = [
      if (may('gallery'))
        _Tile(
            key: const ValueKey('horizon-tile-media'),
            colours: const [Color(0xFF60A5FA), Color(0xFF1D4ED8)],
            icon: Icons.photo_library_outlined,
            label: 'Media',
            value: _count(media),
            sub: 'photos & videos',
            onTap: onMedia),
      if (may('documents'))
        _Tile(
            key: const ValueKey('horizon-tile-files'),
            colours: const [Color(0xFF34D399), Color(0xFF047857)],
            icon: Icons.folder_outlined,
            label: 'Files',
            value: _count(files),
            sub: 'in your drive',
            onTap: onFiles),
      if (may('reminders'))
        _Tile(
            key: const ValueKey('horizon-tile-reminders'),
            colours: const [Color(0xFFA78BFA), Color(0xFF6D28D9)],
            icon: Icons.notifications_outlined,
            label: 'Reminders',
            value: _count(reminders),
            sub: 'open reminders',
            onTap: () => onOpen('reminders')),
      _Tile(
          key: const ValueKey('horizon-tile-due'),
          colours: const [Color(0xFFF472B6), Color(0xFFBE185D)],
          icon: Icons.event_outlined,
          label: 'Due this week',
          value: soon.isEmpty ? (loaded ? '0' : '—') : '${soon.length} ${soon.length == 1 ? 'bill' : 'bills'}',
          sub: dueSub(),
          onTap: () => onOpen('${first?['module'] ?? 'reminders'}')),
    ];
    return _Grid(cols: 2, gap: 10, colGap: 10, children: tiles);
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.colours,
    required this.icon,
    required this.label,
    required this.value,
    required this.sub,
    this.onTap,
  });
  final List<Color> colours;
  final IconData icon;
  final String label, value, sub;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    const white = TextStyle(color: Colors.white);
    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colours),
          borderRadius: BorderRadius.circular(18),
          boxShadow: [BoxShadow(color: colours.last.withValues(alpha: .35), blurRadius: 14, offset: const Offset(0, 6))],
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .22),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(icon, color: Colors.white, size: 16),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: white.copyWith(fontSize: 12.5, fontWeight: FontWeight.w700)),
                ),
              ]),
              const SizedBox(height: 8),
              Text(value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: white.copyWith(fontSize: 20, fontWeight: FontWeight.w800)),
              Text(sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: white.copyWith(fontSize: 11, color: Colors.white.withValues(alpha: .88))),
            ]),
          ),
        ),
      ),
    );
  }
}

// ── recent media ───────────────────────────────────────────────────────────

class _Mosaic extends StatelessWidget {
  const _Mosaic({
    required this.lead,
    required this.leadLabel,
    required this.thumbs,
    required this.more,
    this.onTap,
  });
  final String lead, leadLabel;
  final List<String> thumbs;
  final int more;
  final VoidCallback? onTap;

  Widget _img(String url, double side, {Widget? over}) => ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox.square(
          dimension: side,
          child: Stack(fit: StackFit.expand, children: [
            Image(
              image: ResizeImage(ThumbImage(thumbCacheKey(url), url), width: (side * 3).round()),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const ColoredBox(color: Color(0xFFE2E8F0)),
            ),
            ?over,
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        key: const ValueKey('horizon-mosaic'),
        builder: (context, box) {
          const gap = 6.0;
          final cell = (box.maxWidth - gap * 3) / 4;
          final big = cell * 2 + gap;
          final small = thumbs.take(4).toList();
          Widget slot(int i) {
            if (i >= small.length) return SizedBox.square(dimension: cell);
            final last = i == 3 && more > 0;
            return _img(small[i], cell,
                over: last
                    ? ColoredBox(
                        color: const Color(0x8C0F172A),
                        child: Center(
                          child: Text('+${more >= 1000 ? '${(more / 1000).floor()}k' : more}',
                              style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
                        ),
                      )
                    : null);
          }

          return GestureDetector(
            onTap: onTap,
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _img(lead, big,
                  over: Align(
                    alignment: Alignment.bottomLeft,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(10, 18, 10, 8),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0x000F172A), Color(0xA60F172A)]),
                      ),
                      child: Text(leadLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w800)),
                    ),
                  )),
              const SizedBox(width: gap),
              Column(children: [
                Row(children: [slot(0), const SizedBox(width: gap), slot(1)]),
                const SizedBox(height: gap),
                Row(children: [slot(2), const SizedBox(width: gap), slot(3)]),
              ]),
            ]),
          );
        },
      );
}

// ── shortcuts ──────────────────────────────────────────────────────────────

class _ShortcutsCard extends StatelessWidget {
  const _ShortcutsCard({required this.shortcuts, required this.onOpen, required this.onEdit});
  final List<HomeShortcut> shortcuts;
  final void Function(String) onOpen;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('horizon-shortcuts'),
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Expanded(
              child: Padding(
                padding: EdgeInsets.only(left: 4),
                child: Text('Shortcuts', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: _ink)),
              ),
            ),
            TextButton(key: const ValueKey('shortcuts-edit'), onPressed: onEdit, child: const Text('Edit')),
          ]),
          if (shortcuts.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: TextButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add shortcuts'),
              ),
            )
          else
            _Grid(cols: 4, gap: 12, children: [
              for (final s in shortcuts)
                _ShortcutTile(
                  key: ValueKey('shortcut-${s.key}'),
                  s: s,
                  size: 52,
                  onTap: () => onOpen(s.key),
                ),
            ]),
        ]),
      );
}

enum _Badge { none, minus, plus, added }

class _ShortcutTile extends StatelessWidget {
  const _ShortcutTile({super.key, required this.s, required this.size, this.badge = _Badge.none, this.dim = false, this.onTap});
  final HomeShortcut s;
  final double size;
  final _Badge badge;
  final bool dim;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (bg, child) = switch (badge) {
      _Badge.none => (null, null),
      _Badge.minus => (const Color(0xFFE11D48), const Icon(Icons.remove_rounded, size: 12, color: Colors.white)),
      _Badge.plus => (const Color(0xFF1D4ED8), const Icon(Icons.add_rounded, size: 12, color: Colors.white)),
      _Badge.added => (const Color(0xFF16A34A), const Icon(Icons.check_rounded, size: 11, color: Colors.white)),
    };
    final what = switch (badge) {
      _Badge.minus => 'Remove ${s.label}',
      _Badge.plus => 'Add ${s.label}',
      _Badge.added => '${s.label}, already added',
      _Badge.none => s.label,
    };
    return Semantics(
      button: true,
      label: what,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Stack(clipBehavior: Clip.none, children: [
            Opacity(
              opacity: dim ? .45 : 1,
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: s.colours),
                  borderRadius: BorderRadius.circular(size * .32),
                  boxShadow: [
                    BoxShadow(color: s.colours.last.withValues(alpha: .4), blurRadius: 12, offset: const Offset(0, 5), spreadRadius: -4)
                  ],
                ),
                child: Icon(s.icon, color: Colors.white, size: size * .46),
              ),
            ),
            if (bg != null)
              Positioned(
                top: -4,
                right: -4,
                child: Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: bg,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                  child: child,
                ),
              ),
          ]),
          const SizedBox(height: 4),
          Text(s.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: _ink)),
        ]),
      ),
    );
  }
}

// ── coming up ──────────────────────────────────────────────────────────────

class _ComingUp extends StatelessWidget {
  const _ComingUp({required this.dues, required this.best, required this.now, required this.onPay, required this.onOpen});
  final List<Map<String, dynamic>> dues;
  final Map<String, dynamic>? best;
  final DateTime now;
  final Future<void> Function(Map<String, dynamic>) onPay;
  final void Function(String) onOpen;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[
      for (final d in dues)
        Builder(builder: (_) {
          final days = (_n(d['days']) ?? 0).toInt();
          final on = now.add(Duration(days: days));
          final amount = _n(d['amount']);
          final late = days < 0;
          return InkWell(
            onTap: () => onOpen('${d['module'] ?? 'reminders'}'),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(children: [
                Container(
                  width: 42,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  decoration: BoxDecoration(
                    color: late ? const Color(0xFFFFE4E6) : const Color(0xFFF5F3FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(children: [
                    Text(_mon[on.month - 1].toUpperCase(),
                        style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: .6,
                            color: late ? const Color(0xFFBE123C) : const Color(0xFF6D28D9))),
                    Text('${on.day}',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _ink, height: 1.1)),
                  ]),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${d['title'] ?? ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: _ink)),
                    Text(
                        '${amount != null && amount > 0 ? '${auroraMoney(amount)} · ' : ''}${dueWhen(days)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: late ? const Color(0xFFBE123C) : _muted)),
                  ]),
                ),
                if (d['payable'] == true)
                  FilledButton(
                    key: ValueKey('horizon-pay-${d['id']}'),
                    onPressed: () => onPay(d),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF6D28D9),
                      minimumSize: const Size(52, 34),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                    ),
                    child: const Text('Pay'),
                  ),
              ]),
            ),
          );
        }),
      if (best != null)
        InkWell(
          key: const ValueKey('horizon-best'),
          onTap: () => onOpen('cards'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(children: [
              Container(
                width: 42,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: [Color(0xFF34D399), Color(0xFF047857)]),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Text('BEST',
                    style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: .6)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Spend on ${best!['bank'] ?? 'this card'} today',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: _ink)),
                  Text('${(_n(best!['days']) ?? 0).toInt()} interest-free days',
                      style: const TextStyle(fontSize: 12, color: Color(0xFF047857), fontWeight: FontWeight.w600)),
                ]),
              ),
              const Icon(Icons.chevron_right_rounded, color: _muted),
            ]),
          ),
        ),
    ];
    return _Card(rows: rows, keyName: 'horizon-coming-up');
  }
}

// ── recent files ───────────────────────────────────────────────────────────

class _Files extends StatelessWidget {
  const _Files({required this.docs, this.onTap});
  final List<Map<String, dynamic>> docs;
  final VoidCallback? onTap;

  static (Color, Color) _look(String ext) => switch (ext) {
        'xlsx' || 'xls' || 'csv' => (const Color(0xFFDCFCE7), const Color(0xFF15803D)),
        'docx' || 'doc' || 'txt' => (const Color(0xFFDBEAFE), const Color(0xFF1D4ED8)),
        'pdf' => (const Color(0xFFFFE4E6), const Color(0xFFBE123C)),
        'jpg' || 'jpeg' || 'png' || 'heic' || 'webp' => (const Color(0xFFFCE7F3), const Color(0xFFBE185D)),
        _ => (const Color(0xFFF1F5F9), const Color(0xFF334155)),
      };

  @override
  Widget build(BuildContext context) => _Card(keyName: 'horizon-files', rows: [
        for (final d in docs)
          Builder(builder: (_) {
            final ext = '${d['ext'] ?? ''}'.toLowerCase();
            final (bg, fg) = _look(ext);
            return InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(children: [
                  Container(
                    width: 42,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
                    child: Text(ext.isEmpty ? 'FILE' : ext.toUpperCase(),
                        maxLines: 1,
                        style: TextStyle(color: fg, fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: .3)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('${d['title'] ?? d['filename'] ?? 'File'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: _ink)),
                  ),
                  const SizedBox(width: 8),
                  Text(filesSize(d['size_bytes']), style: const TextStyle(fontSize: 11.5, color: _muted)),
                ]),
              ),
            );
          }),
      ]);
}

// ── small parts ────────────────────────────────────────────────────────────

class _Card extends StatelessWidget {
  const _Card({required this.rows, required this.keyName});
  final List<Widget> rows;
  final String keyName;

  @override
  Widget build(BuildContext context) => Material(
        key: ValueKey(keyName),
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          for (final (i, r) in rows.indexed) ...[
            if (i > 0) const Divider(height: 1, indent: 66, color: Color(0xFFEEF0F5)),
            r,
          ],
        ]),
      );
}

class _Head extends StatelessWidget {
  const _Head(this.title, {this.action, this.onAction});
  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 4, top: 4),
        child: Row(children: [
          Expanded(
            child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: _ink)),
          ),
          if (action != null)
            InkWell(
              onTap: onAction,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(action!,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF1D4ED8))),
              ),
            ),
        ]),
      );
}

class _SheetLabel extends StatelessWidget {
  const _SheetLabel(this.title, this.hint);
  final String title, hint;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: Text(title,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .9, color: _muted)),
        ),
        Text(hint, style: const TextStyle(fontSize: 11.5, color: _muted)),
      ]);
}

/// Rows of [cols] equal cells; a short last row keeps its cells' widths.
class _Grid extends StatelessWidget {
  const _Grid({required this.cols, required this.children, this.gap = 10, this.colGap = 4});
  final int cols;
  final double gap, colGap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var r = 0; r < children.length; r += cols) ...[
          if (r > 0) SizedBox(height: gap),
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var c = 0; c < cols; c++) ...[
                if (c > 0) SizedBox(width: colGap),
                Expanded(child: r + c < children.length ? children[r + c] : const SizedBox()),
              ],
            ]),
          ),
        ],
      ]);
}
