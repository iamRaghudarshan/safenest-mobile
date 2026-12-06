/// "Your SafeNest" — the bottom section of Home: the licence, how much room is
/// left, and which computer the app runs on. The same three cards the web
/// dashboard shows (YourSafeNest.tsx), each in its own colour.
///
/// Fed only by endpoints the server already has:
///   /api/licence/status  — state, expiry, holder
///   /api/system/storage  — media, files, database and the drive (admins see the drive)
///   /api/system/host     — computer name, system, web address
///   /api/system/status   — the running version
/// Each request may fail on its own; a card with no answer shows a quiet line
/// rather than taking the rest of Home with it.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../session.dart';

class YourSafeNest extends StatefulWidget {
  const YourSafeNest({super.key, this.onOpenSettings});

  /// Opens Profile, where the licence and system details live.
  final VoidCallback? onOpenSettings;

  @override
  State<YourSafeNest> createState() => YourSafeNestState();
}

class YourSafeNestState extends State<YourSafeNest> {
  Map<String, dynamic>? _lic;
  Map<String, dynamic>? _sto;
  Map<String, dynamic>? _host;
  String _version = '';
  bool _licDone = false, _stoDone = false, _hostDone = false;

  @override
  void initState() {
    super.initState();
    reload();
  }

  /// Called by Home's pull-to-refresh as well as on first show.
  Future<void> reload() async {
    final api = context.read<Session>().api;
    Future<Map<String, dynamic>?> one(String path) async {
      try {
        final r = await api.get(path);
        return r is Map ? Map<String, dynamic>.from(r) : null;
      } catch (_) {
        return null; // this card says "not available"; the others carry on
      }
    }

    final results = await Future.wait([
      one('/api/licence/status'),
      one('/api/system/storage'),
      one('/api/system/host'),
      one('/api/system/status'),
    ]);
    if (!mounted) return;
    setState(() {
      _lic = results[0];
      _sto = results[1];
      _host = results[2];
      _version = '${results[3]?['version'] ?? ''}';
      _licDone = _stoDone = _hostDone = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final admin = '${context.read<Session>().user?['role'] ?? ''}' == 'admin';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _LicenceCard(done: _licDone, lic: _lic, onOpen: widget.onOpenSettings),
      const SizedBox(height: 12),
      _StorageCard(done: _stoDone, sto: _sto, admin: admin),
      const SizedBox(height: 12),
      _HostCard(
          done: _hostDone,
          host: _host,
          version: _version,
          onOpen: widget.onOpenSettings),
    ]);
  }
}

// ------------------------------------------------------------------ helpers

String _bytes(num n) {
  if (n >= 1073741824) return '${(n / 1073741824).toStringAsFixed(1)} GB';
  if (n >= 1048576) return '${(n / 1048576).toStringAsFixed(1)} MB';
  if (n >= 1024) return '${(n / 1024).round()} KB';
  return '${n.round()} B';
}

String _count(num n) {
  final s = n.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// "2027-10-15" -> "15 Oct 2027"; anything else comes back unchanged.
String _niceDate(Object? raw) {
  final s = '${raw ?? ''}';
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(s);
  if (m == null) return s.isEmpty ? '—' : s;
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug',
      'Sep', 'Oct', 'Nov', 'Dec'];
  return '${int.parse(m[3]!)} ${months[int.parse(m[2]!) - 1]} ${m[1]}';
}

num _n(Object? v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0;

class _Card extends StatelessWidget {
  const _Card({required this.child, this.gradient, this.colour, this.border});
  final Widget child;
  final List<Color>? gradient;
  final Color? colour;
  final Color? border;

  @override
  Widget build(BuildContext context) => Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: colour,
          gradient: gradient == null
              ? null
              : LinearGradient(
                  colors: gradient!,
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight),
          borderRadius: BorderRadius.circular(18),
          border: border == null ? null : Border.all(color: border!),
          boxShadow: gradient == null
              ? null
              : [
                  BoxShadow(
                      color: gradient!.first.withValues(alpha: .28),
                      blurRadius: 18,
                      offset: const Offset(0, 8))
                ],
        ),
        child: Stack(children: [
          if (gradient != null)
            Positioned(
              right: -36,
              top: -36,
              child: Container(
                width: 120,
                height: 120,
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: .12)),
              ),
            ),
          Padding(padding: const EdgeInsets.all(14), child: child),
        ]),
      );
}

class _Skeleton extends StatelessWidget {
  const _Skeleton();
  @override
  Widget build(BuildContext context) => Container(
        height: 150,
        decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(18)),
      );
}

/// A ring drawn as slices; each entry is a share (0..1) and its colour.
class _RingPainter extends CustomPainter {
  _RingPainter(this.slices, this.track, this.stroke);
  final List<(double, Color)> slices;
  final Color track;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = rect.deflate(stroke / 2);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawArc(r, 0, math.pi * 2, false, p..color = track);
    var start = -math.pi / 2;
    for (final (share, colour) in slices) {
      if (share <= 0) continue;
      final sweep = math.pi * 2 * share.clamp(0, 1);
      canvas.drawArc(r, start, sweep, false, p..color = colour);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.slices != slices || old.track != track;
}

class _Ring extends StatelessWidget {
  const _Ring(
      {required this.size,
      required this.slices,
      required this.track,
      required this.child,
      this.stroke = 9});
  final double size;
  final List<(double, Color)> slices;
  final Color track;
  final Widget child;
  final double stroke;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _RingPainter(slices, track, stroke),
          child: Center(child: child),
        ),
      );
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, {required this.bg, required this.fg});
  final String text;
  final Color bg, fg;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration:
            BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
        child: Text(text,
            style: TextStyle(
                fontSize: 11.5, fontWeight: FontWeight.w700, color: fg)),
      );
}

class _Foot extends StatelessWidget {
  const _Foot({required this.text, this.action, this.onTap});
  final String text;
  final String? action;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.only(top: 10),
        decoration: BoxDecoration(
            border: Border(
                top: BorderSide(color: Colors.white.withValues(alpha: .25)))),
        child: Row(children: [
          Expanded(
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12, color: Colors.white.withValues(alpha: .9))),
          ),
          if (action != null && onTap != null)
            InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .18),
                    borderRadius: BorderRadius.circular(8)),
                child: Text(action!,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700)),
              ),
            ),
        ]),
      );
}

class _Head extends StatelessWidget {
  const _Head(
      {required this.icon,
      required this.kicker,
      required this.title,
      this.trailing});
  final IconData icon;
  final String kicker, title;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Row(children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: .2),
              borderRadius: BorderRadius.circular(10)),
          child: Icon(icon, color: Colors.white, size: 20),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(kicker.toUpperCase(),
                style: TextStyle(
                    fontSize: 10.5,
                    letterSpacing: .6,
                    color: Colors.white.withValues(alpha: .85))),
            Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white)),
          ]),
        ),
        ?trailing,
      ]);
}

// ------------------------------------------------------------------ licence

class _LicenceCard extends StatelessWidget {
  const _LicenceCard({required this.done, required this.lic, this.onOpen});
  final bool done;
  final Map<String, dynamic>? lic;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    if (!done) return const _Skeleton();
    // Not licensed means this is the owner's own installation: a customer copy
    // without a licence is stopped at sign-in and never reaches Home.
    final own = lic == null || lic!['licensed'] != true;
    final perpetual = !own && lic!['perpetual'] == true;
    final state = own ? 'own' : '${lic!['state'] ?? ''}';
    final days = own ? null : (lic!['days_left'] as num?)?.toInt();

    final (List<Color> g, String label, String badge) = own || perpetual
        ? (const [Color(0xFF5B21B6), Color(0xFF7C3AED), Color(0xFFA78BFA)],
            own ? 'Your own copy' : 'Lifetime licence', 'No expiry')
        : state == 'ok'
            ? (const [Color(0xFF047857), Color(0xFF059669), Color(0xFF34D399)],
                'Active', 'Valid')
            : state == 'expiring' || state == 'grace'
                ? (const [Color(0xFFB45309), Color(0xFFD97706), Color(0xFFFBBF24)],
                    state == 'grace' ? 'In grace period' : 'Renew soon',
                    'Action needed')
                : (const [Color(0xFF991B1B), Color(0xFFDC2626), Color(0xFFF87171)],
                    state == 'suspended'
                        ? 'Suspended'
                        : state == 'revoked'
                            ? 'Withdrawn'
                            : 'Expired',
                    'Not valid');
    final share = own || perpetual
        ? 1.0
        : days == null
            ? 0.0
            : (days.clamp(0, 365) / 365);

    return _Card(
      gradient: g,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _Head(
          icon: Icons.verified_user_outlined,
          kicker: 'Licence',
          title: label,
          trailing: _Pill(badge, bg: Colors.white, fg: g.first),
        ),
        const SizedBox(height: 12),
        Row(children: [
          _Ring(
            size: 64,
            stroke: 7,
            slices: [(share, Colors.white)],
            track: Colors.white.withValues(alpha: .25),
            child: own || perpetual
                ? const Text('∞',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w800))
                : Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(days == null ? '—' : '${math.max(0, days)}',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            height: 1)),
                    Text('days',
                        style: TextStyle(
                            color: Colors.white.withValues(alpha: .9),
                            fontSize: 9.5)),
                  ]),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                  own
                      ? 'Runs on this computer'
                      : perpetual
                          ? 'Valid'
                          : (days != null && days < 0
                              ? 'Expired on'
                              : 'Valid until'),
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: .88), fontSize: 12.5)),
              Text(
                  own
                      ? 'Never expires'
                      : perpetual
                          ? 'For ever'
                          : _niceDate(lic!['expires_on']),
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w800)),
              if (!own && '${lic!['name'] ?? ''}'.isNotEmpty)
                Text('Licensed to ${lic!['name']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: Colors.white.withValues(alpha: .88),
                        fontSize: 12.5)),
            ]),
          ),
        ]),
        _Foot(
          text: !own && '${lic!['key_id'] ?? ''}'.isNotEmpty
              ? 'Key ${lic!['key_id']}'
              : 'Licence and renewals',
          action: 'Details ›',
          onTap: onOpen,
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ storage

class _StorageCard extends StatelessWidget {
  const _StorageCard({required this.done, required this.sto, required this.admin});
  final bool done;
  final Map<String, dynamic>? sto;
  final bool admin;

  static const _media = Color(0xFF2563EB);
  static const _files = Color(0xFF16A34A);
  static const _records = Color(0xFF7C3AED);
  static const _other = Color(0xFF94A3B8);
  static const _free = Color(0xFFE2E8F0);

  @override
  Widget build(BuildContext context) {
    if (!done) return const _Skeleton();
    if (sto == null) {
      return const _Card(
          colour: Colors.white,
          border: Color(0xFFE0E7FF),
          child: Text('Storage details are not available right now.',
              style: TextStyle(color: Color(0xFF64748B))));
    }
    final use = Map<String, dynamic>.from(
        ((admin ? sto!['server'] : null) ?? sto!['mine'] ?? const {}) as Map);
    final modules = Map<String, dynamic>.from((use['modules'] ?? const {}) as Map);
    num part(String k, String f) =>
        _n((modules[k] is Map ? modules[k] as Map : const {})[f]);
    final media = part('gallery', 'bytes'), files = part('documents', 'bytes');
    final mediaN = part('gallery', 'files'), filesN = part('documents', 'files');
    final db = admin ? _n(sto!['database']) : 0;
    final disk = sto!['disk'] is Map ? sto!['disk'] as Map : null;
    final total = _n(disk?['total']), free = _n(disk?['free']);
    final app = _n(use['bytes']) + db;
    final other = total > 0 ? math.max<num>(0, total - free - app) : 0;
    final whole = total > 0 ? total : (app > 0 ? app : 1);
    final usedPct = total > 0 ? ((total - free) / total * 100).round() : 0;
    final avg = mediaN > 0 ? media / mediaN : 4 * 1048576;
    final room = free > 0 ? (free / avg).floor() : 0;
    final (String? health, Color hBg, Color hFg) = total <= 0
        ? (null, Colors.transparent, Colors.transparent)
        : usedPct >= 90
            ? ('Almost full', const Color(0xFFFEE2E2), const Color(0xFFB91C1C))
            : usedPct >= 75
                ? ('Getting full', const Color(0xFFFEF3C7), const Color(0xFFB45309))
                : ('Plenty of room', const Color(0xFFDCFCE7), const Color(0xFF15803D));

    Widget row(Color c, String name, String size, [String? meta]) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(children: [
            Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                    color: c,
                    borderRadius: BorderRadius.circular(3),
                    border: c == _free
                        ? Border.all(color: const Color(0xFFCBD5E1))
                        : null)),
            const SizedBox(width: 8),
            Expanded(child: Text(name, style: const TextStyle(fontSize: 13.5))),
            if (meta != null)
              Text(meta,
                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B))),
            const SizedBox(width: 10),
            Text(size,
                style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: c == _free ? const Color(0xFF15803D) : null)),
          ]),
        );

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE0E7FF)),
        gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFEEF2FF), Colors.white],
            stops: [0, .45]),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          _Ring(
            size: 92,
            stroke: 11,
            track: _free,
            slices: [
              (media / whole, _media),
              (files / whole, _files),
              (db / whole, _records),
              (other / whole, _other),
            ],
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(total > 0 ? _bytes(free) : _bytes(app),
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w800, height: 1)),
              Text(total > 0 ? 'available' : 'in use',
                  style: const TextStyle(fontSize: 10, color: Color(0xFF64748B))),
            ]),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Storage',
                  style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
              Text(
                  total > 0
                      ? '${_bytes(free)} available of ${_bytes(total)} · $usedPct% used'
                      : admin
                          ? 'This computer'
                          : 'What you are storing',
                  style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
              if (health != null) ...[
                const SizedBox(height: 6),
                _Pill(health, bg: hBg, fg: hFg),
              ],
            ]),
          ),
        ]),
        const SizedBox(height: 10),
        row(_media, 'Media', _bytes(media), '${_count(mediaN)} items'),
        row(_files, 'Files', _bytes(files), '${_count(filesN)} files'),
        if (db > 0) row(_records, 'Records', _bytes(db), 'database'),
        if (total > 0) row(_other, 'Other on this drive', _bytes(other)),
        if (total > 0) row(_free, 'Available', _bytes(free)),
        if (room > 0)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
                'Room for about ${_count(room)} more photos at your usual size.',
                style: const TextStyle(fontSize: 12, color: Color(0xFF475569))),
          ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ computer

class _HostCard extends StatelessWidget {
  const _HostCard(
      {required this.done, required this.host, required this.version, this.onOpen});
  final bool done;
  final Map<String, dynamic>? host;
  final String version;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    if (!done) return const _Skeleton();
    final h = host?['current'] is Map
        ? Map<String, dynamic>.from(host!['current'] as Map)
        : const <String, dynamic>{};
    String v(String k) => '${h[k] ?? ''}';
    final platform = v('platform');
    final os = v('os_name').isNotEmpty
        ? v('os_name')
        : platform.isEmpty
            ? '—'
            : platform[0].toUpperCase() + platform.substring(1);
    final ver = version.isNotEmpty ? version : v('app_version');
    final web = v('public_url')
        .replaceFirst(RegExp(r'^https?://'), '')
        .replaceFirst(RegExp(r'/$'), '');
    final since = v('first_seen').isEmpty ? null : _niceDate(v('first_seen'));

    Widget tile(String k, String val) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: .1),
              borderRadius: BorderRadius.circular(11)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(k,
                style: TextStyle(
                    fontSize: 10.5, color: Colors.white.withValues(alpha: .75))),
            Text(val.isEmpty ? '—' : val,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white)),
          ]),
        );

    return _Card(
      gradient: const [Color(0xFF1E1B4B), Color(0xFF312E81), Color(0xFF4338CA)],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _Head(
          icon: Icons.computer_outlined,
          kicker: 'This computer',
          title: v('hostname').isEmpty ? 'Not known' : v('hostname'),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                    color: Color(0xFF4ADE80), shape: BoxShape.circle)),
            const SizedBox(width: 5),
            const Text('Online',
                style: TextStyle(
                    color: Color(0xFFBBF7D0),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700)),
          ]),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: tile('System', os)),
          const SizedBox(width: 8),
          Expanded(child: tile('SafeNest', ver.isEmpty ? '' : 'Version $ver')),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: tile('Web address', web)),
          const SizedBox(width: 8),
          Expanded(child: tile('On home network', v('local_ip'))),
        ]),
        _Foot(
          text: since != null
              ? 'Running here since $since'
              : 'Running on your own computer',
          action: 'Settings ›',
          onTap: onOpen,
        ),
      ]),
    );
  }
}
