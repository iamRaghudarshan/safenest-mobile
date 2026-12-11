/// Home as iPhone-style widgets on glass — canvas "SafeNest Home details",
/// picked 10 Dec 2026 (W1, then the full-details round).
///
///   greeting    profile photo, good morning/afternoon/evening/night, date;
///               the card's sky follows the time of day
///   Photos      wide memory widget (album cover or newest photo) + count
///   Drive       two newest files on white rows, with size
///   Money       spent this month + the next two things due, with Pay
///   modules     compact 4-across tiles: loans, insurance, investments,
///               to-dos, habits, notes, sheets, vault
///   shortcuts   Notes, Vault, To-dos, Reminders
///   DETAILS     Licence, This computer, Storage — frosted glass, compact
///
/// The page is lavender mist (option A4) under frosted white detail cards.
/// Every widget but the greeting can be hidden from the "edit widgets" sheet;
/// the choice is kept in preferences under `home.widgets.hidden`.
library;

import 'connection_card.dart';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../session.dart';
import '../thumb_cache.dart';
import 'aurora_bento.dart' show auroraMoney, dueWhen;
import 'aurora_system.dart' show LicenceLook;
import 'avatar.dart';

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
const _monthsShort = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
const _monthsMid = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "2 Sep 2026" from either "2026-09-02" or the server's "02-09-2026[, 9:12 AM]".
/// Anything else comes back as it was; nothing at all is "".
String homeDay(Object? raw) {
  final s = '${raw ?? ''}'.trim();
  var m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(s);
  if (m != null) return '${int.parse(m[3]!)} ${_monthsMid[int.parse(m[2]!) - 1]} ${m[1]}';
  m = RegExp(r'^(\d{2})-(\d{2})-(\d{4})').firstMatch(s);
  if (m != null) return '${int.parse(m[1]!)} ${_monthsMid[int.parse(m[2]!) - 1]} ${m[3]}';
  return s;
}

/// The four skies of the greeting card.
enum DayPart { morning, afternoon, evening, night }

/// 5–11 morning, 12–16 afternoon, 17–20 evening, 21–4 night.
DayPart dayPartOf(int hour) => hour >= 5 && hour < 12
    ? DayPart.morning
    : hour >= 12 && hour < 17
        ? DayPart.afternoon
        : hour >= 17 && hour < 21
            ? DayPart.evening
            : DayPart.night;

String greetingOf(DayPart p) => switch (p) {
      DayPart.morning => 'Good morning',
      DayPart.afternoon => 'Good afternoon',
      DayPart.evening => 'Good evening',
      DayPart.night => 'Good night',
    };

/// The widgets the edit sheet can hide, in page order.
const kHomeWidgets = <(String, String)>[
  ('photos', 'Photos memory'),
  ('drive', 'Drive'),
  ('money', 'Spent & due'),
  ('modules', 'Your modules'),
  ('shortcuts', 'Shortcuts'),
  ('licence', 'Licence'),
  ('computer', 'This computer'),
  ('storage', 'Storage'),
];

/// Storage split for the Storage widget. Pure, so it is tested.
class StorageSplit {
  const StorageSplit({
    required this.total,
    required this.free,
    required this.photos,
    required this.drive,
    this.photoFiles,
    this.driveFiles,
    this.avatars = 0,
    this.avatarFiles,
    this.database,
  });
  final num total, free, photos, drive, avatars;
  final int? photoFiles, driveFiles, avatarFiles;

  /// The records database (admins only — the server sends it to them alone).
  final num? database;

  num get used => math.max<num>(0, total - free);
  num get other => math.max<num>(0, used - photos - drive - avatars - (database ?? 0));

  static StorageSplit? of(Map<String, dynamic>? sto, {bool admin = false}) {
    if (sto == null) return null;
    final disk = sto['disk'] is Map ? sto['disk'] as Map : null;
    final total = _n(disk?['total']) ?? 0, free = _n(disk?['free']) ?? 0;
    if (total <= 0) return null;
    final use = ((admin ? sto['server'] : null) ?? sto['mine']);
    final mods = use is Map && use['modules'] is Map ? use['modules'] as Map : const {};
    Map part(String k) => mods[k] is Map ? mods[k] as Map : const {};
    num bytes(String k) => _n(part(k)['bytes']) ?? 0;
    int? files(String k) => _n(part(k)['files'])?.toInt();
    return StorageSplit(
      total: total,
      free: free,
      photos: bytes('gallery'),
      drive: bytes('documents'),
      photoFiles: files('gallery'),
      driveFiles: files('documents'),
      avatars: bytes('avatars'),
      avatarFiles: files('avatars'),
      database: admin ? _n(sto['database']) : null,
    );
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
    this.now,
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

  /// The clock the greeting reads (tests); the real one when null.
  final DateTime? now;

  @override
  State<WidgetHome> createState() => WidgetHomeState();
}

class WidgetHomeState extends State<WidgetHome> {
  Map<String, dynamic>? _stats, _totals, _lic, _host, _sto;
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
      if (d != null && d['moduleTotals'] is Map) _totals = Map<String, dynamic>.from(d['moduleTotals'] as Map);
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
      useRootNavigator: true,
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
    const gap = SizedBox(height: 14);

    final children = <Widget>[
      _Greeting(
        name: widget.name,
        now: widget.now ?? DateTime.now(),
        onSearch: () => widget.onOpen?.call('search'),
        onEdit: _editWidgets,
        onProfile: () => widget.onOpen?.call('profile'),
      ),
      gap,
      // How the phone reaches the computer: Wi-Fi (direct) or the internet.
      // Folded to one line; tap to choose (connection_card.dart).
      const ConnectionCard(),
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
    if (_show('drive') && _may('documents')) {
      add(_DriveWidget(docs: _docs, total: _docTotal, loaded: _loaded, onTap: widget.onOpenFiles));
    }
    if (_show('money')) {
      add(_MoneyWidget(stats: _stats, dues: _dues, loaded: _loaded, onPay: _pay, onOpen: widget.onOpen));
    }
    if (_show('modules')) {
      final tiles = _ModuleTiles.from(_totals, _may);
      if (tiles.isNotEmpty) {
        children.add(const _Section('YOUR MODULES'));
        add(_ModuleTiles(tiles: tiles, onOpen: widget.onOpen));
      }
    }
    if (_show('shortcuts')) {
      add(_Shortcuts(may: _may, onOpen: widget.onOpen, dueCount: _dues.length));
    }

    final details = [
      if (_show('licence'))
        _LicenceWidget(lic: _lic, loaded: _loaded, onTap: () => widget.onOpen?.call('profile')),
      if (_show('computer'))
        _ComputerWidget(
            host: _host,
            version: _version,
            storage: _sto,
            online: _online,
            loaded: _loaded,
            onTap: () => widget.onOpen?.call('profile')),
      if (_show('storage'))
        _StorageWidget(
            split: StorageSplit.of(_sto, admin: _admin), totals: _totals, may: _may, loaded: _loaded),
    ];
    if (details.isNotEmpty) {
      children.add(const _Section('DETAILS'));
      for (final d in details) {
        add(d);
      }
    }

    return Stack(key: const ValueKey('widget-home'), children: [
      const Positioned.fill(child: CustomPaint(painter: _AuroraPainter())),
      Padding(
        padding: EdgeInsets.fromLTRB(16, top + 12, 16, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      ),
    ]);
  }
}

// ------------------------------------------------------------------ surfaces

const _white = TextStyle(color: Colors.white);
const _label = TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: .3);
/// Lavender mist (canvas option A4, 10 Dec 2026).
const kHomePageColour = Color(0xFFF2EFFF);
const _pageBase = kHomePageColour;

/// Lavender with soft lilac and periwinkle glows behind the frosted cards.
class _AuroraPainter extends CustomPainter {
  const _AuroraPainter();

  static const _glows = <(double, double, double, Color)>[
    (.0, .04, .60, Color(0xFFD6C8FF)),
    (1.0, .22, .60, Color(0xFFB9CBFF)),
    (.0, .48, .60, Color(0xFFE6C8FF)),
    (1.0, .70, .60, Color(0xFFC4D2FF)),
    (.10, .92, .65, Color(0xFFDCCFFF)),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_pageBase, _pageBase],
        ).createShader(rect),
    );
    for (final (x, y, r, c) in _glows) {
      final centre = Offset(size.width * x, size.height * y);
      final radius = size.width * r;
      canvas.drawCircle(
        centre,
        radius,
        Paint()
          ..shader = RadialGradient(colors: [c, c.withValues(alpha: 0)])
              .createShader(Rect.fromCircle(center: centre, radius: radius)),
      );
    }
  }

  @override
  bool shouldRepaint(_AuroraPainter old) => false;
}

/// A light sheen across the top-left of a card: what makes it read as glass.
const _sheen = BoxDecoration(
  gradient: LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0x38FFFFFF), Color(0x00FFFFFF)],
    stops: [0, .38],
  ),
);

/// A colourful widget: gradient, coloured shadow, white rim and a sheen.
class _Widget extends StatelessWidget {
  const _Widget({
    super.key,
    required this.colours,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(14),
    this.radius = 26,
  });
  final List<Color> colours;
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    return Container(
      decoration: BoxDecoration(
        borderRadius: r,
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colours),
        boxShadow: [BoxShadow(color: colours.last.withValues(alpha: .35), blurRadius: 20, offset: const Offset(0, 10))],
        border: Border.all(color: Colors.white.withValues(alpha: .35)),
      ),
      foregroundDecoration: _sheen.copyWith(borderRadius: r),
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

/// Frosted glass: blurs the aurora behind it, white rim brighter top-left.
class _Glass extends StatelessWidget {
  const _Glass({super.key, required this.child, this.onTap, this.padding = const EdgeInsets.fromLTRB(14, 12, 14, 13)});
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(22);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: const [BoxShadow(color: Color(0x243C288C), blurRadius: 26, offset: Offset(0, 10))],
      ),
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: r,
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xC7FFFFFF), Color(0x8CFFFFFF)],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: .95)),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
            ),
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
        child: Text(text,
            style: TextStyle(
                color: const Color(0xFF6A6290), fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: .6)),
      );
}

/// The small "PHOTOS" style label with a white icon chip.
class _Tag extends StatelessWidget {
  const _Tag(this.text, this.icon, this.iconColour);
  final String text;
  final IconData icon;
  final Color iconColour;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)),
          child: Icon(icon, size: 13, color: iconColour),
        ),
        const SizedBox(width: 6),
        Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: _label)),
      ]);
}

// ------------------------------------------------------------------ greeting

class _Greeting extends StatelessWidget {
  const _Greeting({required this.name, required this.now, this.onSearch, this.onEdit, this.onProfile});
  final String name;
  final DateTime now;
  final VoidCallback? onSearch, onEdit, onProfile;

  static const _skies = <DayPart, List<Color>>{
    DayPart.morning: [Color(0xFFFFE8A3), Color(0xFFFFC3A0), Color(0xFFFFAFBD)],
    DayPart.afternoon: [Color(0xFFA8E6FF), Color(0xFF7CC4FF), Color(0xFF8FA8FF)],
    DayPart.evening: [Color(0xFFFF9A76), Color(0xFFE8467C), Color(0xFF6B2FD8)],
    DayPart.night: [Color(0xFF2B2D7A), Color(0xFF3B2A8A), Color(0xFF5B3FB0)],
  };

  @override
  Widget build(BuildContext context) {
    final part = dayPartOf(now.hour);
    final light = part == DayPart.morning || part == DayPart.afternoon;
    final ink = switch (part) {
      DayPart.morning => const Color(0xFF3A2300),
      DayPart.afternoon => const Color(0xFF0B2A55),
      _ => Colors.white,
    };
    final first = name.trim().split(RegExp(r'\s+')).first;
    final h = now.hour % 12 == 0 ? 12 : now.hour % 12;
    final time = '$h:${now.minute.toString().padLeft(2, '0')} ${now.hour < 12 ? 'am' : 'pm'}';
    final date = '${_days[now.weekday - 1]}, ${now.day} ${_monthsMid[now.month - 1]} · $time';
    final r = BorderRadius.circular(24);

    Widget button(Key key, IconData icon, String label, VoidCallback? onTap) => Semantics(
          button: true,
          label: label,
          child: Material(
            color: Colors.white.withValues(alpha: light ? .45 : .16),
            shape: CircleBorder(side: BorderSide(color: Colors.white.withValues(alpha: .55))),
            child: InkWell(
              key: key,
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox(width: 38, height: 38, child: Icon(icon, size: 18, color: ink)),
            ),
          ),
        );

    return Container(
      key: const ValueKey('widget-greeting'),
      decoration: BoxDecoration(
        borderRadius: r,
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: _skies[part]!),
        border: Border.all(color: Colors.white.withValues(alpha: .55)),
        boxShadow: [BoxShadow(color: _skies[part]!.last.withValues(alpha: .35), blurRadius: 22, offset: const Offset(0, 10))],
      ),
      foregroundDecoration: _sheen.copyWith(borderRadius: r),
      child: ClipRRect(
        borderRadius: r,
        child: Stack(children: [
          Positioned.fill(child: CustomPaint(painter: _SkyPainter(part))),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              GestureDetector(onTap: onProfile, child: _Face(name: name)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(first.isEmpty ? greetingOf(part) : '${greetingOf(part)}, $first',
                        style: TextStyle(color: ink, fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: -.3)),
                  ),
                  const SizedBox(height: 2),
                  Text(date,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: ink.withValues(alpha: .8), fontSize: 11.5, fontWeight: FontWeight.w700)),
                ]),
              ),
              const SizedBox(width: 8),
              button(const ValueKey('home-search'), Icons.search_rounded, 'Search', onSearch),
              const SizedBox(width: 6),
              button(const ValueKey('home-edit-widgets'), Icons.dashboard_customize_outlined, 'Edit widgets', onEdit),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Profile photo with a white ring; initials when there is no session (tests).
class _Face extends StatelessWidget {
  const _Face({required this.name});
  final String name;

  @override
  Widget build(BuildContext context) {
    var hasSession = true;
    try {
      context.read<Session>();
    } catch (_) {
      hasSession = false;
    }
    final letter = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();
    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: .9),
        boxShadow: const [BoxShadow(color: Color(0x2E000000), blurRadius: 12, offset: Offset(0, 4))],
      ),
      child: hasSession
          ? const Avatar(size: 46)
          : Container(
              width: 46,
              height: 46,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(colors: [Color(0xFFFFD1A8), Color(0xFFC97B5A)]),
              ),
              child: Text(letter, style: _white.copyWith(fontSize: 19, fontWeight: FontWeight.w800)),
            ),
    );
  }
}

/// Sun, cloud, sunset or moon and stars behind the greeting.
class _SkyPainter extends CustomPainter {
  const _SkyPainter(this.part);
  final DayPart part;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final p = Paint();
    switch (part) {
      case DayPart.morning:
        p.color = const Color(0x59FFF6C9);
        canvas.drawCircle(Offset(w - 34, 20), 34, p);
        p.color = const Color(0xFFFFF6C9);
        canvas.drawCircle(Offset(w - 34, 20), 21, p);
      case DayPart.afternoon:
        p.color = const Color(0xFFFFFBE0);
        canvas.drawCircle(Offset(w - 44, 10), 20, p);
        p.color = Colors.white.withValues(alpha: .6);
        canvas.drawOval(Rect.fromCenter(center: Offset(w - 100, h - 14), width: 80, height: 24), p);
      case DayPart.evening:
        p.color = const Color(0xD9FFD27A);
        canvas.drawCircle(Offset(w - 34, h - 6), 26, p);
        p.color = const Color(0x59280E46);
        canvas.drawPath(
          Path()
            ..moveTo(w - 190, h)
            ..lineTo(w - 140, h - 24)
            ..lineTo(w - 100, h - 10)
            ..lineTo(w - 50, h - 32)
            ..lineTo(w, h - 14)
            ..lineTo(w, h)
            ..close(),
          p,
        );
      case DayPart.night:
        p.color = const Color(0xFFFFF3C4);
        canvas.drawCircle(Offset(w - 34, 22), 15, p);
        p.color = const Color(0xFF3A3290);
        canvas.drawCircle(Offset(w - 27, 17), 13, p);
        p.color = Colors.white;
        for (final (x, y, r) in const [(120.0, 16.0, 1.6), (90.0, 48.0, 1.2), (150.0, 38.0, 1.4), (70.0, 66.0, 1.0), (20.0, 60.0, 1.3)]) {
          canvas.drawCircle(Offset(w - x, y), r, p);
        }
    }
  }

  @override
  bool shouldRepaint(_SkyPainter old) => old.part != part;
}

// ------------------------------------------------------------------ photos, drive, money

class _PhotosWidget extends StatelessWidget {
  const _PhotosWidget({this.title, this.sub, this.image, this.total, this.onTap});
  final String? title, sub, image;
  final int? total;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final hasImage = (image ?? '').isNotEmpty;
    final r = BorderRadius.circular(26);
    return Container(
      key: const ValueKey('widget-photos'),
      height: 180,
      decoration: BoxDecoration(
        borderRadius: r,
        border: Border.all(color: Colors.white.withValues(alpha: .35)),
        boxShadow: const [BoxShadow(color: Color(0x59C83C78), blurRadius: 30, offset: Offset(0, 14))],
      ),
      foregroundDecoration: _sheen.copyWith(borderRadius: r),
      child: ClipRRect(
        borderRadius: r,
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
                      child: Text('${_count(total)} photos',
                          style: _white.copyWith(fontSize: 12, fontWeight: FontWeight.w800)),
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

(IconData, Color) _fileLook(String name) {
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  return switch (ext) {
    'pdf' => (Icons.picture_as_pdf_outlined, const Color(0xFFE0245E)),
    'xlsx' || 'xls' || 'csv' || 'ods' => (Icons.table_chart_outlined, const Color(0xFF0EA371)),
    'jpg' || 'jpeg' || 'png' || 'heic' || 'webp' || 'gif' => (Icons.image_outlined, const Color(0xFF3B5BFD)),
    'mp4' || 'mov' || 'mkv' => (Icons.movie_outlined, const Color(0xFF7B2CFF)),
    'doc' || 'docx' || 'txt' || 'md' => (Icons.article_outlined, const Color(0xFF2A6BFF)),
    _ => (Icons.insert_drive_file_outlined, const Color(0xFF5B7A6E)),
  };
}

class _DriveWidget extends StatelessWidget {
  const _DriveWidget({required this.docs, required this.total, required this.loaded, this.onTap});
  final List<Map<String, dynamic>> docs;
  final int? total;
  final bool loaded;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    String name(Map<String, dynamic> d) => '${d['title'] ?? d['filename'] ?? d['orig_name'] ?? 'File'}';
    String file(Map<String, dynamic> d) => '${d['filename'] ?? d['orig_name'] ?? d['title'] ?? ''}';
    return _Widget(
      key: const ValueKey('widget-drive'),
      colours: const [Color(0xFF2EE59D), Color(0xFF0EA371)],
      onTap: onTap,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(child: _Tag('DRIVE', Icons.folder_outlined, Color(0xFF0EA371))),
          Text('${_count(total)} files', style: _white.copyWith(fontSize: 12, fontWeight: FontWeight.w800)),
        ]),
        const SizedBox(height: 10),
        if (docs.isEmpty)
          Text(loaded ? 'No files yet' : '…', style: _white.copyWith(fontSize: 13, fontWeight: FontWeight.w700))
        else
          for (final (i, d) in docs.indexed) ...[
            if (i > 0) const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                boxShadow: const [BoxShadow(color: Color(0x2E043C28), blurRadius: 10, offset: Offset(0, 4))],
              ),
              child: Row(children: [
                Icon(_fileLook(file(d).isEmpty ? name(d) : file(d)).$1,
                    size: 17, color: _fileLook(file(d).isEmpty ? name(d) : file(d)).$2),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(name(d),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xFF0B3D2C), fontSize: 12.5, fontWeight: FontWeight.w800)),
                ),
                if (_n(d['size_bytes']) case final s? when s > 0) ...[
                  const SizedBox(width: 8),
                  Text(_bytes(s),
                      style: const TextStyle(color: Color(0xFF5B7A6E), fontSize: 10.5, fontWeight: FontWeight.w700)),
                ],
              ]),
            ),
          ],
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
      final when = '${amount != null && amount > 0 ? '${auroraMoney(amount)} · ' : ''}${dueWhen(days)}';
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
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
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
          width: 104,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FittedBox(
                fit: BoxFit.scaleDown, child: _Tag('SPENT · $month', Icons.account_balance_wallet_outlined, const Color(0xFFFF6A3D))),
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

// ------------------------------------------------------------------ modules

typedef _Tile = ({String key, String label, IconData icon, List<Color> colours, String value});

class _ModuleTiles extends StatelessWidget {
  const _ModuleTiles({required this.tiles, this.onOpen});
  final List<_Tile> tiles;
  final void Function(String key)? onOpen;

  /// (open key, totals key, label, icon, colours, money total key)
  static const _all = <(String, String, String, IconData, List<Color>, String?)>[
    ('loans', 'loans', 'Loans', Icons.account_balance_outlined, [Color(0xFF7B8CFF), Color(0xFF4338CA)], 'loansValue'),
    ('insurance', 'insurance', 'Insurance', Icons.shield_outlined, [Color(0xFF5FD3C6), Color(0xFF0F8F8A)], null),
    ('investments', 'investments', 'Investments', Icons.trending_up_rounded, [Color(0xFF4ADE80), Color(0xFF15803D)],
        'investValue'),
    ('todos', 'todo', 'To-dos', Icons.check_circle_outline_rounded, [Color(0xFF5FE0FF), Color(0xFF0B8FD6)], null),
    ('habits', 'habits', 'Habits', Icons.local_fire_department_outlined, [Color(0xFFFF9A8B), Color(0xFFE0457B)], null),
    ('notes', 'notes', 'Notes', Icons.sticky_note_2_outlined, [Color(0xFFC07BFF), Color(0xFF7B2CFF)], null),
    ('sheets', 'sheets', 'Sheets', Icons.grid_on_outlined, [Color(0xFF34D399), Color(0xFF047857)], null),
    ('vault', 'vault', 'Vault', Icons.lock_outline_rounded, [Color(0xFFFF7EB3), Color(0xFFBE185D)], null),
  ];

  /// The tiles to draw: modules the account may open and the server counted.
  static List<_Tile> from(Map<String, dynamic>? totals, bool Function(String) may) {
    if (totals == null) return const [];
    return [
      for (final (open, k, label, icon, colours, money) in _all)
        if (may(open) && _n(totals[k]) != null)
          (
            key: open,
            label: label,
            icon: icon,
            colours: colours,
            value: money != null && (_n(totals[money]) ?? 0) > 0
                ? auroraMoney(_n(totals[money]))
                : _count(_n(totals[k])!.toInt()),
          ),
    ];
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        key: const ValueKey('widget-modules'),
        builder: (context, box) {
          const cols = 4, gap = 8.0;
          final w = (box.maxWidth - gap * (cols - 1)) / cols;
          return Wrap(spacing: gap, runSpacing: gap, children: [
            for (final t in tiles)
              SizedBox(
                width: w,
                child: _Widget(
                  key: ValueKey('module-${t.key}'),
                  colours: t.colours,
                  radius: 16,
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 9),
                  onTap: () => onOpen?.call(t.key),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)),
                      child: Icon(t.icon, size: 13, color: t.colours.last),
                    ),
                    const SizedBox(height: 6),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(t.value, style: _white.copyWith(fontSize: 16, fontWeight: FontWeight.w800)),
                    ),
                    Text(t.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _white.copyWith(fontSize: 10, fontWeight: FontWeight.w700)),
                  ]),
                ),
              ),
          ]);
        },
      );
}

class _Shortcuts extends StatelessWidget {
  const _Shortcuts({required this.may, this.onOpen, required this.dueCount});
  final bool Function(String) may;
  final void Function(String key)? onOpen;
  final int dueCount;

  static const _all = <(String, String, IconData, List<Color>)>[
    ('notes', 'Notes', Icons.sticky_note_2_outlined, [Color(0xFFC07BFF), Color(0xFF7B2CFF)]),
    ('vault', 'Vault', Icons.lock_outline_rounded, [Color(0xFFFF7EB3), Color(0xFFE0245E)]),
    ('todos', 'To-dos', Icons.check_circle_outline_rounded, [Color(0xFF5FE0FF), Color(0xFF0B8FD6)]),
    ('reminders', 'Reminders', Icons.notifications_none_rounded, [Color(0xFFFFE066), Color(0xFFF5A300)]),
  ];

  @override
  Widget build(BuildContext context) {
    final items = [for (final m in _all) if (may(m.$1)) m];
    if (items.isEmpty) return const SizedBox.shrink();
    return _Glass(
      key: const ValueKey('widget-shortcuts'),
      padding: const EdgeInsets.fromLTRB(8, 14, 8, 12),
      child: Row(children: [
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
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: m.$4),
                        border: Border.all(color: Colors.white.withValues(alpha: .35)),
                        boxShadow: [BoxShadow(color: m.$4.last.withValues(alpha: .35), blurRadius: 16, offset: const Offset(0, 8))],
                      ),
                      child: Icon(m.$3, color: Colors.white, size: 26),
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
                        maxLines: 1, style: const TextStyle(color: _ink, fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ details (glass)

const _ink = Color(0xFF1B1640);
const _keyStyle = TextStyle(color: Color(0xFF6A6290), fontSize: 10.5, fontWeight: FontWeight.w600);
const _valStyle = TextStyle(color: _ink, fontSize: 12.5, fontWeight: FontWeight.w800);

/// Icon chip + title + status pill: the first line of every details card.
class _DetailHead extends StatelessWidget {
  const _DetailHead({required this.icon, required this.colours, required this.title, this.sub, this.pill, this.pillColour});
  final IconData icon;
  final List<Color> colours;
  final String title;
  final String? sub, pill;
  final Color? pillColour;

  @override
  Widget build(BuildContext context) {
    final pc = pillColour ?? const Color(0xFF0B7A50);
    return Row(children: [
      Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colours),
        ),
        child: Icon(icon, size: 15, color: Colors.white),
      ),
      const SizedBox(width: 8),
      Expanded(
        flex: 3,
        child: Text.rich(
          TextSpan(children: [
            TextSpan(text: title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
            if ((sub ?? '').isNotEmpty) TextSpan(text: ' · $sub', style: _keyStyle.copyWith(fontSize: 11)),
          ]),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: _ink),
        ),
      ),
      if ((pill ?? '').isNotEmpty) ...[
        const SizedBox(width: 6),
        // Flexible so a long state ("✓ Own copy") on a narrow phone with big
        // text shortens rather than pushing past the card.
        Flexible(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: pc.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: pc.withValues(alpha: .4)),
            ),
            child: Text(pill!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: pc, fontSize: 10.5, fontWeight: FontWeight.w800)),
          ),
        ),
      ],
    ]);
  }
}

/// A thin bar with its reading on the right.
class _Meter extends StatelessWidget {
  const _Meter({required this.value, required this.colours, required this.text, required this.textColour});
  final double value;
  final List<Color> colours;
  final String text;
  final Color textColour;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: SizedBox(
              height: 6,
              child: Stack(fit: StackFit.expand, children: [
                const ColoredBox(color: Color(0x141B1640)),
                FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: value.clamp(0, 1),
                  child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: colours))),
                ),
              ]),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(text, style: TextStyle(color: textColour, fontSize: 11.5, fontWeight: FontWeight.w800)),
      ]);
}

/// Label-over-value pairs, two to a row.
class _Facts extends StatelessWidget {
  const _Facts(this.facts);
  final List<(String, String, bool)> facts;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < facts.length; i += 2) {
      Widget cell((String, String, bool) f) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(f.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: _keyStyle),
            Text(f.$2,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: f.$3 ? _valStyle.copyWith(fontFamily: 'monospace', fontSize: 11.5) : _valStyle),
          ]);
      if (i > 0) rows.add(const SizedBox(height: 6));
      rows.add(Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: cell(facts[i])),
        const SizedBox(width: 12),
        Expanded(child: i + 1 < facts.length ? cell(facts[i + 1]) : const SizedBox()),
      ]));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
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
    final licensed = lic != null && lic!['licensed'] == true;
    final blocked = lic?['blocked'] == true;
    String v(String k) => '${lic?[k] ?? ''}'.trim();
    final days = look.days;
    final reading = look.forever
        ? 'No expiry'
        : days == null
            ? '—'
            : days < 0
                ? 'Ended'
                : '$days days left';
    final facts = <(String, String, bool)>[
      if (v('name').isNotEmpty) ('Licensed to', v('name'), false),
      ('Valid until', look.forever || !licensed ? 'Never ends' : (homeDay(lic?['expires_on']).isEmpty ? '—' : homeDay(lic?['expires_on'])), false),
      ('Type', !licensed ? 'Own copy' : (look.forever ? 'Lifetime' : 'Time-limited'), false),
      if (v('key_id').isNotEmpty) ('Key', v('key_id'), true),
      if (v('email').isNotEmpty) ('Email', v('email'), false),
    ];
    return _Glass(
      key: const ValueKey('widget-licence'),
      onTap: onTap,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _DetailHead(
          icon: Icons.verified_user_outlined,
          colours: const [Color(0xFFFFD35A), Color(0xFFD97706)],
          title: 'Licence',
          pill: loaded ? (blocked ? '! ${look.label}' : '✓ ${look.label}') : '…',
          pillColour: blocked ? const Color(0xFFC81E4A) : null,
        ),
        const SizedBox(height: 9),
        _Meter(
          value: look.ring,
          colours: const [Color(0xFFF5B301), Color(0xFFD97706)],
          text: reading,
          textColour: const Color(0xFFB45309),
        ),
        const SizedBox(height: 9),
        _Facts(facts),
        if (v('reason').isNotEmpty && blocked) ...[
          const SizedBox(height: 8),
          Text(v('reason'), style: _keyStyle.copyWith(color: const Color(0xFFC81E4A), fontSize: 11.5)),
        ],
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
            ? ''
            : platform[0].toUpperCase() + platform.substring(1);
    final ver = version.isNotEmpty ? version : v('app_version');
    final web = v('public_url').replaceFirst(RegExp(r'^https?://'), '').replaceFirst(RegExp(r'/$'), '');
    final disk = storage?['disk'] is Map ? storage!['disk'] as Map : null;
    final total = _n(disk?['total']) ?? 0, free = _n(disk?['free']) ?? 0;
    final moves = _n(host?['moves'])?.toInt() ?? 0;

    final facts = <(String, String, bool)>[
      if (os.isNotEmpty) ('System', os, false),
      if (ver.isNotEmpty) ('SafeNest', ver, false),
      if (web.isNotEmpty) ('Web address', web, false),
      if (v('local_ip').isNotEmpty) ('Home network', v('local_ip'), false),
      if (v('data_dir').isNotEmpty) ('Data folder', v('data_dir'), true),
      if (homeDay(h['first_seen']).isNotEmpty) ('Running since', homeDay(h['first_seen']), false),
      if (moves > 0) ('Computers used', '${moves + 1}', false),
    ];

    return _Glass(
      key: const ValueKey('widget-computer'),
      onTap: onTap,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _DetailHead(
          icon: Icons.desktop_windows_outlined,
          colours: const [Color(0xFF5FE0FF), Color(0xFF2A6BFF)],
          title: 'This computer',
          sub: v('hostname'),
          pill: !loaded ? '…' : (online ? '● Online' : '● Offline'),
          pillColour: online || !loaded ? null : const Color(0xFFC81E4A),
        ),
        if (total > 0) ...[
          const SizedBox(height: 9),
          _Meter(
            value: ((total - free) / total).toDouble(),
            colours: const [Color(0xFF38BDF8), Color(0xFF2A6BFF)],
            text: '${_bytes(free)} free',
            textColour: const Color(0xFF1D5FD6),
          ),
        ],
        if (facts.isNotEmpty) ...[
          const SizedBox(height: 9),
          _Facts(facts),
        ] else if (loaded) ...[
          const SizedBox(height: 8),
          const Text('Not available right now', style: _valStyle),
        ],
      ]),
    );
  }
}

class _StorageWidget extends StatelessWidget {
  const _StorageWidget({required this.split, required this.totals, required this.may, required this.loaded});
  final StorageSplit? split;
  final Map<String, dynamic>? totals;
  final bool Function(String) may;
  final bool loaded;

  static const _photos = Color(0xFF3B5BFD),
      _drive = Color(0xFF0EA371),
      _db = Color(0xFFE0245E),
      _faces = Color(0xFFF5A300),
      _other = Color(0xFFC07BFF);

  /// (permission key, totals key, label, money)
  static const _chips = <(String, String, String, bool)>[
    ('gallery', 'gallery', 'Photos', false),
    ('documents', 'documents', 'Documents', false),
    ('sheets', 'sheets', 'Sheets', false),
    ('expenses', 'expenses', 'Spent', true),
    ('loans', 'loans', 'Loans', false),
    ('cards', 'cards', 'Cards', false),
    ('insurance', 'insurance', 'Insurance', false),
    ('investments', 'investments', 'Investments', false),
    ('reminders', 'reminders', 'Reminders', false),
    ('todos', 'todo', 'To-dos', false),
    ('habits', 'habits', 'Habits', false),
    ('vault', 'vault', 'Vault', false),
  ];

  @override
  Widget build(BuildContext context) {
    final s = split;
    Widget row(Color c, String k, String n, num v) => Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Row(children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: 7),
            Expanded(
                child: Text(k,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _ink, fontSize: 12, fontWeight: FontWeight.w700))),
            if (n.isNotEmpty) Text(n, style: _keyStyle.copyWith(fontSize: 11)),
            SizedBox(
              width: 58,
              child: Text(_bytes(v),
                  textAlign: TextAlign.right,
                  style: const TextStyle(color: _ink, fontSize: 12, fontWeight: FontWeight.w800)),
            ),
          ]),
        );
    String files(int? f) => f == null ? '' : '${_count(f)} files';

    final t = totals;
    final chips = [
      if (t != null)
        for (final (perm, k, label, money) in _chips)
          if (may(perm) && _n(t[k]) != null)
            (money ? auroraMoney(_n(t[k])) : _count(_n(t[k])!.toInt()), label),
    ];

    final parts = s == null
        ? const <(num, Color)>[]
        : [(s.photos, _photos), (s.drive, _drive), (s.database ?? 0, _db), (s.avatars, _faces), (s.other, _other)];

    return _Glass(
      key: const ValueKey('widget-storage'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _DetailHead(
          icon: Icons.storage_rounded,
          colours: const [Color(0xFFC07BFF), Color(0xFF6D3FD6)],
          title: 'Storage',
          sub: s == null ? null : '${_bytes(s.used)} of ${_bytes(s.total)}',
          pill: s == null ? null : '${_bytes(s.free)} free',
        ),
        const SizedBox(height: 9),
        if (s == null)
          Text(loaded ? 'Not available right now' : '…', style: _valStyle)
        else ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: SizedBox(
              height: 6,
              child: ColoredBox(
                color: const Color(0x141B1640),
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (final (v, c) in parts)
                    if (v > 0) Expanded(flex: math.max(1, (v / s.total * 1000).round()), child: ColoredBox(color: c)),
                  if (s.free > 0) Expanded(flex: math.max(1, (s.free / s.total * 1000).round()), child: const SizedBox()),
                ]),
              ),
            ),
          ),
          const SizedBox(height: 4),
          row(_photos, 'Photos & videos', files(s.photoFiles), s.photos),
          row(_drive, 'Drive files', files(s.driveFiles), s.drive),
          if (s.database != null) row(_db, 'Records database', 'all modules', s.database!),
          if (s.avatars > 0) row(_faces, 'Profile pictures', files(s.avatarFiles), s.avatars),
          row(_other, 'Other on this drive', 'not SafeNest', s.other),
        ],
        if (chips.isNotEmpty) ...[
          const SizedBox(height: 10),
          LayoutBuilder(builder: (context, box) {
            const cols = 4, gap = 6.0;
            final w = (box.maxWidth - gap * (cols - 1)) / cols;
            return Wrap(spacing: gap, runSpacing: gap, children: [
              for (final (value, label) in chips)
                Container(
                  width: w,
                  padding: const EdgeInsets.fromLTRB(7, 5, 7, 5),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .7),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0x143C288C)),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(value, style: const TextStyle(color: _ink, fontSize: 13, fontWeight: FontWeight.w800)),
                    ),
                    Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _keyStyle.copyWith(fontSize: 10, fontWeight: FontWeight.w700)),
                  ]),
                ),
            ]);
          }),
        ],
      ]),
    );
  }
}
