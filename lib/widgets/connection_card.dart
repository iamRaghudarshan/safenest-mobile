/// "Connect to your computer" on Home (design picked 11 Dec 2026).
///
/// Folded, one line: how the phone is reaching the computer right now —
/// green "through Wi-Fi" (direct, on the LAN), blue "through the internet"
/// (the domain), amber when it cannot reach it. Tap to open, accordion-style,
/// and choose between the two in plain words.
///
/// It drives the SAME setting as Profile's "Connect directly on home Wi-Fi"
/// (`Session.setDirectMode`), so the LAN proof in connect_route.dart still
/// guards every direct connection: picking Wi-Fi never sends the login to a
/// device that has not proved it is this computer. Wi-Fi chosen but away from
/// home simply uses the internet, which is what the footer says.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../connect_route.dart';
import '../offline/mode.dart';
import '../session.dart';

const _ink = Color(0xFF1B1640);
const _soft = Color(0xFF6A6290);
const _violet = Color(0xFF4C3BCF);

enum ConnState { wifi, internet, away, offlineMode }

/// Pure, so the four states have a test.
ConnState connStateOf({required bool direct, required bool away, required bool offlineMode}) {
  if (offlineMode) return ConnState.offlineMode;
  if (away) return ConnState.away;
  return direct ? ConnState.wifi : ConnState.internet;
}

/// "safenesthub.in" from "https://app.safenesthub.in/" — the domain, shown so
/// "through the internet" names the address it goes through.
String hostLabel(String? url) {
  final h = Uri.tryParse(url ?? '')?.host ?? '';
  if (h.isEmpty) return 'your domain';
  final parts = h.split('.');
  return parts.length > 2 && parts.first == 'app' ? parts.skip(1).join('.') : h;
}

class ConnectionCard extends StatefulWidget {
  const ConnectionCard({super.key});

  @override
  State<ConnectionCard> createState() => _ConnectionCardState();
}

/// Why "Directly through Wi-Fi" did not connect, in words the person can act on.
String wifiMissNote(NetKind net) => switch (net) {
      NetKind.local => "Couldn't find your computer on this Wi-Fi, so it's using the internet. "
          'Check the phone is on the same Wi-Fi as the computer and the computer is on. '
          'Some office or guest Wi-Fi blocks devices from seeing each other.',
      NetKind.none => 'This phone has no connection right now.',
      NetKind.other => "This phone isn't on Wi-Fi (it's on mobile data), so it's using the internet. "
          'Join the same Wi-Fi as your computer to connect directly.',
    };

class _ConnectionCardState extends State<ConnectionCard> {
  bool _open = false;
  bool _busy = false;
  String? _note;

  @override
  Widget build(BuildContext context) {
    final Session session;
    OfflineMode? offline;
    try {
      session = context.watch<Session>();
    } catch (_) {
      return const SizedBox.shrink(); // tests and previews without a session
    }
    try {
      offline = context.watch<OfflineMode>();
    } catch (_) {
      offline = null;
    }
    if (!session.signedIn) return const SizedBox.shrink();

    final state = connStateOf(
      direct: session.connectedDirectly,
      away: offline?.computerAway ?? false,
      offlineMode: offline?.on ?? false,
    );
    final host = hostLabel(session.homeAddress ?? session.baseUrl);
    final (title, sub, colours, icon) = switch (state) {
      ConnState.wifi => (
          'Connected through Wi-Fi',
          'Direct to your computer · fastest',
          const [Color(0xFF16A34A), Color(0xFF0D9488)],
          Icons.wifi_rounded,
        ),
      ConnState.internet => (
          'Connected through the internet',
          session.directMode == DirectMode.always
              ? 'Wi-Fi chosen · computer not found on this Wi-Fi'
              : 'Using $host',
          const [Color(0xFF2563EB), _violet],
          Icons.public_rounded,
        ),
      ConnState.away => (
          "Can't reach your computer",
          'Showing what is saved on this phone · tap to retry',
          const [Color(0xFFF59E0B), Color(0xFFD97706)],
          Icons.cloud_off_rounded,
        ),
      ConnState.offlineMode => (
          'Offline mode is on',
          'Working from this phone · tap to go online',
          const [Color(0xFFF59E0B), Color(0xFFD97706)],
          Icons.airplanemode_active_rounded,
        ),
    };
    final problem = state == ConnState.away || state == ConnState.offlineMode;

    Future<void> retry() async {
      setState(() => _busy = true);
      offline?.markReachable();
      if (offline?.on ?? false) await offline!.set(false);
      try {
        await session.reevaluateRoute();
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }

    Future<void> choose(DirectMode m) async {
      setState(() {
        _busy = true;
        _note = null;
      });
      String? note;
      try {
        await session.setDirectMode(m);
        // Wi-Fi chosen but the computer did not answer on it: the route has
        // quietly stayed on the internet, so say why instead of looking broken.
        if (m == DirectMode.always && !session.connectedDirectly) {
          note = wifiMissNote(await currentNetKind());
        }
      } finally {
        if (mounted) {
          setState(() {
            _busy = false;
            _note = note;
            _open = note != null;
          });
        }
      }
    }

    final wifiChosen = session.directMode != DirectMode.never;

    return ClipRRect(
      key: const ValueKey('home-connection'),
      borderRadius: BorderRadius.circular(18),
      child: Container(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xD1FFFFFF), Color(0x8CFFFFFF)],
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.95)),
          boxShadow: const [BoxShadow(color: Color(0x243C288C), blurRadius: 24, offset: Offset(0, 8))],
        ),
        child: AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            InkWell(
              key: const ValueKey('home-connection-head'),
              onTap: problem ? retry : () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
                child: Row(children: [
                  _Badge(colours: colours, icon: icon),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: _ink, fontSize: 13, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 1),
                      Row(children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(color: colours.first, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(sub,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: _soft, fontSize: 11)),
                        ),
                      ]),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  if (_busy)
                    const SizedBox(
                        width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: _violet))
                  else
                    Container(
                      width: 26,
                      height: 26,
                      decoration: const BoxDecoration(color: Color(0xFFEEEAFB), shape: BoxShape.circle),
                      child: Icon(
                        problem
                            ? Icons.refresh_rounded
                            : (_open ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded),
                        size: 18,
                        color: _violet,
                      ),
                    ),
                ]),
              ),
            ),
            if (_open && !problem) ...[
              Divider(height: 1, color: _violet.withValues(alpha: 0.12)),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (_note != null)
                    Container(
                      key: const ValueKey('home-connection-note'),
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF4E0),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Icon(Icons.info_outline_rounded, size: 16, color: Color(0xFFD97706)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(_note!,
                              style: const TextStyle(color: Color(0xFF7A4A06), fontSize: 11, height: 1.35)),
                        ),
                      ]),
                    ),
                  _Choice(
                    key: const ValueKey('home-connection-wifi'),
                    chosen: wifiChosen,
                    colours: const [Color(0xFF16A34A), Color(0xFF0D9488)],
                    icon: Icons.wifi_rounded,
                    title: 'Directly through Wi-Fi',
                    sub: 'Same Wi-Fi as your computer · fastest',
                    onTap: _busy ? null : () => choose(DirectMode.always),
                  ),
                  const SizedBox(height: 6),
                  _Choice(
                    key: const ValueKey('home-connection-internet'),
                    chosen: !wifiChosen,
                    colours: const [Color(0xFF2563EB), _violet],
                    icon: Icons.public_rounded,
                    title: 'Through the internet',
                    sub: 'Using $host · works anywhere',
                    onTap: _busy ? null : () => choose(DirectMode.never),
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(4, 8, 4, 0),
                    child: Text(
                      'Away from home it uses the internet by itself. Before connecting directly, '
                      'the app checks it really is your computer.',
                      style: TextStyle(color: _soft, fontSize: 10.5, height: 1.35),
                    ),
                  ),
                ]),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.colours, required this.icon, this.iconColour = Colors.white});
  final List<Color> colours;
  final IconData icon;
  final Color iconColour;

  @override
  Widget build(BuildContext context) => Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colours),
        ),
        child: Icon(icon, size: 17, color: iconColour),
      );
}

class _Choice extends StatelessWidget {
  const _Choice({
    super.key,
    required this.chosen,
    required this.colours,
    required this.icon,
    required this.title,
    required this.sub,
    required this.onTap,
  });

  final bool chosen;
  final List<Color> colours;
  final IconData icon;
  final String title;
  final String sub;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: chosen ? Colors.white : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: chosen ? _violet : Colors.transparent, width: 1.5),
            ),
            child: Row(children: [
              _Badge(
                  colours: chosen ? colours : const [Color(0xFFE4ECFF), Color(0xFFE4ECFF)],
                  icon: icon,
                  iconColour: chosen ? Colors.white : colours.first),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title,
                      style: const TextStyle(color: _ink, fontSize: 12.5, fontWeight: FontWeight.w700)),
                  Text(sub,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _soft, fontSize: 10.5)),
                ]),
              ),
              const SizedBox(width: 8),
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: chosen ? _violet : const Color(0xFFC9C2E0), width: chosen ? 5 : 2),
                ),
              ),
            ]),
          ),
        ),
      );
}
