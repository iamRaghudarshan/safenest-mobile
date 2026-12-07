/// "Your SafeNest" at the foot of Aurora Home (canvas L + N, 7 Dec 2026):
/// a licence ticket and a "This computer" card.
///
/// Fed by endpoints the server already has:
///   /api/licence/status  — state, days left, expiry, holder, key
///   /api/system/host     — computer name, system, web address, home IP, since
///   /api/system/status   — the running version
///   /api/system/storage  — the drive's free space
/// Memory, processor and uptime are drawn only when the host answer carries
/// them (mem_total/mem_used, cpu_count/cpu_percent, uptime_seconds) — today it
/// does not, so those simply do not appear.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../session.dart';

num? _n(Object? v) => v is num ? v : num.tryParse('${v ?? ''}');

String _bytes(num n) {
  if (n >= 1099511627776) return '${(n / 1099511627776).toStringAsFixed(1)} TB';
  if (n >= 1073741824) return '${(n / 1073741824).round()} GB';
  if (n >= 1048576) return '${(n / 1048576).round()} MB';
  return '${(n / 1024).round()} KB';
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "2027-07-09…" -> "9 Jul 2027"; anything else comes back unchanged.
String niceDate(Object? raw) {
  final s = '${raw ?? ''}';
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(s);
  if (m == null) return s.isEmpty ? '—' : s;
  return '${int.parse(m[3]!)} ${_months[int.parse(m[2]!) - 1]} ${m[1]}';
}

/// "up 3 days", "up 5 hours".
String uptimeText(num seconds) {
  final d = seconds ~/ 86400;
  if (d >= 1) return 'up $d day${d == 1 ? '' : 's'}';
  final h = seconds ~/ 3600;
  if (h >= 1) return 'up $h hour${h == 1 ? '' : 's'}';
  return 'just started';
}

/// How the licence card looks for a licence answer. Pure, so it is tested.
class LicenceLook {
  const LicenceLook(this.label, this.badge, this.colours, this.ring, {this.days, this.forever = false});
  final String label;
  final String badge;
  final List<Color> colours;
  final double ring;
  final int? days;
  final bool forever;

  static LicenceLook of(Map<String, dynamic>? lic) {
    // Not licensed = the owner's own installation; a customer copy without a
    // licence is stopped at sign-in and never reaches Home.
    final own = lic == null || lic['licensed'] != true;
    if (own) {
      return const LicenceLook('Your own copy', '∞ No expiry',
          [Color(0xFF5B21B6), Color(0xFF7C3AED), Color(0xFFC084FC)], 1, forever: true);
    }
    if (lic['perpetual'] == true) {
      return const LicenceLook('Lifetime', '✓ Verified',
          [Color(0xFF5B21B6), Color(0xFF7C3AED), Color(0xFFC084FC)], 1, forever: true);
    }
    final days = _n(lic['days_left'])?.toInt();
    final ring = days == null ? 0.0 : days.clamp(0, 365) / 365;
    switch ('${lic['state'] ?? ''}') {
      case 'ok':
        return LicenceLook('Active', '✓ Verified',
            const [Color(0xFFB45309), Color(0xFFF59E0B), Color(0xFFFCD34D)], ring, days: days);
      case 'expiring':
        return LicenceLook('Renew soon', 'Action needed',
            const [Color(0xFFC2410C), Color(0xFFF97316), Color(0xFFFDBA74)], ring, days: days);
      case 'grace':
        return LicenceLook('Grace period', 'Action needed',
            const [Color(0xFFC2410C), Color(0xFFF97316), Color(0xFFFDBA74)], ring, days: days);
      case 'suspended':
        return LicenceLook('Suspended', 'Not valid',
            const [Color(0xFF991B1B), Color(0xFFDC2626), Color(0xFFF87171)], 0, days: days);
      case 'revoked':
        return LicenceLook('Withdrawn', 'Not valid',
            const [Color(0xFF991B1B), Color(0xFFDC2626), Color(0xFFF87171)], 0, days: days);
      default:
        return LicenceLook('Expired', 'Not valid',
            const [Color(0xFF991B1B), Color(0xFFDC2626), Color(0xFFF87171)], 0, days: days);
    }
  }
}

class AuroraSystem extends StatefulWidget {
  const AuroraSystem({super.key, this.onOpenSettings, this.debug});
  final VoidCallback? onOpenSettings;

  /// Answers to draw instead of asking a server (previews and tests):
  /// {'licence': …, 'host': …, 'version': '3.10', 'storage': …}.
  final Map<String, dynamic>? debug;

  @override
  State<AuroraSystem> createState() => AuroraSystemState();
}

class AuroraSystemState extends State<AuroraSystem> {
  Map<String, dynamic>? _lic, _host, _sto;
  String _version = '';
  bool _done = false;

  @override
  void initState() {
    super.initState();
    final d = widget.debug;
    if (d != null) {
      Map<String, dynamic>? m(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;
      _lic = m(d['licence']);
      _host = m(d['host']);
      _sto = m(d['storage']);
      _version = '${d['version'] ?? ''}';
      _done = true;
    } else {
      reload();
    }
  }

  /// Home's pull-to-refresh calls this too.
  Future<void> reload() async {
    if (widget.debug != null) return;
    Session session;
    try {
      session = context.read<Session>();
    } catch (_) {
      if (mounted) setState(() => _done = true);
      return;
    }
    Future<Map<String, dynamic>?> one(String path) async {
      try {
        final r = await session.api.get(path);
        return r is Map ? Map<String, dynamic>.from(r) : null;
      } catch (_) {
        return null; // that card says "not available"; the other carries on
      }
    }

    final r = await Future.wait([
      one('/api/licence/status'),
      one('/api/system/host'),
      one('/api/system/status'),
      one('/api/system/storage'),
    ]);
    if (!mounted) return;
    setState(() {
      _lic = r[0];
      _host = r[1];
      _version = '${r[2]?['version'] ?? ''}';
      _sto = r[3];
      _done = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_done) {
      return Column(children: [
        for (final h in [170.0, 260.0]) ...[
          Container(
            height: h,
            decoration: BoxDecoration(color: const Color(0x147C3AED), borderRadius: BorderRadius.circular(24)),
          ),
          const SizedBox(height: 12),
        ],
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _LicenceTicket(lic: _lic, onTap: widget.onOpenSettings),
      const SizedBox(height: 12),
      _ComputerCard(host: _host, version: _version, storage: _sto, onTap: widget.onOpenSettings),
    ]);
  }
}

// ------------------------------------------------------------------ licence

class _LicenceTicket extends StatelessWidget {
  const _LicenceTicket({required this.lic, this.onTap});
  final Map<String, dynamic>? lic;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final look = LicenceLook.of(lic);
    final licensed = lic != null && lic!['licensed'] == true;
    final name = licensed ? '${lic!['name'] ?? ''}'.trim() : '';
    final key = licensed ? '${lic!['key_id'] ?? ''}'.trim() : '';
    final days = look.days;
    final page = Theme.of(context).scaffoldBackgroundColor;

    Widget fact(String k, String v, {bool mono = false}) => Expanded(
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: .2), borderRadius: BorderRadius.circular(13)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(k, style: const TextStyle(color: Color(0xE6FFFFFF), fontSize: 10.5, fontWeight: FontWeight.w700)),
              const SizedBox(height: 1),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(v.isEmpty ? '—' : v,
                    maxLines: 1,
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        fontFamily: mono ? 'monospace' : null)),
              ),
            ]),
          ),
        );

    return DecoratedBox(
      key: const ValueKey('aurora-licence'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: look.colours),
        boxShadow: [BoxShadow(color: look.colours.first.withValues(alpha: .28), blurRadius: 20, offset: const Offset(0, 9))],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Stack(children: [
              Positioned(
                right: -40,
                top: -40,
                child: Container(
                  width: 160,
                  height: 160,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(colors: [Color(0x59FFFFFF), Color(0x00FFFFFF)]),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    SizedBox(
                      width: 84,
                      height: 84,
                      child: CustomPaint(
                        painter: _Ring(look.ring),
                        child: Center(
                          child: look.forever
                              ? const Text('∞',
                                  style: TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800))
                              : Column(mainAxisSize: MainAxisSize.min, children: [
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(days == null ? '—' : '${math.max(0, days)}',
                                        style: const TextStyle(
                                            color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800, height: 1)),
                                  ),
                                  const Text('days left',
                                      style: TextStyle(color: Color(0xE6FFFFFF), fontSize: 10, fontWeight: FontWeight.w700)),
                                ]),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('LICENCE',
                            style: TextStyle(
                                color: Color(0xE6FFFFFF), fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .9)),
                        const SizedBox(height: 3),
                        Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                          Text(look.label,
                              style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(99)),
                            child: Text(look.badge,
                                style: TextStyle(color: look.colours.first, fontSize: 11, fontWeight: FontWeight.w800)),
                          ),
                        ]),
                        const SizedBox(height: 4),
                        Text(
                          name.isNotEmpty ? 'Licensed to $name' : (licensed ? 'Licensed copy' : 'Runs on your own computer'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Color(0xF2FFFFFF), fontSize: 12.5, fontWeight: FontWeight.w700),
                        ),
                      ]),
                    ),
                  ]),
                  // the ticket's tear line, with a notch cut at each end
                  SizedBox(
                    height: 30,
                    child: Stack(clipBehavior: Clip.none, children: [
                      Positioned.fill(child: CustomPaint(painter: _Dashes())),
                      Positioned(left: -25, top: 6, child: _Notch(page)),
                      Positioned(right: -25, top: 6, child: _Notch(page)),
                    ]),
                  ),
                  Row(children: [
                    fact(days != null && days < 0 ? 'Ended on' : 'Valid until',
                        look.forever ? 'Never ends' : niceDate(lic?['expires_on'])),
                    const SizedBox(width: 8),
                    fact('Type', !licensed ? 'Owner' : (look.forever ? 'Lifetime' : 'Time-limited')),
                    const SizedBox(width: 8),
                    fact('Key', key, mono: true),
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

class _Notch extends StatelessWidget {
  const _Notch(this.colour);
  final Color colour;
  @override
  Widget build(BuildContext context) =>
      Container(width: 18, height: 18, decoration: BoxDecoration(color: colour, shape: BoxShape.circle));
}

class _Dashes extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = const Color(0x73FFFFFF)
      ..strokeWidth = 2;
    final y = size.height / 2;
    for (double x = 4; x < size.width - 4; x += 10) {
      canvas.drawLine(Offset(x, y), Offset(math.min(x + 5, size.width - 4), y), p);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _Ring extends CustomPainter {
  _Ring(this.share);
  final double share;
  @override
  void paint(Canvas canvas, Size size) {
    const w = 9.0;
    final r = Rect.fromLTWH(w / 2, w / 2, size.width - w, size.height - w);
    final track = Paint()
      ..color = const Color(0x47FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w;
    canvas.drawArc(r, 0, math.pi * 2, false, track);
    if (share > 0) {
      canvas.drawArc(
          r,
          -math.pi / 2,
          math.pi * 2 * share.clamp(0, 1),
          false,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = w);
    }
  }

  @override
  bool shouldRepaint(covariant _Ring old) => old.share != share;
}

// ------------------------------------------------------------------ computer

class _ComputerCard extends StatelessWidget {
  const _ComputerCard({required this.host, required this.version, required this.storage, this.onTap});
  final Map<String, dynamic>? host;
  final String version;
  final Map<String, dynamic>? storage;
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
    final online = host != null;
    final up = _n(h['uptime_seconds']);

    // Gauges: the drive always (when known); memory and processor only if the
    // computer reports them.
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
      gauges.add(('Processor', '${cpu.round()}%${cores != null ? ' · ${cores.toInt()} cores' : ''}',
          (cpu / 100).clamp(0, 1).toDouble(), const Color(0xFF34D399)));
    }

    final facts = <(String, String, Color?)>[
      ('System', os, null),
      ('SafeNest', ver.isEmpty ? '' : 'Version $ver', null),
      ('Web address', web, const Color(0xFF93C5FD)),
      ('Home network', v('local_ip'), null),
      ('Running here since', v('first_seen').isEmpty ? '' : niceDate(v('first_seen')), null),
    ].where((f) => f.$2.isNotEmpty).toList();

    return DecoratedBox(
      key: const ValueKey('aurora-computer'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0F172A), Color(0xFF1E1B4B), Color(0xFF4338CA)],
        ),
        boxShadow: const [BoxShadow(color: Color(0x4D4338CA), blurRadius: 20, offset: Offset(0, 9))],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Stack(children: [
              Positioned(
                left: -60,
                bottom: -70,
                child: Container(
                  width: 200,
                  height: 200,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(colors: [Color(0x5938BDF8), Color(0x0038BDF8)]),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    const _Laptop(),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('THIS COMPUTER',
                            style: TextStyle(
                                color: Color(0xBFFFFFFF), fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .9)),
                        const SizedBox(height: 2),
                        Text(v('hostname').isEmpty ? 'Not known' : v('hostname'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 3),
                        Row(children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: online ? const Color(0xFF4ADE80) : const Color(0xFFF87171),
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                    color: online ? const Color(0xFF4ADE80) : const Color(0xFFF87171), blurRadius: 8),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              online ? 'Online${up != null ? ' · ${uptimeText(up)}' : ''}' : 'Not reachable',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: online ? const Color(0xFFBBF7D0) : const Color(0xFFFECACA),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700),
                            ),
                          ),
                        ]),
                      ]),
                    ),
                  ]),
                  if (gauges.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Row(children: [
                      for (var i = 0; i < gauges.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        Expanded(child: _Gauge(gauges[i])),
                      ],
                    ]),
                  ],
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                    decoration:
                        BoxDecoration(color: Colors.white.withValues(alpha: .06), borderRadius: BorderRadius.circular(16)),
                    child: facts.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Text('Details appear once the computer answers.',
                                style: TextStyle(color: Color(0xBFFFFFFF), fontSize: 12.5)),
                          )
                        : Column(children: [
                            for (var i = 0; i < facts.length; i++)
                              Container(
                                padding: const EdgeInsets.symmetric(vertical: 9),
                                decoration: BoxDecoration(
                                  border: i == facts.length - 1
                                      ? null
                                      : const Border(bottom: BorderSide(color: Color(0x14FFFFFF))),
                                ),
                                child: Row(children: [
                                  Flexible(
                                    child: Text(facts[i].$1,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(color: Color(0xB3FFFFFF), fontSize: 12.5)),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(facts[i].$2,
                                        textAlign: TextAlign.right,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            color: facts[i].$3 ?? Colors.white,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w800)),
                                  ),
                                ]),
                              ),
                          ]),
                  ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Gauge extends StatelessWidget {
  const _Gauge(this.g);
  final (String, String, double, Color) g;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(10, 9, 10, 10),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: .08), borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(g.$1, style: const TextStyle(color: Color(0xBFFFFFFF), fontSize: 10.5, fontWeight: FontWeight.w700)),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(g.$2, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: g.$3,
              minHeight: 5,
              backgroundColor: Colors.white.withValues(alpha: .15),
              color: g.$4,
            ),
          ),
        ]),
      );
}

/// A small laptop: a gradient screen in a light bezel on a base.
class _Laptop extends StatelessWidget {
  const _Laptop();

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 78,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            height: 50,
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(8), bottom: Radius.circular(2)),
              border: Border.all(color: const Color(0xFFCBD5E1), width: 3),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF38BDF8), Color(0xFF818CF8), Color(0xFFF472B6)],
              ),
            ),
            alignment: Alignment.center,
            child: const Icon(Icons.shield_rounded, color: Colors.white, size: 20),
          ),
          Transform.scale(
            scaleX: 1.16,
            child: Container(
              height: 6,
              decoration: const BoxDecoration(
                color: Color(0xFFCBD5E1),
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(8)),
              ),
            ),
          ),
        ]),
      );
}
