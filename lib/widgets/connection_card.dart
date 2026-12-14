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

/// Is the phone talking straight to the computer on the local network?
///
/// Read from the ADDRESS IN USE, not only from the route switch: before the
/// computer's addresses are fetched (just after launch) the app talks to the
/// address it signed in with, which may be the LAN one, while the route
/// switch still reads "internet". The card said "through the internet ·
/// 192.168.0.74" in that window, which is both halves wrong. Pure.
bool usingDirect({required bool connectedDirectly, required String? activeUrl}) =>
    connectedDirectly || isLanAddress(activeUrl ?? '');

/// The internet address to name on "Through the internet": the computer's
/// public address, else the signed-in one if that is not a LAN address. Never
/// a 192.168.x.x, which is not the internet. Pure.
String internetHostLabel({String? public, String? home}) {
  if ((public ?? '').isNotEmpty) return hostLabel(public);
  if ((home ?? '').isNotEmpty && !isLanAddress(home!)) return hostLabel(home);
  return 'your domain';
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

/// Switch to "Directly through Wi-Fi" and, if that does not connect, find out
/// why. Returns null when it connected, else the reason for the alert.
///
/// Before blaming the network it asks the computer, over the internet, for its
/// addresses again and tries once more: the commonest real cause at home is
/// that the router gave the computer a new address since the phone last asked.
/// Then it looks at the phone's network and tries the address itself, with a
/// longer wait than the route switch allows, so the reason is observed rather
/// than guessed. Every step is injected, so each path has a test.
Future<WifiMiss?> connectThroughWifi({
  required Future<void> Function() chooseWifi,
  required bool Function() connected,
  required Future<void> Function() refreshAddresses,
  required Future<void> Function() reevaluate,
  required Future<NetKind> Function() netKind,
  required Future<LanCheck> Function() checkComputer,
}) async {
  await chooseWifi();
  if (connected()) return null;
  final net = await netKind();
  if (net == NetKind.local) {
    await refreshAddresses();
    await reevaluate();
    if (connected()) return null;
  }
  final lan = net == NetKind.local ? await checkComputer() : LanCheck.unreachable;
  if (lan == LanCheck.ok) {
    // It answered on the slower second look: a sleepy radio, not a fault.
    await reevaluate();
    if (connected()) return null;
  }
  return diagnoseWifi(net: net, lan: lan);
}

enum WifiAlertChoice { retry, internet }

/// The alert shown when "Directly through Wi-Fi" did not connect.
Future<WifiAlertChoice?> showWifiAlert(BuildContext context, WifiAdvice advice,
        {String computerWifi = '', String computerAddress = ''}) =>
    showDialog<WifiAlertChoice>(
      context: context,
      useRootNavigator: true,
      builder: (_) => WifiAlert(
          advice: advice, computerWifi: computerWifi, computerAddress: computerAddress),
    );

class WifiAlert extends StatelessWidget {
  const WifiAlert(
      {super.key, required this.advice, this.computerWifi = '', this.computerAddress = ''});
  final WifiAdvice advice;
  final String computerWifi;
  final String computerAddress;

  @override
  Widget build(BuildContext context) {
    final addr = computerAddress.replaceFirst(RegExp(r'^https?://'), '');
    return Dialog(
      key: const ValueKey('wifi-alert'),
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const _Badge(colours: [Color(0xFFF59E0B), Color(0xFFD97706)], icon: Icons.wifi_off_rounded),
              const SizedBox(width: 12),
              Expanded(
                child: Text(advice.title,
                    style: const TextStyle(color: _ink, fontSize: 16, fontWeight: FontWeight.w800, height: 1.25)),
              ),
            ]),
            const SizedBox(height: 10),
            Text(advice.why, style: const TextStyle(color: _soft, fontSize: 13, height: 1.4)),
            const SizedBox(height: 12),
            for (var i = 0; i < advice.steps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(
                    width: 20,
                    height: 20,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(color: Color(0xFFEEEAFB), shape: BoxShape.circle),
                    child: Text('${i + 1}',
                        style: const TextStyle(color: _violet, fontSize: 11, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(advice.steps[i],
                        style: const TextStyle(color: _ink, fontSize: 12.5, height: 1.4)),
                  ),
                ]),
              ),
            if (computerWifi.isNotEmpty || addr.isNotEmpty)
              Container(
                key: const ValueKey('wifi-alert-computer'),
                margin: const EdgeInsets.only(top: 4),
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF5F3FF),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('YOUR COMPUTER',
                      style: TextStyle(color: _soft, fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
                  const SizedBox(height: 4),
                  if (computerWifi.isNotEmpty)
                    _InfoLine(icon: Icons.wifi_rounded, text: 'Wi-Fi: $computerWifi'),
                  if (addr.isNotEmpty)
                    _InfoLine(icon: Icons.computer_rounded, text: 'Address: $addr'),
                ]),
              ),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(
                child: TextButton(
                  key: const ValueKey('wifi-alert-internet'),
                  onPressed: () => Navigator.of(context).pop(WifiAlertChoice.internet),
                  child: const Text('Use internet'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  key: const ValueKey('wifi-alert-retry'),
                  style: FilledButton.styleFrom(backgroundColor: _violet),
                  onPressed: () => Navigator.of(context).pop(WifiAlertChoice.retry),
                  child: const Text('Try again'),
                ),
              ),
            ]),
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'Until then the app keeps working through the internet, and it '
                'switches to Wi-Fi by itself once your computer can be reached.',
                textAlign: TextAlign.center,
                style: TextStyle(color: _soft, fontSize: 10.5, height: 1.35),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Row(children: [
          Icon(icon, size: 14, color: _violet),
          const SizedBox(width: 6),
          Expanded(
            child: SelectableText(text,
                style: const TextStyle(color: _ink, fontSize: 12.5, fontWeight: FontWeight.w600)),
          ),
        ]),
      );
}

class _ConnectionCardState extends State<ConnectionCard> {
  bool _open = false;
  bool _busy = false;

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
      direct: usingDirect(connectedDirectly: session.connectedDirectly, activeUrl: session.baseUrl),
      away: offline?.computerAway ?? false,
      offlineMode: offline?.on ?? false,
    );
    // The address in use right now -- not the one signed in with, which
    // showed "Using 192.168.0.74" on the internet route.
    final host = hostLabel(session.baseUrl ?? session.homeAddress);
    final active = Uri.tryParse(session.baseUrl ?? '')?.host ?? '';
    final domain = internetHostLabel(
        public: session.connectInfo?.public, home: session.homeAddress);
    final (title, sub, colours, icon) = switch (state) {
      ConnState.wifi => (
          'Connected through Wi-Fi',
          active.isEmpty ? 'Direct to your computer · fastest' : 'Direct to your computer · $active',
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
    // A network change or resume is being checked: say so rather than show
    // the line from before it.
    final shownSub =
        !problem && session.checkingRoute ? 'Checking the best way to connect…' : sub;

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
      setState(() => _busy = true);
      WifiMiss? miss;
      try {
        if (m == DirectMode.always) {
          miss = await connectThroughWifi(
            chooseWifi: () => session.setDirectMode(m),
            connected: () => session.connectedDirectly,
            refreshAddresses: () => session.fetchConnectInfo(force: true),
            reevaluate: session.reevaluateRoute,
            netKind: currentNetKind,
            checkComputer: () async {
              final info = session.connectInfo;
              if (info == null) return LanCheck.noAddress;
              return checkLan(info.lan, info, timeout: const Duration(seconds: 3));
            },
          );
        } else {
          await session.setDirectMode(m);
        }
      } finally {
        if (mounted) {
          setState(() {
            _busy = false;
            _open = false;
          });
        }
      }
      if (miss == null || !mounted) return;
      final info = session.connectInfo;
      final pick = await showWifiAlert(
        this.context,
        wifiAdvice(miss, computerWifi: info?.wifi ?? '', lanUrl: info?.lan ?? ''),
        computerWifi: info?.wifi ?? '',
        computerAddress: info?.lan ?? '',
      );
      if (!mounted) return;
      if (pick == WifiAlertChoice.retry) {
        await choose(DirectMode.always);
      } else if (pick == WifiAlertChoice.internet) {
        await choose(DirectMode.never);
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
                          child: Text(shownSub,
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
                    sub: 'Using $domain · works anywhere',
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
