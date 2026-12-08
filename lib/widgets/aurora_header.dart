/// The top of Home, as picked on the "SafeNest phone dashboard options" canvas
/// (K / K2, 7 Dec 2026): an aurora gradient that runs under the status bar, a
/// greeting, two status chips and a frosted card saying how much room is left.
///
/// It asks the server for one thing of its own, /api/system/storage, which is
/// also what decides the "Computer online" chip: if that answered, the
/// computer is there.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../session.dart';

class AuroraHeader extends StatefulWidget {
  const AuroraHeader({
    super.key,
    required this.name,
    this.lastRun,
    this.onSearch,
    this.onProfile,
    this.debugStorage,
  });

  final String name;

  /// When the phone's backup last finished.
  final DateTime? lastRun;
  final VoidCallback? onSearch;
  final VoidCallback? onProfile;

  /// For tests: a storage answer without a server.
  final Map<String, dynamic>? debugStorage;

  @override
  State<AuroraHeader> createState() => AuroraHeaderState();
}

/// Colours of the aurora, top-left to bottom-right.
const kAurora = [Color(0xFF1E1B4B), Color(0xFF5B21B6), Color(0xFFC026D3), Color(0xFFF43F5E)];

class AuroraHeaderState extends State<AuroraHeader> {
  Map<String, dynamic>? _sto;
  bool? _online;

  @override
  void initState() {
    super.initState();
    if (widget.debugStorage != null) {
      _sto = widget.debugStorage;
      _online = true;
    } else {
      reload();
    }
  }

  Future<void> reload() async {
    Session? s;
    try {
      s = context.read<Session>();
    } catch (_) {
      return; // preview / test with no session
    }
    try {
      final r = await s.api.get('/api/system/storage');
      if (!mounted) return;
      setState(() {
        _sto = r is Map ? Map<String, dynamic>.from(r) : null;
        _online = true;
      });
    } catch (e) {
      debugPrint('[home] storage: $e');
      if (mounted) setState(() => _online = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final hour = DateTime.now().hour;
    final greet = hour < 12 ? 'Good morning' : (hour < 17 ? 'Good afternoon' : 'Good evening');
    final first = widget.name.trim().split(RegExp(r'\s+')).first;
    final initial = first.isEmpty ? 'S' : first.characters.first.toUpperCase();
    // The person's own photo, as the Profile screen shows it. The header drew
    // only the initial, so an uploaded picture never reached the dashboard.
    // Read without failing when there is no Session (previews and tests).
    var photo = '';
    try {
      final s = context.watch<Session>();
      final raw = '${s.user?['avatar_url'] ?? ''}';
      if (raw.isNotEmpty) photo = raw.startsWith('http') ? raw : '${s.baseUrl ?? ''}$raw';
    } catch (_) {}
    final letter = Text(initial,
        style: const TextStyle(color: Color(0xFF4C1D95), fontWeight: FontWeight.w800, fontSize: 16));

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
      child: Container(
        key: const ValueKey('aurora-header'),
        clipBehavior: Clip.hardEdge,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: kAurora,
            stops: [0, .42, .75, 1],
          ),
        ),
        child: Stack(children: [
          // Two soft glows, blue and amber.
          Positioned(left: -100, top: 90, child: _glow(250, const Color(0xFF38BDF8), .5)),
          Positioned(right: -80, top: -60, child: _glow(230, const Color(0xFFFBBF24), .45)),
          Padding(
            // Room at the bottom: the light sheet below overlaps it.
            padding: EdgeInsets.fromLTRB(18, top + 12, 18, 40),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Semantics(
                  button: true,
                  label: 'Profile',
                  child: GestureDetector(
                    onTap: widget.onProfile,
                    child: Container(
                      key: const ValueKey('aurora-avatar'),
                      width: 42,
                      height: 42,
                      alignment: Alignment.center,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const LinearGradient(colors: [Color(0xFFFDE68A), Color(0xFFF472B6)]),
                        border: Border.all(color: Colors.white.withValues(alpha: .75), width: 2),
                      ),
                      child: photo.isEmpty
                          ? letter
                          : Image.network(photo,
                              width: 42,
                              height: 42,
                              fit: BoxFit.cover,
                              cacheWidth: 126,
                              // Computer unreachable: the letter, not a hole.
                              errorBuilder: (_, _, _) => letter,
                              loadingBuilder: (_, child, p) => p == null ? child : letter),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(greet, style: TextStyle(color: Colors.white.withValues(alpha: .85), fontSize: 12.5)),
                    Text(first.isEmpty ? 'Welcome home' : 'Hi, $first',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800, letterSpacing: -.2)),
                  ]),
                ),
                _GlassButton(
                    key: const ValueKey('bold-search'),
                    icon: Icons.search_rounded,
                    label: 'Search',
                    onTap: widget.onSearch),
              ]),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 6, children: [
                if (_online != null)
                  _Chip(
                    lead: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _online! ? const Color(0xFF4ADE80) : const Color(0xFFFBBF24),
                        boxShadow: [BoxShadow(color: _online! ? const Color(0xFF4ADE80) : const Color(0xFFFBBF24), blurRadius: 6)],
                      ),
                    ),
                    text: _online! ? 'Computer online' : 'Computer not reachable',
                  ),
                if (widget.lastRun != null)
                  _Chip(
                    lead: const Icon(Icons.check_rounded, size: 13, color: Colors.white),
                    text: 'Backed up ${backupAgo(widget.lastRun!, DateTime.now())}',
                  ),
              ]),
              const SizedBox(height: 12),
              _StorageGlass(sto: _sto, known: _online != null),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _glow(double size, Color c, double a) => IgnorePointer(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(colors: [c.withValues(alpha: a), c.withValues(alpha: 0)]),
          ),
        ),
      );
}

/// "just now", "5 min ago", "3 h ago", "2 days ago".
String backupAgo(DateTime at, DateTime now) {
  final d = now.difference(at);
  if (d.isNegative || d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return d.inDays == 1 ? 'yesterday' : '${d.inDays} days ago';
}

String _gb(num bytes) {
  final g = bytes / 1073741824;
  if (g >= 100) return '${g.round()} GB';
  if (g >= 1) return '${g.toStringAsFixed(1)} GB';
  return '${(bytes / 1048576).round()} MB';
}

num _n(Object? v) => v is num ? v : (num.tryParse('${v ?? ''}') ?? 0);

class _StorageGlass extends StatelessWidget {
  const _StorageGlass({required this.sto, required this.known});
  final Map<String, dynamic>? sto;
  final bool known;

  static const _photos = Color(0xFF38BDF8), _files = Color(0xFF34D399), _other = Color(0xFFFBBF24);

  @override
  Widget build(BuildContext context) {
    final s = sto;
    final admin = (() {
      try {
        return '${context.read<Session>().user?['role'] ?? ''}' == 'admin';
      } catch (_) {
        return false;
      }
    })();
    final use = s == null
        ? const <String, dynamic>{}
        : Map<String, dynamic>.from(((admin ? s['server'] : null) ?? s['mine'] ?? const {}) as Map);
    final mods = Map<String, dynamic>.from((use['modules'] ?? const {}) as Map);
    num part(String k) => _n((mods[k] is Map ? mods[k] as Map : const {})['bytes']);
    final disk = s?['disk'] is Map ? s!['disk'] as Map : null;
    final total = _n(disk?['total']), free = _n(disk?['free']);
    final photos = part('gallery'), files = part('documents');
    final other = total > 0 ? math.max<num>(0, total - free - photos - files) : 0;
    final freePct = total > 0 ? (free / total * 100).round() : null;

    final shares = total > 0
        ? [(photos / total).toDouble(), (files / total).toDouble(), (other / total).toDouble()]
        : const [0.0, 0.0, 0.0];

    return Container(
      key: const ValueKey('aurora-storage'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .14),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white.withValues(alpha: .3)),
      ),
      child: Row(children: [
        SizedBox(
          width: 70,
          height: 70,
          child: CustomPaint(
            painter: _RingPainter(shares, const [_photos, _files, _other]),
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(freePct == null ? '—' : '$freePct%',
                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800, height: 1.1)),
                Text('free', style: TextStyle(color: Colors.white.withValues(alpha: .8), fontSize: 9.5)),
              ]),
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: total > 0 ? _gb(free) : (known ? 'Storage' : '…'),
                    style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800)),
                if (total > 0)
                  TextSpan(
                      text: '  available',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white.withValues(alpha: .9))),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, height: 1.1),
            ),
            const SizedBox(height: 7),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: SizedBox(
                height: 6,
                child: Row(children: [
                  for (final (i, c) in const [_photos, _files, _other].indexed)
                    if (shares[i] > 0) Expanded(flex: math.max(1, (shares[i] * 1000).round()), child: ColoredBox(color: c)),
                  Expanded(
                    flex: math.max(1, ((1 - shares.fold<double>(0, (a, b) => a + b)) * 1000).round()),
                    child: ColoredBox(color: Colors.white.withValues(alpha: .2)),
                  ),
                ]),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              total > 0
                  ? 'Photos ${_gb(photos)} · Files ${_gb(files)} · of ${_gb(total)}'
                  : (known ? 'Details are not available right now' : 'Checking your computer…'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Colors.white.withValues(alpha: .92), fontSize: 11.5),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.shares, this.colours);
  final List<double> shares;
  final List<Color> colours;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 9.0;
    final rect = Offset.zero & size;
    final r = rect.deflate(stroke / 2);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = Colors.white.withValues(alpha: .22);
    canvas.drawArc(r, 0, math.pi * 2, false, track);
    var start = -math.pi / 2;
    for (var i = 0; i < shares.length; i++) {
      final sweep = shares[i].clamp(0.0, 1.0) * math.pi * 2;
      if (sweep <= 0) continue;
      canvas.drawArc(
          r,
          start,
          sweep,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke
            ..color = colours[i]);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.shares != shares;
}

class _Chip extends StatelessWidget {
  const _Chip({required this.lead, required this.text});
  final Widget lead;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .16),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: Colors.white.withValues(alpha: .22)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          lead,
          const SizedBox(width: 6),
          Text(text, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
        ]),
      );
}

class _GlassButton extends StatelessWidget {
  const _GlassButton({super.key, required this.icon, required this.label, this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white.withValues(alpha: .14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: Colors.white.withValues(alpha: .3)),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(icon, color: Colors.white, size: 21, semanticLabel: label),
          ),
        ),
      );
}
