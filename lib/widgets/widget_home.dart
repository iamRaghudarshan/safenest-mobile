/// Home as iPhone-style widgets — canvas "SafeNest Home round 3", option W1,
/// picked 10 Dec 2026 (with licence, storage and computer added).
///
///   header      date, greeting, search, "edit widgets"
///   Photos      wide memory widget (album cover or newest photo) + count
///   Drive       two newest files + count      | Licence  state, days left
///   Money       spent this month + the next two things due, with Pay
///   Computer    system, version, online, disk / memory / processor, uptime
///   Storage     used and free, split Photos / Drive / Other
///   shortcuts   Notes, Vault, To-dos, Reminders
///
/// Every widget can be hidden from the "edit widgets" sheet; the choice is
/// kept in preferences under `home.widgets.hidden`. Nothing new is asked of
/// the server — these are the endpoints Aurora Home already read.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../session.dart';
import '../thumb_cache.dart';
import 'aurora_bento.dart' show auroraMoney, dueWhen;
import 'aurora_system.dart' show LicenceLook, niceDate, uptimeText;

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

String _bytes(num n) {
  if (n >= 1099511627776) return '${(n / 1099511627776).toStringAsFixed(1)} TB';
  if (n >= 1073741824) return '${(n / 1073741824).round()} GB';
  if (n >= 1048576) return '${(n / 1048576).round()} MB';
  return '${(n / 1024).round()} KB';
}

const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _monthsLong = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December'
];
const _monthsShort = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];

/// The widgets the edit sheet can hide, in page order.
const kHomeWidgets = <(String, String)>[
  ('photos', 'Photos memory'),
  ('drive', 'Drive'),
  ('licence', 'Licence'),
  ('money', 'Spent & due'),
  ('computer', 'This computer'),
  ('storage', 'Storage'),
  ('shortcuts', 'Shortcuts'),
];

/// Storage split for the Storage widget. Pure, so it is tested.
class StorageSplit {
  const StorageSplit({required this.total, required this.free, required this.photos, required this.drive});
  final num total, free, photos, drive;
  num get used => math.max<num>(0, total - free);
  num get other => math.max<num>(0, used - photos - drive);

  static StorageSplit? of(Map<String, dynamic>? sto, {bool admin = false}) {
    if (sto == null) return null;
    final disk = sto['disk'] is Map ? sto['disk'] as Map : null;
    final total = _n(disk?['total']) ?? 0, free = _n(disk?['free']) ?? 0;
    if (total <= 0) return null;
    final use = ((admin ? sto['server'] : null) ?? sto['mine']);
    final mods = use is Map && use['modules'] is Map ? use['modules'] as Map : const {};
    num part(String k) => _n((mods[k] is Map ? mods[k] as Map : const {})['bytes']) ?? 0;
    return StorageSplit(total: total, free: free, photos: part('gallery'), drive: part('documents'));
  }
}

class WidgetHome extends StatefulWidget {
  const WidgetHome({
    super.key,
    required this.name,
    this.lastRun,
    this.memoryTitle,
    this.memorySub,
    this.memoryImage,
    this.photoTotal,
    this.docTotal,
    this.allowed,
    this.onOpen,
    this.onOpenPhotos,
    this.onOpenFiles,
    this.debug,
  });

  final String name;
  final DateTime? lastRun;

  /// The memory Home leads with (the biggest album, else the newest photo).
  final String? memoryTitle;
  final String? memorySub;
  final String? memoryImage;
  final int? photoTotal;
  final int? docTotal;
  final Set<String>? allowed;
  final void Function(String key)? onOpen;
  final VoidCallback? onOpenPhotos;
  final VoidCallback? onOpenFiles;

  /// Answers to draw instead of asking a server (tests): keys dashboard,
  /// briefing, documents, licence, host, version, storage.
  final Map<String, dynamic>? debug;

  @override
  State<WidgetHome> createState() => WidgetHomeState();
}

class WidgetHomeState extends State<WidgetHome> {
  Map<String, dynamic>? _stats, _lic, _host, _sto;
  List<Map<String, dynamic>> _dues = const [], _docs = const [];
  int? _docTotal;
  String _version = '';
  bool _loaded = false, _online = false;
  final Set<String> _hidden = {};

  bool _may(String k) => widget.allowed == null || widget.allowed!.contains(k);
  bool _show(String id) => !_hidden.contains(id);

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
    _restoreHidden();
    final d = widget.debug;
    if (d != null) {
      _apply(d['dashboard'], d['briefing'], d['documents'], d['licence'], d['host'],
          {'version': d['version']}, d['storage'], now: true);
    } else {
      reload();
    }
  }

  Future<void> _restoreHidden() async {
    try {
      final p = await SharedPreferences.getInstance();
      final keys = p.getStringList('home.widgets.hidden') ?? const [];
      if (mounted) setState(() => _hidden.addAll(keys));
    } catch (_) {/* no prefs: everything shown */}
  }

  Future<void> _setHidden(String id, bool hide) async {
    setState(() => hide ? _hidden.add(id) : _hidden.remove(id));
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList('home.widgets.hidden', _hidden.toList());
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
        debugPrint('[home] $path: $e'); // that widget shows "—"; the rest carry on
        return null;
      }
    }

    final r = await Future.wait<dynamic>([
      one('/api/dashboard'),
      one('/api/briefing'),
      _may('documents') ? one('/api/documents', {'limit': '2'}) : Future<dynamic>.value(null),
      one('/api/licence/status'),
      one('/api/system/host'),
      one('/api/system/status'),
      one('/api/system/storage'),
    ]);
    if (!mounted) return;
    _apply(r[0], r[1], r[2], r[3], r[4], r[5], r[6]);
  }

  void _apply(Object? dash, Object? brief, Object? docs, Object? lic, Object? host, Object? status, Object? sto,
      {bool now = false}) {
    Map<String, dynamic>? m(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;
    List<Map<String, dynamic>> list(Object? v, String k) => [
          for (final e in (v is Map ? (v[k] as List? ?? const []) : const []))
            if (e is Map) Map<String, dynamic>.from(e),
        ];
    void set() {
      final d = m(dash);
      if (d != null && d['stats'] is Map) _stats = Map<String, dynamic>.from(d['stats'] as Map);
      _dues = list(brief, 'dues');
      _docs = list(docs, 'items').take(2).toList();
      if (docs is Map && docs['total'] is num) _docTotal = (docs['total'] as num).toInt();
      _lic = m(lic);
      _host = m(host);
      _version = '${m(status)?['version'] ?? ''}'.trim();
      _sto = m(sto);
      _online = _sto != null || _host != null;
      _loaded = true;
    }

    // From initState (test answers) the first build has not happened yet.
    now ? set() : setState(set);
  }

  Future<void> _pay(Map<String, dynamic> d) async {
    final session = _session;
    if (session == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final kind = d['payType'] == 'card' ? 'cards' : 'loans';
    try {
      await session.api.post('/api/$kind/${d['id']}/pay', const <String, dynamic>{});
      messenger.showSnackBar(const SnackBar(content: Text('Marked paid ✓')));
      await reload();
    } catch (e) {
      messenger.showSnackBar(const SnackBar(content: Text('Could not mark it paid. Try again.')));
    }
  }

  void _editWidgets() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(8, 0, 8, 12), children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Widgets on Home', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            for (final (id, label) in kHomeWidgets)
              SwitchListTile(
                key: ValueKey('widget-toggle-$id'),
                title: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
                value: _show(id),
                onChanged: (on) {
                  _setHidden(id, !on);
                  setSheet(() {});
                },
              ),
          ]),
        ),
      ),
    );
  }

  bool get _admin {
    try {
      return '${context.read<Session>().user?['role'] ?? ''}' == 'admin';
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final now = DateTime.now();
    final h = now.hour;
    final greet = h < 12 ? 'Good morning' : (h < 17 ? 'Good afternoon' : 'Good evening');
    final date = '${_days[now.weekday - 1]} ${now.day} ${_monthsLong[now.month - 1]}';
    const gap = SizedBox(height: 14);

    final children = <Widget>[
      // ── header ─────────────────────────────────────────────────────────
      Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(date,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFF6A6290), fontSize: 13, fontWeight: FontWeight.w700)),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(greet,
                  style: const TextStyle(
                      color: Color(0xFF1B1640), fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -.6)),
            ),
          ]),
        ),
        _RoundButton(
            key: const ValueKey('home-search'),
            icon: Icons.search_rounded,
            label: 'Search',
            onTap: () => widget.onOpen?.call('search')),
        const SizedBox(width: 8),
        _RoundButton(
            key: const ValueKey('home-edit-widgets'),
            icon: Icons.dashboard_customize_outlined,
            label: 'Edit widgets',
            onTap: _editWidgets),
      ]),
      gap,
    ];

    void add(Widget w) => children..add(w)..add(gap);

    if (_show('photos') && _may('gallery')) {
      add(_PhotosWidget(
        title: widget.memoryTitle,
        sub: widget.memorySub,
        image: widget.memoryImage,
        total: widget.photoTotal,
        onTap: widget.onOpenPhotos,
      ));
    }

    final drive = _show('drive') && _may('documents');
    final lic = _show('licence');
    if (drive || lic) {
      // Square at normal text size; a little taller when the phone's text is
      // turned up, so the licence lines are never cut.
      final grow = (MediaQuery.textScalerOf(context).scale(100) - 100).clamp(0, 60);
      add(SizedBox(
        height: 170 + grow * .9,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (drive) Expanded(child: _DriveWidget(docs: _docs, total: _docTotal, onTap: widget.onOpenFiles)),
          if (drive && lic) const SizedBox(width: 14),
          if (lic) Expanded(child: _LicenceWidget(lic: _lic, loaded: _loaded, onTap: () => widget.onOpen?.call('profile'))),
        ]),
      ));
    }

    if (_show('money')) {
      add(_MoneyWidget(stats: _stats, dues: _dues, loaded: _loaded, onPay: _pay, onOpen: widget.onOpen));
    }
    if (_show('computer')) {
      add(_ComputerWidget(
          host: _host,
          version: _version,
          storage: _sto,
          online: _online,
          loaded: _loaded,
          onTap: () => widget.onOpen?.call('profile')));
    }
    if (_show('storage')) {
      add(_StorageWidget(split: StorageSplit.of(_sto, admin: _admin), loaded: _loaded));
    }
    if (_show('shortcuts')) {
      add(_Shortcuts(may: _may, onOpen: widget.onOpen, dueCount: _dues.length));
    }

    return Container(
      key: const ValueKey('widget-home'),
      decoration: const BoxDecoration(
        color: Color(0xFFF6F1FF),
        gradient: RadialGradient(
          center: Alignment(-1, -1),
          radius: 1.3,
          colors: [Color(0xFFFFE3D1), Color(0xFFF1EBFF), Color(0xFFE3F3FF)],
          stops: [0, .5, 1],
        ),
      ),
      padding: EdgeInsets.fromLTRB(18, top + 14, 18, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }
}

// ------------------------------------------------------------------ pieces

const _white = TextStyle(color: Colors.white);
const _label = TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: .3);

/// A rounded widget surface: gradient, soft coloured shadow, a light top edge.
class _Widget extends StatelessWidget {
  const _Widget({
    super.key,
    required this.colours,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(14),
  });
  final List<Color> colours;
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(26);
    return Container(
      decoration: BoxDecoration(
        borderRadius: r,
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colours),
        boxShadow: [BoxShadow(color: colours.last.withValues(alpha: .26), blurRadius: 20, offset: const Offset(0, 10))],
        border: Border(top: BorderSide(color: Colors.white.withValues(alpha: .45), width: 1)),
      ),
      child: ClipRRect(
        borderRadius: r,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({super.key, required this.icon, required this.label, this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: Material(
          color: Colors.white.withValues(alpha: .8),
          borderRadius: BorderRadius.circular(14),
          elevation: 0,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: SizedBox(width: 44, height: 44, child: Icon(icon, size: 20, color: const Color(0xFF1B1640))),
          ),
        ),
      );
}

/// The small "PHOTOS" style label with a white icon chip.
class _Tag extends StatelessWidget {
  const _Tag(this.text, this.icon, this.iconColour, {this.dark = false});
  final String text;
  final IconData icon;
  final Color iconColour;
  final bool dark;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(color: dark ? const Color(0xFF3A2300) : Colors.white, borderRadius: BorderRadius.circular(6)),
          child: Icon(icon, size: 13, color: iconColour),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _label.copyWith(color: dark ? const Color(0xFF3A2300) : Colors.white)),
        ),
      ]);
}

class _PhotosWidget extends StatelessWidget {
  const _PhotosWidget({this.title, this.sub, this.image, this.total, this.onTap});
  final String? title, sub, image;
  final int? total;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final hasImage = (image ?? '').isNotEmpty;
    return Container(
      key: const ValueKey('widget-photos'),
      height: 170,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        boxShadow: const [BoxShadow(color: Color(0x59C83C78), blurRadius: 30, offset: Offset(0, 14))],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Stack(fit: StackFit.expand, children: [
              // The sunset art is always there: under the photo while it loads,
              // and on its own when there is nothing to show yet.
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(.5, -.4),
                    radius: 1.1,
                    colors: [Color(0xFFFFE29A), Color(0xFFFF8F6B), Color(0xFFE8467C), Color(0xFF6B2FD8)],
                    stops: [0, .3, .6, 1],
                  ),
                ),
              ),
              if (hasImage)
                Image(
                  image: ResizeImage(ThumbImage(thumbCacheKey(image!), image!), width: 720),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x00000000), Color(0x261E0A3C), Color(0x991E0A3C)],
                    stops: [.3, .6, 1],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const _Tag('PHOTOS', Icons.photo_outlined, Color(0xFF3B5BFD)),
                  const Spacer(),
                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        if ((sub ?? '').isNotEmpty)
                          Text(sub!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: _white.copyWith(fontSize: 12, fontWeight: FontWeight.w700)),
                        Text((title ?? '').isEmpty ? 'Your photos' : title!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _white.copyWith(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -.4)),
                      ]),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: .25), borderRadius: BorderRadius.circular(99)),
                      child: Text(_count(total), style: _white.copyWith(fontSize: 12, fontWeight: FontWeight.w800)),
                    ),
                  ]),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _DriveWidget extends StatelessWidget {
  const _DriveWidget({required this.docs, required this.total, this.onTap});
  final List<Map<String, dynamic>> docs;
  final int? total;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    String name(Map<String, dynamic> d) => '${d['title'] ?? d['filename'] ?? d['orig_name'] ?? 'File'}';
    // Two newest files fit at normal text size; one when the phone's text is
    // turned up, rather than a second one cut in half.
    final shown = docs.take(MediaQuery.textScalerOf(context).scale(1) > 1.15 ? 1 : 2);
    return _Widget(
      key: const ValueKey('widget-drive'),
      colours: const [Color(0xFF2EE59D), Color(0xFF0EA371)],
      onTap: onTap,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const _Tag('DRIVE', Icons.folder_outlined, Color(0xFF0EA371)),
        const SizedBox(height: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final d in shown) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: .2), borderRadius: BorderRadius.circular(9)),
                child: Text(name(d),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _white.copyWith(fontSize: 12, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 5),
            ],
          ]),
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text.rich(TextSpan(children: [
            TextSpan(text: _count(total), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const TextSpan(text: ' files', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          ]), style: _white),
        ),
      ]),
    );
  }
}

class _LicenceWidget extends StatelessWidget {
  const _LicenceWidget({required this.lic, required this.loaded, this.onTap});
  final Map<String, dynamic>? lic;
  final bool loaded;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final look = LicenceLook.of(lic);
    // Dark ink on the gold of an active licence, white on purple and red.
    final light = look.colours[1].computeLuminance() > .4;
    final ink = light ? const Color(0xFF3A2300) : Colors.white;
    final licensed = lic != null && lic!['licensed'] == true;
    final who = licensed ? '${lic!['name'] ?? ''}'.trim() : '';
    final days = look.days;
    final foot = look.forever
        ? 'No expiry'
        : days == null
            ? '—'
            : days < 0
                ? 'Ended'
                : '$days days left';
    final until = look.forever || days == null ? '' : niceDate(lic?['expires_on']);
    return _Widget(
      key: const ValueKey('widget-licence'),
      colours: [look.colours[2], look.colours[1], look.colours[0]],
      onTap: onTap,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _Tag('LICENCE', Icons.verified_user_outlined, light ? const Color(0xFFFFD35A) : look.colours[0], dark: light),
        const Spacer(),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(loaded ? look.label : '…',
              style: TextStyle(color: ink, fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -.4)),
        ),
        Text(who.isNotEmpty ? who : (licensed ? 'Licensed copy' : 'Runs on your computer'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: ink, fontSize: 12, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: look.ring,
            minHeight: 6,
            backgroundColor: ink.withValues(alpha: .18),
            valueColor: AlwaysStoppedAnimation(ink),
          ),
        ),
        const SizedBox(height: 5),
        Text(foot,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: ink, fontSize: 11.5, fontWeight: FontWeight.w800)),
        if (until.isNotEmpty)
          Text('${days != null && days < 0 ? 'on' : 'till'} $until',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: ink.withValues(alpha: .85), fontSize: 11, fontWeight: FontWeight.w700)),
      ]),
    );
  }
}

class _MoneyWidget extends StatelessWidget {
  const _MoneyWidget({required this.stats, required this.dues, required this.loaded, required this.onPay, this.onOpen});
  final Map<String, dynamic>? stats;
  final List<Map<String, dynamic>> dues;
  final bool loaded;
  final Future<void> Function(Map<String, dynamic>) onPay;
  final void Function(String key)? onOpen;

  @override
  Widget build(BuildContext context) {
    final s = stats ?? const <String, dynamic>{};
    final spent = _n(s['monthSpend']), income = _n(s['monthIncome']);
    final share = (spent != null && income != null && income > 0) ? (spent / income).clamp(0, 1).toDouble() : null;
    final next = dues.take(2).toList();
    final month = _monthsShort[DateTime.now().month - 1];

    Widget due(Map<String, dynamic> d, bool first) {
      final days = _n(d['days'])?.toInt() ?? 0;
      final amount = _n(d['amount']);
      final when = '${dueWhen(days)}${amount != null && amount > 0 ? ' · ${auroraMoney(amount)}' : ''}';
      final title = '${d['title'] ?? ''}';
      if (!first) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: .25), borderRadius: BorderRadius.circular(14)),
          child: Text('$title · ${dueWhen(days)}',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: _white.copyWith(fontSize: 12, fontWeight: FontWeight.w700)),
        );
      }
      return Container(
        padding: const EdgeInsets.fromLTRB(10, 7, 6, 7),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: .95), borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Color(0xFF3A1C0C), fontSize: 12.5, fontWeight: FontWeight.w800)),
              Text(when,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Color(0xFFB4501C), fontSize: 11, fontWeight: FontWeight.w700)),
            ]),
          ),
          if (d['payable'] == true)
            TextButton(
              key: const ValueKey('widget-pay'),
              onPressed: () => onPay(d),
              style: TextButton.styleFrom(
                backgroundColor: const Color(0xFFFF6A3D),
                foregroundColor: Colors.white,
                minimumSize: const Size(44, 32),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                shape: const StadiumBorder(),
                textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
              ),
              child: const Text('Pay'),
            ),
        ]),
      );
    }

    return _Widget(
      key: const ValueKey('widget-money'),
      colours: const [Color(0xFFFFB347), Color(0xFFFF6A3D)],
      onTap: () => onOpen?.call('expenses'),
      padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        SizedBox(
          width: 100,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FittedBox(fit: BoxFit.scaleDown, child: Text('SPENT · $month', style: _label)),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(stats == null ? '—' : auroraMoney(spent),
                  style: _white.copyWith(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -.5)),
            ),
            if (share != null) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: share,
                  minHeight: 6,
                  backgroundColor: Colors.white.withValues(alpha: .3),
                  valueColor: const AlwaysStoppedAnimation(Colors.white),
                ),
              ),
              const SizedBox(height: 4),
              Text('of ${auroraMoney(income)} income',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _white.copyWith(fontSize: 11, fontWeight: FontWeight.w700)),
            ],
          ]),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: next.isEmpty
              ? Text(loaded ? 'Nothing due soon' : '…',
                  style: _white.copyWith(fontSize: 13, fontWeight: FontWeight.w800))
              : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (final (i, d) in next.indexed) ...[
                    if (i > 0) const SizedBox(height: 6),
                    due(d, i == 0),
                  ],
                ]),
        ),
      ]),
    );
  }
}

class _ComputerWidget extends StatelessWidget {
  const _ComputerWidget({
    required this.host,
    required this.version,
    required this.storage,
    required this.online,
    required this.loaded,
    this.onTap,
  });
  final Map<String, dynamic>? host, storage;
  final String version;
  final bool online, loaded;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final h = host?['current'] is Map ? Map<String, dynamic>.from(host!['current'] as Map) : const <String, dynamic>{};
    String v(String k) => '${h[k] ?? ''}'.trim();
    final platform = v('platform');
    final os = v('os_name').isNotEmpty
        ? v('os_name')
        : platform.isEmpty
            ? 'Your computer'
            : platform[0].toUpperCase() + platform.substring(1);
    final ver = version.isNotEmpty ? version : v('app_version');
    final web = v('public_url').replaceFirst(RegExp(r'^https?://'), '').replaceFirst(RegExp(r'/$'), '');
    final up = _n(h['uptime_seconds']);

    final gauges = <(String, String, double, Color)>[];
    final disk = storage?['disk'] is Map ? storage!['disk'] as Map : null;
    final total = _n(disk?['total']) ?? 0, free = _n(disk?['free']) ?? 0;
    if (total > 0) {
      gauges.add(('Disk', '${_bytes(free)} free', ((total - free) / total).clamp(0, 1).toDouble(), const Color(0xFF38BDF8)));
    }
    final memT = _n(h['mem_total']) ?? 0, memU = _n(h['mem_used']);
    if (memT > 0 && memU != null) {
      gauges.add(('Memory', '${(memU / 1073741824).toStringAsFixed(1)} / ${_bytes(memT)}',
          (memU / memT).clamp(0, 1).toDouble(), const Color(0xFFA78BFA)));
    }
    final cpu = _n(h['cpu_percent']);
    if (cpu != null) {
      final cores = _n(h['cpu_count']);
      gauges.add(('Processor', cores != null ? '${cores.toInt()} cores' : 'in use',
          (cpu / 100).clamp(0, 1).toDouble(), const Color(0xFF34D399)));
    }

    const sub = TextStyle(color: Color(0xFFAAB4E8), fontSize: 11.5, fontWeight: FontWeight.w600);
    return _Widget(
      key: const ValueKey('widget-computer'),
      colours: const [Color(0xFF1F2A5C), Color(0xFF0F1433)],
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              gradient: const LinearGradient(colors: [Color(0xFF5FE0FF), Color(0xFF2A6BFF)]),
            ),
            child: const Icon(Icons.desktop_windows_outlined, color: Colors.white, size: 17),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('This computer',
                  style: _white.copyWith(fontSize: 14, fontWeight: FontWeight.w800), maxLines: 1, overflow: TextOverflow.ellipsis),
              Text([os, if (ver.isNotEmpty) 'SafeNest $ver'].join(' · '),
                  style: sub, maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: (online ? const Color(0xFF5FF0B0) : const Color(0xFFFF8A8A)).withValues(alpha: .14),
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(!loaded ? '…' : (online ? '● Online' : '● Offline'),
                style: TextStyle(
                    color: online ? const Color(0xFF5FF0B0) : const Color(0xFFFF8A8A),
                    fontSize: 11,
                    fontWeight: FontWeight.w800)),
          ),
        ]),
        if (gauges.isNotEmpty) ...[
          const SizedBox(height: 12),
          Row(children: [
            for (final (i, g) in gauges.indexed) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: _Gauge(name: g.$1, detail: g.$2, value: g.$3, colour: g.$4)),
            ],
          ]),
        ],
        if (up != null || web.isNotEmpty) ...[
          const SizedBox(height: 10),
          Row(children: [
            if (up != null) Text(uptimeText(up).replaceFirst('up', 'Up'), style: sub.copyWith(fontWeight: FontWeight.w700)),
            const Spacer(),
            if (web.isNotEmpty)
              Flexible(
                child: Text(web,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: sub.copyWith(fontWeight: FontWeight.w700)),
              ),
          ]),
        ],
      ]),
    );
  }
}

class _Gauge extends StatelessWidget {
  const _Gauge({required this.name, required this.detail, required this.value, required this.colour});
  final String name, detail;
  final double value;
  final Color colour;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: .06), borderRadius: BorderRadius.circular(16)),
        child: Column(children: [
          SizedBox(
            width: 54,
            height: 54,
            child: Stack(fit: StackFit.expand, children: [
              CircularProgressIndicator(
                value: value,
                strokeWidth: 6,
                backgroundColor: Colors.white.withValues(alpha: .12),
                valueColor: AlwaysStoppedAnimation(colour),
              ),
              Center(
                child: Text('${(value * 100).round()}%',
                    style: _white.copyWith(fontSize: 12, fontWeight: FontWeight.w800)),
              ),
            ]),
          ),
          const SizedBox(height: 6),
          FittedBox(
              fit: BoxFit.scaleDown, child: Text(name, style: _white.copyWith(fontSize: 11.5, fontWeight: FontWeight.w800))),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(detail,
                style: const TextStyle(color: Color(0xFFAAB4E8), fontSize: 10.5, fontWeight: FontWeight.w600)),
          ),
        ]),
      );
}

class _StorageWidget extends StatelessWidget {
  const _StorageWidget({required this.split, required this.loaded});
  final StorageSplit? split;
  final bool loaded;

  static const _photos = Color(0xFF3B5BFD), _drive = Color(0xFF0EA371), _other = Color(0xFFC07BFF);

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF1B1640), mute = Color(0xFF6A6290);
    final s = split;
    // Shrinks as one line rather than spilling past the card with a wide font.
    Widget row(Color c, String k, num v) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text.rich(
            TextSpan(children: [
              TextSpan(text: '● ', style: TextStyle(color: c)),
              TextSpan(text: '$k  '),
              TextSpan(text: _bytes(v), style: const TextStyle(fontWeight: FontWeight.w800)),
            ]),
            maxLines: 1,
            style: const TextStyle(color: ink, fontSize: 12, fontWeight: FontWeight.w700),
          ),
        );

    return Container(
      key: const ValueKey('widget-storage'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: const LinearGradient(
            begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Colors.white, Color(0xFFF3EFFF)]),
        boxShadow: const [BoxShadow(color: Color(0x243C288C), blurRadius: 24, offset: Offset(0, 12))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Flexible(
            child: Text('STORAGE',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: mute, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: .3)),
          ),
          const Spacer(),
          if (s != null)
            Flexible(
              child: Text('${_bytes(s.total)} drive',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: mute, fontSize: 12, fontWeight: FontWeight.w700)),
            ),
        ]),
        const SizedBox(height: 6),
        if (s == null)
          Text(loaded ? 'Not available right now' : '…',
              style: const TextStyle(color: ink, fontSize: 15, fontWeight: FontWeight.w800))
        else ...[
          Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: _bytes(s.used), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                  const TextSpan(text: ' used', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: mute)),
                ]), style: const TextStyle(color: ink)),
              ),
            ),
            Text('${_bytes(s.free)} free',
                style: const TextStyle(color: Color(0xFF0EA371), fontSize: 13, fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 12,
              child: ColoredBox(
                color: const Color(0xFFEBE7F6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (final (v, c) in [(s.photos, _photos), (s.drive, _drive), (s.other, _other)])
                    if (v > 0) Expanded(flex: math.max(1, (v / s.total * 1000).round()), child: ColoredBox(color: c)),
                  if (s.free > 0) Expanded(flex: math.max(1, (s.free / s.total * 1000).round()), child: const SizedBox()),
                ]),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: row(_photos, 'Photos', s.photos)),
            const SizedBox(width: 16),
            Expanded(child: row(_drive, 'Drive', s.drive)),
          ]),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(child: row(_other, 'Other', s.other)),
            const SizedBox(width: 16),
            const Expanded(child: SizedBox()),
          ]),
        ],
      ]),
    );
  }
}

class _Shortcuts extends StatelessWidget {
  const _Shortcuts({required this.may, this.onOpen, required this.dueCount});
  final bool Function(String) may;
  final void Function(String key)? onOpen;
  final int dueCount;

  static const _all = <(String, String, IconData, List<Color>)>[
    ('notes', 'Notes', Icons.sticky_note_2_outlined, [Color(0xFFC07BFF), Color(0xFF7B2CFF)]),
    ('vault', 'Vault', Icons.lock_outline_rounded, [Color(0xFFFF7EB3), Color(0xFFE0245E)]),
    ('todos', 'To-dos', Icons.check_rounded, [Color(0xFF5FE0FF), Color(0xFF0B8FD6)]),
    ('reminders', 'Reminders', Icons.notifications_none_rounded, [Color(0xFFFFE066), Color(0xFFF5A300)]),
  ];

  @override
  Widget build(BuildContext context) {
    final items = [for (final m in _all) if (may(m.$1)) m];
    if (items.isEmpty) return const SizedBox.shrink();
    return Row(key: const ValueKey('widget-shortcuts'), children: [
      for (final m in items)
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => onOpen?.call(m.$1),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Stack(clipBehavior: Clip.none, children: [
                  Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: m.$4),
                      boxShadow: [BoxShadow(color: m.$4.last.withValues(alpha: .35), blurRadius: 16, offset: const Offset(0, 8))],
                    ),
                    child: Icon(m.$3, color: Colors.white, size: 25),
                  ),
                  if (m.$1 == 'reminders' && dueCount > 0)
                    Positioned(
                      top: -4,
                      right: -4,
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 18),
                        height: 18,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE0245E),
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                        child: Text(dueCount > 9 ? '9+' : '$dueCount',
                            style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w800)),
                      ),
                    ),
                ]),
                const SizedBox(height: 6),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(m.$2,
                      maxLines: 1,
                      style: const TextStyle(color: Color(0xFF1B1640), fontSize: 11.5, fontWeight: FontWeight.w700)),
                ),
              ]),
            ),
          ),
        ),
    ]);
  }
}
