/// "Scan QR code": the phone half of Connect my phone (canvas e274beec,
/// approved 22 Dec 2026).
///
/// The computer shows a QR code holding its two addresses and a one-time
/// sign-in code (pairing.dart). This screen reads it, signs in with it
/// (Session.signInWithPairCode), and says where the phone will now find the
/// computer. Nothing is typed: no address, no email, no password.
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../device_name.dart';
import '../pairing.dart';
import '../session.dart';
import '../theme.dart';

const _blue = Color(0xFF1D4ED8);
const _ink = Color(0xFF12132A);
const _soft = Color(0xFF34364E);
const _sun = Color(0xFFFCD34D);

class PairScanScreen extends StatefulWidget {
  const PairScanScreen({super.key, required this.brand, this.onSignedIn});
  final Brand brand;
  final VoidCallback? onSignedIn;

  @override
  State<PairScanScreen> createState() => _PairScanScreenState();
}

class _PairScanScreenState extends State<PairScanScreen> with WidgetsBindingObserver {
  // QR only, and each distinct code reported once: the camera sees the same
  // code thirty times a second, and a used code is refused every time after.
  final _camera = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _busy = false;
  bool _done = false;
  String? _error;
  bool _canRetry = false;
  PairPayload? _last;
  String? _hint;
  String? _lastRaw;
  Timer? _hintTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  // A controller passed in is ours to pause and resume (mobile_scanner only
  // does this itself for a controller it made).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_done || !_camera.value.hasCameraPermission) return;
    switch (state) {
      case AppLifecycleState.resumed:
        if (!_camera.value.isStarting) unawaited(_camera.start());
      case AppLifecycleState.inactive:
        unawaited(_camera.stop());
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        return;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hintTimer?.cancel();
    unawaited(_camera.dispose());
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_busy || _done) return;
    for (final b in capture.barcodes) {
      final raw = b.rawValue;
      if (raw == null || raw.isEmpty) continue;
      final pair = parsePairPayload(raw);
      if (pair != null) {
        unawaited(_redeem(pair));
        return;
      }
      // Some other QR code (a menu, a Wi-Fi card). Say so once, then let it go.
      if (raw != _lastRaw) {
        _lastRaw = raw;
        setState(() => _hint = 'That is not a ${widget.brand.shortName} code. '
            'On your computer, click Connect my phone.');
        _hintTimer?.cancel();
        _hintTimer = Timer(const Duration(seconds: 4), () {
          if (mounted) setState(() => _hint = null);
        });
      }
    }
  }

  Future<void> _redeem(PairPayload pair) async {
    setState(() {
      _busy = true;
      _error = null;
      _hint = null;
      _last = pair;
    });
    unawaited(HapticFeedback.mediumImpact());
    final session = context.read<Session>();
    try {
      // What the computer lists this phone as until its first request names
      // it properly ("Pixel 7"); also the name an older app version sent.
      final label = DeviceName.model.isNotEmpty
          ? DeviceName.model
          : (Platform.isIOS ? 'iPhone' : 'Android phone');
      await session.signInWithPairCode(pair, device: label);
      if (!mounted) return;
      _done = true;
      unawaited(_camera.stop());
      widget.onSignedIn?.call();
      final email = (session.user?['email'] ?? '').toString();
      await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => PairedScreen(brand: widget.brand, pair: pair, email: email),
      ));
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        // Unreachable is worth another go with the same code; a refusal
        // (used, expired) is not, and needs a new code from the computer.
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

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: const Color(0xFF0D0E16),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  Semantics(
                    button: true,
                    label: 'Close',
                    child: InkResponse(
                      onTap: () => Navigator.of(context).maybePop(),
                      radius: 26,
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: const BoxDecoration(color: Color(0xFF232536), shape: BoxShape.circle),
                        child: const Icon(Icons.close, color: Color(0xFFF2F3FB), size: 20),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Text('Scan the code',
                      style: TextStyle(color: Color(0xFFF2F3FB), fontSize: 19, fontWeight: FontWeight.w700)),
                ]),
                const SizedBox(height: 16),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: ColoredBox(
                      color: const Color(0xFF1B1D2B),
                      child: Stack(fit: StackFit.expand, children: [
                        MobileScanner(
                          controller: _camera,
                          onDetect: _onDetect,
                          errorBuilder: (context, error) => _CameraProblem(error: error, brand: widget.brand),
                        ),
                        const IgnorePointer(
                          child: Center(
                            child: SizedBox(width: 264, height: 264, child: CustomPaint(painter: _Brackets())),
                          ),
                        ),
                        if (_busy)
                          const ColoredBox(
                            color: Color(0x88000000),
                            child: Center(child: CircularProgressIndicator(color: Colors.white)),
                          ),
                      ]),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                _card(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _card() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(color: const Color(0xFFDBEAFE), borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.desktop_windows_outlined, color: _blue, size: 21),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_busy ? 'Signing you in…' : 'Point at the code on your computer',
                    style: const TextStyle(color: _ink, fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(_busy ? 'This takes a moment.' : 'On the computer, click Connect my phone.',
                    style: const TextStyle(color: _soft, fontSize: 13)),
              ]),
            ),
          ]),
          if (_hint != null && _error == null) ...[
            const SizedBox(height: 12),
            _Note(text: _hint!, bg: const Color(0xFFFFF7ED), fg: const Color(0xFF7C2D12)),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            _Note(text: _error!, bg: const Color(0xFFFEF2F2), fg: const Color(0xFF991B1B)),
            if (_canRetry && _last != null) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 44,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                      backgroundColor: _blue,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13))),
                  onPressed: _busy ? null : () => _redeem(_last!),
                  child: const Text('Try again', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ],
          const SizedBox(height: 12),
          SizedBox(
            height: 46,
            child: TextButton(
              style: TextButton.styleFrom(
                backgroundColor: const Color(0xFFEEF2FF),
                foregroundColor: _blue,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
              ),
              onPressed: _busy ? null : () => Navigator.of(context).maybePop(),
              child: const Text('Type the address instead', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.text, required this.bg, required this.fg});
  final String text;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
        child: Text(text, style: TextStyle(color: fg, fontSize: 13, height: 1.35, fontWeight: FontWeight.w600)),
      );
}

/// What the camera area says when there is no camera to show.
class _CameraProblem extends StatelessWidget {
  const _CameraProblem({required this.error, required this.brand});
  final MobileScannerException error;
  final Brand brand;

  @override
  Widget build(BuildContext context) {
    final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
    final none = error.errorCode == MobileScannerErrorCode.unsupported;
    return Padding(
      padding: const EdgeInsets.all(28),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        const Icon(Icons.no_photography_outlined, color: Color(0xFFF2F3FB), size: 40),
        const SizedBox(height: 14),
        Text(
          denied ? 'The camera is off for ${brand.shortName}' : none ? 'No camera to scan with' : 'The camera did not start',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xFFF2F3FB), fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          denied
              ? 'Allow it in your phone’s Settings, under Apps, ${brand.shortName}, Permissions. Or type the address instead.'
              : none
                  ? 'This phone has no camera the app can use. Type the address instead.'
                  : 'Close this and try again, or type the address instead.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xFFC9CBE0), fontSize: 13.5, height: 1.4),
        ),
      ]),
    );
  }
}

/// The four sunny corners the code goes between.
class _Brackets extends CustomPainter {
  const _Brackets();

  @override
  void paint(Canvas canvas, Size size) {
    const len = 46.0;
    const r = 18.0;
    final w = size.width;
    final h = size.height;
    final p = Paint()
      ..color = _sun
      ..strokeWidth = 5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final path = Path()
      ..moveTo(0, len)
      ..lineTo(0, r)
      ..arcToPoint(const Offset(r, 0), radius: const Radius.circular(r))
      ..lineTo(len, 0)
      ..moveTo(w - len, 0)
      ..lineTo(w - r, 0)
      ..arcToPoint(Offset(w, r), radius: const Radius.circular(r))
      ..lineTo(w, len)
      ..moveTo(w, h - len)
      ..lineTo(w, h - r)
      ..arcToPoint(Offset(w - r, h), radius: const Radius.circular(r))
      ..lineTo(w - len, h)
      ..moveTo(len, h)
      ..lineTo(r, h)
      ..arcToPoint(Offset(0, h - r), radius: const Radius.circular(r))
      ..lineTo(0, h - len);
    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// "You're connected": where the phone will find the computer from now on.
class PairedScreen extends StatelessWidget {
  const PairedScreen({super.key, required this.brand, required this.pair, required this.email});
  final Brand brand;
  final PairPayload pair;
  final String email;

  static String _bare(String u) => u.replaceFirst(RegExp(r'^https?://'), '');

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final surface = Theme.of(context).colorScheme.surface;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final line = Theme.of(context).colorScheme.outlineVariant;
    TextStyle label() => TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.7, color: muted);

    Widget row(IconData icon, Color bg, Color fg, String title, String sub, {bool last = false}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(border: last ? null : Border(bottom: BorderSide(color: line))),
          child: Row(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, color: fg, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: onSurface)),
                Text(sub, style: TextStyle(fontSize: 13.5, color: muted)),
              ]),
            ),
          ]),
        );

    Widget chip(String text, Color bg, Color fg) => Expanded(
          child: Container(
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
            child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: fg)),
          ),
        );

    final places = <Widget>[
      if (pair.lan.isNotEmpty)
        row(Icons.home_outlined, const Color(0xFFFEF3C7), const Color(0xFFB45309), 'At home, on Wi-Fi',
            _bare(pair.lan), last: pair.public.isEmpty),
      if (pair.public.isNotEmpty)
        row(Icons.public, const Color(0xFFDBEAFE), _blue, 'Away from home', _bare(pair.public), last: true),
    ];

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: surface,
        body: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: IntrinsicHeight(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Container(
                    padding: EdgeInsets.fromLTRB(24, top + 56, 24, 56),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF15803D), Color(0xFF16A34A)]),
                    ),
                    child: Column(children: [
                      Container(
                        width: 76,
                        height: 76,
                        decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                        child: const Icon(Icons.check_rounded, color: Color(0xFF15803D), size: 44),
                      ),
                      const SizedBox(height: 14),
                      const Text('You’re connected',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w700)),
                      if (email.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text.rich(
                          TextSpan(children: [
                            const TextSpan(text: 'Signed in as '),
                            TextSpan(text: email, style: const TextStyle(fontWeight: FontWeight.w700)),
                          ]),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white, fontSize: 15),
                        ),
                      ],
                    ]),
                  ),
                  Expanded(
                    child: Transform.translate(
                      offset: const Offset(0, -26),
                      child: Container(
                        padding: EdgeInsets.fromLTRB(22, 24, 22, 24 + MediaQuery.paddingOf(context).bottom),
                        decoration: BoxDecoration(
                            color: surface, borderRadius: const BorderRadius.vertical(top: Radius.circular(24))),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Text('${brand.shortName.toUpperCase()} FINDS YOUR COMPUTER AT', style: label()),
                          const SizedBox(height: 10),
                          Container(
                            decoration: BoxDecoration(
                                border: Border.all(color: line), borderRadius: BorderRadius.circular(16)),
                            clipBehavior: Clip.antiAlias,
                            child: Column(children: places),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            pair.public.isNotEmpty && pair.lan.isNotEmpty
                                ? 'It picks whichever one works, wherever you are. Nothing to type.'
                                : pair.public.isNotEmpty
                                    ? 'It reaches your computer over the internet, wherever you are.'
                                    : 'It works while this phone is on the same Wi-Fi as your computer. '
                                        'Add a web address on the computer to reach it from anywhere.',
                            style: TextStyle(fontSize: 13.5, height: 1.4, color: muted),
                          ),
                          const SizedBox(height: 18),
                          Text('READY ON THIS PHONE', style: label()),
                          const SizedBox(height: 10),
                          Row(children: [
                            chip('Photos', const Color(0xFFDBEAFE), const Color(0xFF1E40AF)),
                            const SizedBox(width: 8),
                            chip('Drive', const Color(0xFFDCFCE7), const Color(0xFF166534)),
                            const SizedBox(width: 8),
                            chip('Everything else', const Color(0xFFEDE9FE), const Color(0xFF5B21B6)),
                          ]),
                          const Spacer(),
                          const SizedBox(height: 24),
                          SizedBox(
                            height: 56,
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: _blue,
                                foregroundColor: Colors.white,
                                elevation: 6,
                                shadowColor: const Color(0x471D4ED8),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                              ),
                              onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
                              child: Text('Open ${brand.shortName}',
                                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                            ),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
