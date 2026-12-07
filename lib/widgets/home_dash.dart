/// Home, Bold+ skin: the same sections as the web dashboard (Dashboard.tsx),
/// laid out for a phone.
///
///   1. four colour tiles — Media, Files, Spent this month, Due this week
///   2. Recent media      — a gallery mosaic, newest photo large
///   3. Coming up         — bills, renewals and tasks, with Pay where it applies
///   4. Money             — spent, income, portfolio, owed
///   5. Recent files      — the latest documents with their type badge
///   6. Your SafeNest     — licence, storage, this computer
///
/// Every section heading is a solid colour band with an eye button that hides
/// the section on this phone (a blur and a veil; nothing changes on the
/// server) — for opening the app with someone beside you. The choice is kept
/// in SharedPreferences per section.
///
/// Each request is made on its own and may fail on its own: a section whose
/// answer did not come shows a quiet line, never a blank Home. Sections the
/// account may not open are left out entirely.
library;

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../session.dart';
import '../thumb_cache.dart';
import 'aurora_bento.dart';
import 'aurora_system.dart';
import 'photo_tile.dart' show absoluteMedia;
import 'your_safenest.dart';

class HomeDash extends StatefulWidget {
  const HomeDash({
    super.key,
    this.allowed,
    this.onOpen,
    this.onOpenPhotos,
    this.onOpenFiles,
    this.photoTotal,
    this.docTotal,
    this.aurora = false,
  });

  /// The Home picked on 7 Dec 2026 (canvas option K): the four flat tiles
  /// become a colour bento — Photos tall with real thumbnails, Drive, money,
  /// the next thing due with Pay — and a row of module shortcuts.
  final bool aurora;

  /// Counts Home already knows, shown until this widget's own answer arrives
  /// (and all there is in a preview or a test, which has no server).
  final int? photoTotal;
  final int? docTotal;

  /// Modules this account may open; null while unknown (show everything).
  final Set<String>? allowed;
  final void Function(String key)? onOpen;
  final VoidCallback? onOpenPhotos;
  final VoidCallback? onOpenFiles;

  @override
  State<HomeDash> createState() => HomeDashState();
}

class HomeDashState extends State<HomeDash> {
  Map<String, dynamic>? _stats;
  List<Map<String, dynamic>> _dues = const [];
  List<Map<String, dynamic>> _photos = const [];
  int? _photoTotal;
  List<Map<String, dynamic>> _docs = const [];
  int? _docTotal;
  bool _loaded = false;
  final Set<String> _hidden = {};
  final _ysn = GlobalKey<YourSafeNestState>();
  final _sys = GlobalKey<AuroraSystemState>();

  bool _may(String k) => widget.allowed == null || widget.allowed!.contains(k);

  /// The signed-in session, or null in a preview or test with no server.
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
    _photoTotal = widget.photoTotal;
    _docTotal = widget.docTotal;
    _restoreHidden();
    reload();
  }

  Future<void> _restoreHidden() async {
    try {
      final p = await SharedPreferences.getInstance();
      final keys = p.getStringList('home.hidden') ?? const [];
      if (mounted) setState(() => _hidden.addAll(keys));
    } catch (_) {/* no prefs: everything shown */}
  }

  Future<void> _toggle(String id) async {
    setState(() => _hidden.contains(id) ? _hidden.remove(id) : _hidden.add(id));
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList('home.hidden', _hidden.toList());
    } catch (_) {/* stays hidden for this session */}
  }

  /// Home's pull-to-refresh calls this too.
  Future<void> reload() async {
    final session = _session;
    if (session == null) {
      if (mounted) setState(() => _loaded = true);
      return;
    }
    final api = session.api;
    Future<dynamic> one(String path, [Map<String, String>? q]) async {
      try {
        return await api.get(path, q);
      } catch (_) {
        return null;
      }
    }

    // Licence / storage / computer refresh alongside, on their own.
    _ysn.currentState?.reload();
    _sys.currentState?.reload();
    final r = await Future.wait<dynamic>([
      one('/api/dashboard'),
      one('/api/briefing'),
      _may('gallery') ? one('/api/gallery', {'limit': '9'}) : Future<dynamic>.value(null),
      _may('documents') ? one('/api/documents', {'limit': '4'}) : Future<dynamic>.value(null),
    ]);
    if (!mounted) return;
    List<Map<String, dynamic>> list(Object? m, String k) => [
          for (final e in (m is Map ? (m[k] as List? ?? const []) : const []))
            if (e is Map) Map<String, dynamic>.from(e),
        ];
    setState(() {
      final d = r[0];
      if (d is Map && d['stats'] is Map) _stats = Map<String, dynamic>.from(d['stats'] as Map);
      _dues = list(r[1], 'dues');
      _photos = list(r[2], 'items').take(9).toList();
      _photoTotal = r[2] is Map ? ((r[2] as Map)['total'] as num?)?.toInt() : _photoTotal;
      _docs = list(r[3], 'items').take(4).toList();
      _docTotal = r[3] is Map ? ((r[3] as Map)['total'] as num?)?.toInt() : _docTotal;
      _loaded = true;
    });
  }

  Future<void> _pay(Map<String, dynamic> d) async {
    final api = context.read<Session>().api;
    final messenger = ScaffoldMessenger.of(context);
    final kind = d['payType'] == 'card' ? 'cards' : 'loans';
    try {
      await api.post('/api/$kind/${d['id']}/pay', const <String, dynamic>{});
      messenger.showSnackBar(const SnackBar(content: Text('Marked paid ✓')));
      await reload();
    } catch (e) {
      messenger.showSnackBar(const SnackBar(content: Text('Could not mark it paid. Try again.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _stats ?? const <String, dynamic>{};
    final week = _dues.where((d) => (_num(d['days']) ?? 99) <= 7).toList();
    final weekAmount = week.fold<num>(0, (a, d) => a + (_num(d['amount']) ?? 0));

    return Padding(
      padding: EdgeInsets.fromLTRB(14, widget.aurora ? 0 : 12, 14, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // 1 — the bento (Aurora Home) or four colour tiles
        if (widget.aurora)
          AuroraBento(
            photos: _photos,
            photoTotal: _photoTotal,
            docs: _docs,
            docTotal: _docTotal,
            stats: _stats,
            dues: _dues,
            loaded: _loaded,
            may: _may,
            onOpen: widget.onOpen,
            onOpenPhotos: widget.onOpenPhotos,
            onOpenFiles: widget.onOpenFiles,
            onPay: _pay,
            systemKey: _sys,
            showSystem: _session != null,
          )
        else
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 2.15,
          padding: EdgeInsets.zero,
          children: [
            _StatTile(key: const ValueKey('bold-photos'), colour: const Color(0xFF2563EB), icon: Icons.photo_library_outlined,
                label: 'Media', value: _count(_photoTotal), sub: 'photos and videos',
                onTap: widget.onOpenPhotos),
            _StatTile(key: const ValueKey('bold-files'), colour: const Color(0xFF16A34A), icon: Icons.folder_outlined,
                label: 'Files', value: _count(_docTotal), sub: 'documents and IDs',
                onTap: widget.onOpenFiles),
            _StatTile(colour: const Color(0xFFEA580C), icon: Icons.account_balance_wallet_outlined,
                label: 'Spent this month', value: _stats == null ? '—' : _money(s['monthSpend']),
                onTap: () => widget.onOpen?.call('expenses')),
            _StatTile(colour: const Color(0xFFDB2777), icon: Icons.notifications_none,
                label: 'Due this week', value: !_loaded ? '—' : '${week.length} item${week.length == 1 ? '' : 's'}',
                sub: weekAmount > 0 ? '${_money(weekAmount)} to pay' : null,
                onTap: () => widget.onOpen?.call('reminders')),
          ],
        ),

        // 2 — recent media (the Aurora page already carries everything below)
        if (!widget.aurora && _may('gallery'))
          _Section(
            id: 'media', hidden: _hidden.contains('media'), onToggle: _toggle,
            colour: const Color(0xFF2563EB), icon: Icons.photo_library_outlined,
            title: 'Recent media', sub: 'Latest photos and videos',
            action: 'Open', onAction: widget.onOpenPhotos,
            child: !_loaded
                ? const _Pending(height: 180)
                : _photos.isEmpty
                    ? const _Empty('Back up your phone\'s photos and they appear here.')
                    : _Mosaic(photos: _photos, onTap: widget.onOpenPhotos),
          ),

        // 3 — coming up
        if (!widget.aurora) _Section(
          id: 'due', hidden: _hidden.contains('due'), onToggle: _toggle,
          colour: const Color(0xFFDB2777), icon: Icons.notifications_none,
          title: 'Coming up', sub: _dues.isEmpty ? 'All clear' : '${_dues.length} due soon',
          count: _dues.isEmpty ? null : _dues.length,
          action: 'All', onAction: () => widget.onOpen?.call('reminders'),
          child: !_loaded
              ? const _Pending(height: 64)
              : _dues.isEmpty
                  ? const _Empty('Nothing due. Bills paid, tasks done.')
                  : Column(children: [
                      for (final d in _dues.take(5))
                        _DueRow(d: d, onPay: () => _pay(d),
                            onOpen: () => widget.onOpen?.call('${d['module'] ?? 'reminders'}')),
                    ]),
        ),

        // 4 — money
        if (!widget.aurora) _Section(
          id: 'money', hidden: _hidden.contains('money'), onToggle: _toggle,
          colour: const Color(0xFFEA580C), icon: Icons.account_balance_wallet_outlined,
          title: 'Money', sub: 'This month at a glance',
          action: 'Expenses', onAction: () => widget.onOpen?.call('expenses'),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 7,
              crossAxisSpacing: 7,
              childAspectRatio: 2.2,
              padding: EdgeInsets.zero,
              children: [
                _MoneyTile(colour: const Color(0xFFEA580C), label: 'Spent this month',
                    value: _stats == null ? '—' : _money(s['monthSpend']),
                    onTap: () => widget.onOpen?.call('expenses')),
                _MoneyTile(colour: const Color(0xFF16A34A), label: 'Income this month',
                    value: _stats == null ? '—' : _money(s['monthIncome']),
                    onTap: () => widget.onOpen?.call('expenses')),
                _MoneyTile(colour: const Color(0xFF0D9488), label: 'Portfolio',
                    value: _stats == null ? '—' : _money(s['investValue']),
                    note: (_num(s['investDelta']) ?? 0) == 0
                        ? null
                        : '${_num(s['investDelta'])! > 0 ? '▲' : '▼'} ${_num(s['investDelta'])!.abs().toStringAsFixed(1)}%',
                    onTap: () => widget.onOpen?.call('investments')),
                _MoneyTile(colour: const Color(0xFF4F46E5), label: 'You owe',
                    value: _stats == null ? '—' : _money(s['outstanding']),
                    onTap: () => widget.onOpen?.call('loans')),
              ],
            ),
          ),
        ),

        // 5 — recent files
        if (!widget.aurora && _may('documents'))
          _Section(
            id: 'files', hidden: _hidden.contains('files'), onToggle: _toggle,
            colour: const Color(0xFF16A34A), icon: Icons.description_outlined,
            title: 'Recent files', sub: 'Added or changed lately',
            action: 'Open', onAction: widget.onOpenFiles,
            child: !_loaded
                ? const _Pending(height: 120)
                : _docs.isEmpty
                    ? const _Empty('Scan or upload IDs, policies and statements.')
                    : Column(children: [
                        for (final d in _docs) _FileRow(d: d, onTap: widget.onOpenFiles),
                      ]),
          ),

        // 6 — licence, storage, this computer
        if (!widget.aurora) _Section(
          id: 'system', hidden: _hidden.contains('system'), onToggle: _toggle,
          colour: const Color(0xFF7C3AED), icon: Icons.shield_outlined,
          title: 'Your SafeNest', sub: 'Licence, storage, this computer',
          action: 'Settings', onAction: () => widget.onOpen?.call('profile'),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: _session == null
                ? const _Empty('Licence and storage appear once you are signed in.')
                : YourSafeNest(key: _ysn, onOpenSettings: () => widget.onOpen?.call('profile')),
          ),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ helpers

num? _num(Object? v) => v is num ? v : num.tryParse('${v ?? ''}');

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

/// ₹ in the Indian way, compact: ₹850, ₹38.4K, ₹1.20L, ₹2.5Cr.
String _money(Object? raw) {
  final n = (_num(raw) ?? 0).toDouble();
  final a = n.abs();
  final sign = n < 0 ? '−' : '';
  if (a >= 1e7) return '$sign₹${(a / 1e7).toStringAsFixed(2)}Cr';
  if (a >= 1e5) return '$sign₹${(a / 1e5).toStringAsFixed(2)}L';
  if (a >= 1e3) return '$sign₹${(a / 1e3).toStringAsFixed(1)}K';
  return '$sign₹${a.round()}';
}

LinearGradient _band(Color c) => LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: [Color.lerp(c, Colors.black, .22)!, c, Color.lerp(c, Colors.white, .32)!],
      stops: const [0, .55, 1],
    );

LinearGradient _fill(Color c) => LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color.lerp(c, Colors.black, .2)!, c, Color.lerp(c, Colors.white, .25)!],
      stops: const [0, .6, 1],
    );

// ------------------------------------------------------------------ section

class _Section extends StatelessWidget {
  const _Section({
    required this.id,
    required this.hidden,
    required this.onToggle,
    required this.colour,
    required this.icon,
    required this.title,
    required this.child,
    this.sub,
    this.count,
    this.action,
    this.onAction,
  });

  final String id;
  final bool hidden;
  final ValueChanged<String> onToggle;
  final Color colour;
  final IconData icon;
  final String title;
  final String? sub;
  final int? count;
  final String? action;
  final VoidCallback? onAction;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(top: 12),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colour.withValues(alpha: .2)),
        boxShadow: [BoxShadow(color: colour.withValues(alpha: .12), blurRadius: 16, offset: const Offset(0, 6))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // The coloured heading band.
        Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
          decoration: BoxDecoration(gradient: _band(colour)),
          child: Row(children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .2), borderRadius: BorderRadius.circular(9)),
              child: Icon(icon, color: Colors.white, size: 17),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(
                    child: Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w800)),
                  ),
                  if (count != null && !hidden) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(99)),
                      child: Text('$count',
                          style: TextStyle(color: colour, fontSize: 11, fontWeight: FontWeight.w800)),
                    ),
                  ],
                ]),
                if (sub != null)
                  Text(hidden ? 'Hidden on this phone' : sub!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white.withValues(alpha: .88), fontSize: 11.5)),
              ]),
            ),
            // The hide switch: a full 44-point target around a small icon.
            Semantics(
              button: true,
              label: hidden ? 'Show $title' : 'Hide $title',
              child: InkResponse(
                onTap: () => onToggle(id),
                radius: 22,
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: Center(
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: hidden ? Colors.white : Colors.white.withValues(alpha: .18),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Icon(hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                          size: 16, color: hidden ? colour : Colors.white),
                    ),
                  ),
                ),
              ),
            ),
            if (action != null && onAction != null)
              InkWell(
                onTap: onAction,
                borderRadius: BorderRadius.circular(99),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 32),
                  padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(99)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(action!,
                        style: TextStyle(
                            color: Color.lerp(colour, Colors.black, .25), fontSize: 12, fontWeight: FontWeight.w800)),
                    Icon(Icons.chevron_right, size: 16, color: Color.lerp(colour, Colors.black, .25)),
                  ]),
                ),
              ),
          ]),
        ),
        // The body, blurred under a veil while hidden.
        if (!hidden)
          child
        else
          GestureDetector(
            onTap: () => onToggle(id),
            child: Stack(alignment: Alignment.center, children: [
              ClipRect(
                child: ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                  child: IgnorePointer(child: SizedBox(height: 120, child: OverflowBox(alignment: Alignment.topCenter, maxHeight: double.infinity, child: child))),
                ),
              ),
              Positioned.fill(child: ColoredBox(color: colour.withValues(alpha: .08))),
              Column(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(color: theme.colorScheme.surface, shape: BoxShape.circle,
                      boxShadow: [BoxShadow(color: colour.withValues(alpha: .3), blurRadius: 12)]),
                  child: Icon(Icons.visibility_off_outlined, color: colour, size: 22),
                ),
                const SizedBox(height: 6),
                Text('$title is hidden',
                    style: TextStyle(fontWeight: FontWeight.w800, color: Color.lerp(colour, Colors.black, .2))),
                Text('Tap to show', style: TextStyle(fontSize: 12, color: theme.hintColor)),
              ]),
            ]),
          ),
      ]),
    );
  }
}

class _Pending extends StatelessWidget {
  const _Pending({required this.height});
  final double height;
  @override
  Widget build(BuildContext context) => Container(
        height: height,
        margin: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: .6),
          borderRadius: BorderRadius.circular(12),
        ),
      );
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
        child: Text(text, textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).hintColor)),
      );
}

// ------------------------------------------------------------------ tiles

class _StatTile extends StatelessWidget {
  const _StatTile({
    super.key,
    required this.colour,
    required this.icon,
    required this.label,
    required this.value,
    this.sub,
    this.onTap,
  });
  final Color colour;
  final IconData icon;
  final String label, value;
  final String? sub;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          gradient: _fill(colour),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [BoxShadow(color: colour.withValues(alpha: .3), blurRadius: 12, offset: const Offset(0, 5))],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(16),
            child: Stack(children: [
              Positioned(
                right: -8,
                bottom: -10,
                child: Icon(icon, size: 56, color: Colors.white.withValues(alpha: .16)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 9, 10, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white.withValues(alpha: .92), fontSize: 11.5, fontWeight: FontWeight.w700)),
                  Text(value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w900, height: 1.15)),
                  if (sub != null)
                    Text(sub!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.white.withValues(alpha: .85), fontSize: 10.5)),
                ]),
              ),
            ]),
          ),
        ),
      );
}

class _MoneyTile extends StatelessWidget {
  const _MoneyTile({required this.colour, required this.label, required this.value, this.note, this.onTap});
  final Color colour;
  final String label, value;
  final String? note;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(gradient: _fill(colour), borderRadius: BorderRadius.circular(12)),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Colors.white.withValues(alpha: .9), fontSize: 11, fontWeight: FontWeight.w700)),
                Row(children: [
                  Flexible(
                    child: Text(value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w900)),
                  ),
                  if (note != null) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .22), borderRadius: BorderRadius.circular(99)),
                      child: Text(note!, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
                    ),
                  ],
                ]),
              ]),
            ),
          ),
        ),
      );
}

// ------------------------------------------------------------------ media

/// Newest photo large (2×2), eight more around it: four columns, three rows.
class _Mosaic extends StatelessWidget {
  const _Mosaic({required this.photos, this.onTap});
  final List<Map<String, dynamic>> photos;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final base = context.read<Session>().baseUrl ?? '';
    Widget tile(Map<String, dynamic> p, double size, int decode) {
      final raw = '${p['thumb_url'] ?? p['url'] ?? ''}';
      final url = absoluteMedia(raw, base);
      final edit = p['edit'] is Map ? Map<String, dynamic>.from(p['edit'] as Map) : null;
      final key = thumbCacheKey(raw, edit: edit);
      return SizedBox(
        width: size,
        height: size,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Material(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: InkWell(
              onTap: onTap,
              child: Image(
                image: ResizeImage(ThumbImage(key, url), width: decode),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined, size: 18),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(8),
      child: LayoutBuilder(builder: (context, c) {
        const gap = 5.0;
        final cell = (c.maxWidth - gap * 3) / 4;
        final big = cell * 2 + gap;
        final rest = photos.skip(1).toList();
        Widget smallAt(int i) => i < rest.length ? tile(rest[i], cell, 240) : SizedBox(width: cell, height: cell);
        return Column(children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            tile(photos.first, big, 520),
            const SizedBox(width: gap),
            Column(children: [
              Row(children: [smallAt(0), const SizedBox(width: gap), smallAt(1)]),
              const SizedBox(height: gap),
              Row(children: [smallAt(2), const SizedBox(width: gap), smallAt(3)]),
            ]),
          ]),
          if (rest.length > 4) ...[
            const SizedBox(height: gap),
            Row(children: [
              smallAt(4), const SizedBox(width: gap), smallAt(5),
              const SizedBox(width: gap), smallAt(6), const SizedBox(width: gap), smallAt(7),
            ]),
          ],
        ]);
      }),
    );
  }
}

// ------------------------------------------------------------------ rows

class _DueRow extends StatelessWidget {
  const _DueRow({required this.d, required this.onPay, required this.onOpen});
  final Map<String, dynamic> d;
  final VoidCallback onPay, onOpen;

  @override
  Widget build(BuildContext context) {
    final days = (_num(d['days']) ?? 0).toInt();
    final when = days < 0 ? 'Overdue' : days == 0 ? 'Today' : days == 1 ? 'Tomorrow' : 'In $days days';
    final whenColour = days < 0 ? const Color(0xFFDC2626) : days <= 3 ? const Color(0xFFD97706) : const Color(0xFF64748B);
    final amount = _num(d['amount']);
    return InkWell(
      onTap: onOpen,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: .4)))),
        child: Row(children: [
          Container(width: 8, height: 8, decoration: const BoxDecoration(color: Color(0xFFDB2777), shape: BoxShape.circle)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${d['title'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              Text.rich(TextSpan(children: [
                if (amount != null && amount > 0) TextSpan(text: '${_money(amount)} · '),
                if ('${d['sub'] ?? ''}'.isNotEmpty) TextSpan(text: '${d['sub']} · '),
                TextSpan(text: when, style: TextStyle(color: whenColour, fontWeight: FontWeight.w700)),
              ]), maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
            ]),
          ),
          if (d['payable'] == true)
            FilledButton(
              onPressed: onPay,
              style: FilledButton.styleFrom(
                minimumSize: const Size(56, 36),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                backgroundColor: const Color(0xFF2563EB),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('Pay', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
        ]),
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({required this.d, this.onTap});
  final Map<String, dynamic> d;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ext = '${d['ext'] ?? 'file'}'.replaceAll('.', '').toUpperCase();
    final badge = d['is_pdf'] == true
        ? const Color(0xFFDC2626)
        : d['is_sheet'] == true
            ? const Color(0xFF16A34A)
            : d['is_image'] == true
                ? const Color(0xFF7C3AED)
                : const Color(0xFF64748B);
    final status = '${d['expiry_status'] ?? ''}';
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: .4)))),
        child: Row(children: [
          Container(
            width: 40,
            padding: const EdgeInsets.symmetric(vertical: 3),
            decoration: BoxDecoration(color: badge, borderRadius: BorderRadius.circular(5)),
            child: Text(ext.length > 4 ? ext.substring(0, 4) : ext,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text('${d['title'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
          ),
          if (status == 'expired' || status == 'soon')
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: status == 'expired' ? const Color(0xFFFEE2E2) : const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(status == 'expired' ? 'Expired' : 'Expires ${d['expiry_fmt'] ?? ''}',
                  style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: status == 'expired' ? const Color(0xFFB91C1C) : const Color(0xFFB45309))),
            ),
        ]),
      ),
    );
  }
}
