/// What the app shows when a LINK opened it and asked it to connect (design
/// approved 24 Dec 2026). The rule behind it is in pair_link.dart: a link can
/// only open these screens. Connecting takes a press, and a phone that is
/// already connected is never moved.
///
///   [PairLinkAskScreen]   "Connect this phone?"  shows where, waits for Connect
///   [PairLinkKeepScreen]  "Nothing was changed"  this phone stays where it is
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../device_name.dart';
import '../pair_link.dart';
import '../session.dart';
import '../theme.dart';
import 'pair_scan_screen.dart';

const _blue = Color(0xFF2549E0);
const _green = Color(0xFF15803D);

/// Colours for the light and the dark page. The boxes keep their meaning in
/// both: blue is where it connects, amber is "check this", green is done.
class _Look {
  _Look(BuildContext context)
      : dark = Theme.of(context).brightness == Brightness.dark;
  final bool dark;

  Color get page => dark ? const Color(0xFF0D0E16) : const Color(0xFFF4F7FD);
  Color get card => dark ? const Color(0xFF171826) : Colors.white;
  Color get ink => dark ? const Color(0xFFF2F3FB) : const Color(0xFF0F172A);
  Color get soft => dark ? const Color(0xFFA9B0C7) : const Color(0xFF475569);
  Color get blueLine => dark ? const Color(0xFF2B3A7A) : const Color(0xFFC7D4FB);
  Color get blueInk => dark ? const Color(0xFFA5B8FF) : const Color(0xFF1E40AF);
  Color get blueChip => dark ? const Color(0xFF1C2452) : const Color(0xFFEEF2FF);
  Color get skyChip => dark ? const Color(0xFF0F2A3A) : const Color(0xFFE0F2FE);
  Color get skyInk => dark ? const Color(0xFF7DD3FC) : const Color(0xFF075985);
  Color get warnBg => dark ? const Color(0xFF2A2110) : const Color(0xFFFFFBEB);
  Color get warnLine => dark ? const Color(0xFF5C4712) : const Color(0xFFFDE68A);
  Color get warnInk => dark ? const Color(0xFFFCD34D) : const Color(0xFF92400E);
  Color get okBg => dark ? const Color(0xFF10251A) : const Color(0xFFF0FDF4);
  Color get okLine => dark ? const Color(0xFF1F5132) : const Color(0xFF86EFAC);
  Color get okInk => dark ? const Color(0xFF86EFAC) : const Color(0xFF166534);
  Color get badBg => dark ? const Color(0xFF2A1416) : const Color(0xFFFEF2F2);
  Color get badInk => dark ? const Color(0xFFFCA5A5) : const Color(0xFF991B1B);
  Color get plainLine => dark ? const Color(0xFF2A2C40) : const Color(0xFFE2E8F0);
}

/// The blue header both screens share.
class _Header extends StatelessWidget {
  const _Header({required this.title, required this.sub});
  final String title;
  final String sub;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(18, MediaQuery.paddingOf(context).top + 22, 18, 20),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
            begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [_blue, Color(0xFF4F46E5)]),
      ),
      child: Row(children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(color: const Color(0x2EFFFFFF), borderRadius: BorderRadius.circular(13)),
          child: const Icon(Icons.link_rounded, color: Colors.white, size: 24),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Semantics(
              header: true,
              child: Text(title,
                  style: const TextStyle(color: Colors.white, fontSize: 21, height: 1.24, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 2),
            Text(sub, style: const TextStyle(color: Color(0xFFE0E7FF), fontSize: 13.5, height: 1.4)),
          ]),
        ),
      ]),
    );
  }
}

/// A box naming an address: a small label over the address, with an icon tile.
class _AddressBox extends StatelessWidget {
  const _AddressBox({
    required this.label,
    required this.address,
    required this.icon,
    required this.tile,
    required this.line,
    required this.labelInk,
    this.below,
  });
  final String label;
  final String address;
  final IconData icon;
  final Color tile;
  final Color line;
  final Color labelInk;
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final look = _Look(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: look.card,
        border: Border.all(color: line, width: 1.5),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: tile, borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label,
                  style: TextStyle(
                      fontSize: 11, height: 1.27, fontWeight: FontWeight.w700, letterSpacing: 0.9, color: labelInk)),
              const SizedBox(height: 2),
              // The whole address, however long: a cut-off name could hide
              // the part that says whose it is.
              Text(address,
                  softWrap: true,
                  style: TextStyle(fontSize: 18, height: 1.33, fontWeight: FontWeight.w700, color: look.ink)),
            ]),
          ),
        ]),
        if (below != null) ...[const SizedBox(height: 12), below!],
      ]),
    );
  }
}

class _Amber extends StatelessWidget {
  const _Amber({required this.title, required this.body});
  final String title;
  final InlineSpan body;

  @override
  Widget build(BuildContext context) {
    final look = _Look(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: look.warnBg,
        border: Border.all(color: look.warnLine, width: 1.5),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.error_outline_rounded, color: look.warnInk, size: 22),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(fontSize: 15, height: 1.33, fontWeight: FontWeight.w700, color: look.warnInk)),
            const SizedBox(height: 3),
            Text.rich(body, style: TextStyle(fontSize: 13.5, height: 1.45, color: look.warnInk)),
          ]),
        ),
      ]),
    );
  }
}

class _Foot extends StatelessWidget {
  const _Foot(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final look = _Look(context);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(top: 1),
        child: Icon(Icons.lock_outline_rounded, size: 16, color: look.soft),
      ),
      const SizedBox(width: 8),
      Expanded(child: Text(text, style: TextStyle(fontSize: 12.5, height: 1.44, color: look.soft))),
    ]);
  }
}

ButtonStyle _filled() => FilledButton.styleFrom(
      backgroundColor: _blue,
      foregroundColor: Colors.white,
      minimumSize: const Size.fromHeight(48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
    );

/// The page both screens sit on: header, then a column that scrolls on a
/// short phone and otherwise pins its last child to the bottom.
class _Page extends StatelessWidget {
  const _Page({required this.title, required this.sub, required this.children});
  final String title;
  final String sub;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final look = _Look(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: look.page,
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _Header(title: title, sub: sub),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: IntrinsicHeight(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(16, 18, 16, 20 + MediaQuery.paddingOf(context).bottom),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// "Connect this phone?" Shows every address the one-time code could go to
/// and does nothing until Connect is pressed.
class PairLinkAskScreen extends StatefulWidget {
  const PairLinkAskScreen({super.key, required this.brand, required this.ask, this.onSignedIn});
  final Brand brand;
  final PairLinkAsk ask;
  final VoidCallback? onSignedIn;

  @override
  State<PairLinkAskScreen> createState() => _PairLinkAskScreenState();
}

class _PairLinkAskScreenState extends State<PairLinkAskScreen> {
  bool _busy = false;
  bool _done = false;
  String? _error;
  bool _canRetry = false;

  Future<void> _connect() async {
    if (_busy || _done) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    unawaited(HapticFeedback.mediumImpact());
    final session = context.read<Session>();
    try {
      final label = DeviceName.model.isNotEmpty
          ? DeviceName.model
          : (Platform.isIOS ? 'iPhone' : 'Android phone');
      await session.signInWithPairCode(widget.ask.pair, device: label);
      if (!mounted) return;
      widget.onSignedIn?.call();
      setState(() {
        _done = true;
        _busy = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        // Unreachable is worth another go with the same code. A refusal (used,
        // or older than two minutes) needs a new code from the computer.
        _canRetry = e.status == 0 || e.status == kTimedOut || e.offline;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _canRetry = true;
        _busy = false;
      });
    }
  }

  void _scan() {
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) => PairScanScreen(brand: widget.brand, onSignedIn: widget.onSignedIn),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final look = _Look(context);
    final pair = widget.ask.pair;
    final shown = widget.ask.shown;
    final name = widget.brand.shortName;

    Widget chip(String text, Color bg, Color fg) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
          child: Text(text, style: TextStyle(fontSize: 12.5, height: 1.44, fontWeight: FontWeight.w600, color: fg)),
        );

    final where = _AddressBox(
      label: _done ? 'CONNECTED TO' : 'IT WILL CONNECT TO',
      address: shown.first,
      icon: Icons.desktop_windows_outlined,
      tile: _blue,
      line: look.blueLine,
      labelInk: look.blueInk,
      below: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (pair.public.isNotEmpty) chip('Web address', look.blueChip, look.blueInk),
          if (pair.lan.isNotEmpty)
            chip(pair.public.isNotEmpty ? 'Home Wi-Fi too' : 'Home Wi-Fi only', look.skyChip, look.skyInk),
        ]),
        // The second address is named too: the code goes there when the first
        // cannot be reached.
        if (shown.length > 1) ...[
          const SizedBox(height: 10),
          Text('At home, on Wi-Fi: ${shown[1]}',
              softWrap: true, style: TextStyle(fontSize: 13, height: 1.4, color: look.soft)),
        ],
      ]),
    );

    return PopScope(
      canPop: !_busy,
      child: _Page(
        title: _done ? 'Connected' : 'Connect this phone?',
        sub: _done ? 'To the $name on your computer' : 'A link opened $name',
        children: [
          where,
          const SizedBox(height: 14),
          if (_done) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: look.okBg,
                border: Border.all(color: look.okLine, width: 1.5),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(color: _green, borderRadius: BorderRadius.circular(12)),
                    child: const Icon(Icons.check_rounded, color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('DONE',
                          style: TextStyle(
                              fontSize: 11, height: 1.27, fontWeight: FontWeight.w700, letterSpacing: 0.9, color: look.okInk)),
                      const SizedBox(height: 2),
                      Text('This phone is connected',
                          style: TextStyle(fontSize: 17, height: 1.3, fontWeight: FontWeight.w700, color: look.ink)),
                    ]),
                  ),
                ]),
                const SizedBox(height: 12),
                Text('No password was typed. $name is ready to use.',
                    style: TextStyle(fontSize: 14, height: 1.45, color: look.okInk)),
              ]),
            ),
            const SizedBox(height: 14),
            FilledButton(
              style: _filled(),
              onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
              child: Text('Open $name'),
            ),
          ] else ...[
            _Amber(
              title: 'Check that it is yours',
              body: const TextSpan(
                  text: 'The same address is shown under the code on your computer. Different? Press Not now.'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 14),
              Semantics(
                liveRegion: true,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(color: look.badBg, borderRadius: BorderRadius.circular(12)),
                  child: Text(
                    _canRetry
                        ? _error!
                        : '${_error!} Then tap Scan a new code and point this phone at it.',
                    style: TextStyle(fontSize: 13.5, height: 1.4, fontWeight: FontWeight.w600, color: look.badInk),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            if (_error != null && !_canRetry)
              FilledButton(style: _filled(), onPressed: _scan, child: const Text('Scan a new code'))
            else
              FilledButton(
                style: _filled(),
                onPressed: _busy ? null : _connect,
                child: _busy
                    ? const SizedBox(
                        width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                    : Text(_error != null ? 'Try again' : 'Connect'),
              ),
            const SizedBox(height: 14),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                backgroundColor: look.card,
                foregroundColor: look.blueInk,
                minimumSize: const Size.fromHeight(48),
                side: BorderSide(color: look.blueLine, width: 1.5),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              onPressed: _busy ? null : () => Navigator.of(context).maybePop(),
              child: const Text('Not now'),
            ),
          ],
          const Spacer(),
          const SizedBox(height: 18),
          const _Foot('A link can open this screen, but only you can press Connect.'),
        ],
      ),
    );
  }
}

/// "Nothing was changed": a link reached a phone that is already connected.
class PairLinkKeepScreen extends StatelessWidget {
  const PairLinkKeepScreen({super.key, required this.brand, required this.keep});
  final Brand brand;
  final PairLinkKeep keep;

  @override
  Widget build(BuildContext context) {
    final look = _Look(context);
    final name = brand.shortName;
    final bold = TextStyle(fontWeight: FontWeight.w700, color: look.warnInk);
    return _Page(
      title: 'Nothing was changed',
      sub: 'This phone is already connected',
      children: [
        _AddressBox(
          label: 'THIS PHONE STAYS CONNECTED TO',
          address: keep.current.isEmpty ? 'your computer' : keep.current,
          icon: Icons.check_rounded,
          tile: _green,
          line: look.okLine,
          labelInk: look.okInk,
        ),
        const SizedBox(height: 14),
        if (keep.same)
          _Amber(
            title: 'A link asked to connect it',
            body: TextSpan(text: 'This phone is on that computer already, so $name left it as it is.'),
          )
        else
          _Amber(
            title: 'A link asked to move it',
            body: TextSpan(children: [
              const TextSpan(text: 'It wanted this phone on '),
              TextSpan(text: keep.wanted, style: bold),
              TextSpan(text: '. $name did not do that.'),
            ]),
          ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: look.card,
            border: Border.all(color: look.plainLine),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text.rich(
            TextSpan(children: [
              const TextSpan(text: 'Want to move this phone to another computer? Sign out first in '),
              TextSpan(text: 'Profile', style: TextStyle(fontWeight: FontWeight.w700, color: look.ink)),
              const TextSpan(text: ', then scan the new code.'),
            ]),
            style: TextStyle(fontSize: 13.5, height: 1.45, color: look.soft),
          ),
        ),
        const SizedBox(height: 14),
        FilledButton(
          style: _filled(),
          onPressed: () => Navigator.of(context).maybePop(),
          child: const Text('OK, keep it as it is'),
        ),
        const Spacer(),
        const SizedBox(height: 18),
        const _Foot('A link can never move a phone that is already connected.'),
      ],
    );
  }
}
