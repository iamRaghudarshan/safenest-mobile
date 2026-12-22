/// Signing in to YOUR SafeNest — which means saying which one first.
///
/// Every customer runs their own copy on their own machine, so the address is
/// the first question, not a setting buried later. Getting this wrong is the
/// most likely reason a new install fails, so the screen checks the address is
/// really a SafeNest before it sends a password to it: a domain that resolves to
/// somebody else's website answers 200 perfectly happily, and "wrong password"
/// would be a lie in that case.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'pair_scan_screen.dart';
import 'two_factor_screen.dart';

import '../api.dart';
import '../discover.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/brand_logo.dart' show BrandLogo;

class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, required this.brand, this.onSignedIn});
  final Brand brand;
  final VoidCallback? onSignedIn;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _address = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _show = false;
  String? _error;

  /// Addresses this phone has signed in with before.
  ///
  /// The SAME computer usually has two — a home address on the wifi and a
  /// domain from anywhere else — and which one works depends on where you are
  /// standing. Remembering both and offering them as taps is the difference
  /// between moving between them freely and retyping an IP address from memory
  /// every time you get home.
  List<String> _known = const [];
  bool _finding = false;

  @override
  void initState() {
    super.initState();
    // Signing out keeps the address, so someone coming back does not have to
    // remember which computer is theirs.
    _address.text = context.read<Session>().homeAddress ?? '';
    _loadKnown();
  }

  Future<void> _loadKnown() async {
    final list = await Session.knownAddresses();
    if (mounted) setState(() => _known = list);
  }

  /// Sweep the wifi for the computer, so nobody has to know its IP.
  Future<void> _find() async {
    setState(() {
      _finding = true;
      _error = null;
    });
    try {
      final found = await Discover.onThisWifi();
      if (!mounted) return;
      if (found.isEmpty) {
        setState(() => _error =
            'Nothing found on this wifi. Check the computer is awake and on '
            'the same network — or type the address if you know it.');
      } else {
        setState(() => _address.text = found.first.url);
      }
    } finally {
      if (mounted) setState(() => _finding = false);
    }
  }

  @override
  void dispose() {
    _address.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context
          .read<Session>()
          .signIn(_address.text, _email.text, _password.text);
      widget.onSignedIn?.call();
    } on TwoFactorRequired catch (pending) {
      // Not a failure — half a sign-in. The password was accepted and the
      // server is holding a short-lived challenge; this screen stays put
      // underneath so that a cancelled or expired code lands back on it with
      // the address and email still filled in.
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => TwoFactorScreen(
          brand: widget.brand,
          pending: pending,
          onSignedIn: widget.onSignedIn,
        ),
      ));
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// "Scan QR code": the computer's Connect my phone window holds the address
  /// AND a one-time sign-in, so nothing below has to be typed.
  void _scan() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PairScanScreen(brand: widget.brand, onSignedIn: widget.onSignedIn),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final top = MediaQuery.paddingOf(context).top;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final busy = _busy || _finding;
    final removed = context.select<Session, bool>((s) => s.removedFromDevices);

    // Colourful Bold+ chips. Each carries its own ground and ink, so each
    // stays readable on either theme's page.
    final hintBg = dark ? const Color(0xFF3A2410) : const Color(0xFFFFF7ED);
    final hintLine = dark ? const Color(0xFF7C3A12) : const Color(0xFFFED7AA);
    final hintInk = dark ? const Color(0xFFFDBA74) : const Color(0xFF9A3412);
    final greenBg = dark ? const Color(0xFF0F2A1A) : const Color(0xFFF0FDF4);
    final greenLine = dark ? const Color(0xFF166534) : const Color(0xFFBBF7D0);
    final greenInk = dark ? const Color(0xFF86EFAC) : const Color(0xFF15803D);
    final softBg = dark ? const Color(0xFF1E2650) : const Color(0xFFEEF2FF);
    final softInk = dark ? const Color(0xFFA5B8FF) : const Color(0xFF1D4ED8);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: scheme.surface,
        body: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The masthead. Blue to indigo, the same band the computer's
              // Connect my phone window opens with, so the two halves of one
              // job look like one product.
              Container(
                padding: EdgeInsets.fromLTRB(24, top + 34, 24, 60),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF1D4ED8), Color(0xFF4F46E5)],
                  ),
                ),
                child: Column(children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: const [
                        BoxShadow(color: Color(0x33000000), blurRadius: 18, offset: Offset(0, 6)),
                      ],
                    ),
                    child: const BrandLogo(size: 64),
                  ),
                  const SizedBox(height: 14),
                  Text(widget.brand.name,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w700)),
                  if (widget.brand.tagline.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(widget.brand.tagline,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xE6FFFFFF), fontSize: 14, fontWeight: FontWeight.w600)),
                  ],
                  const SizedBox(height: 6),
                  const Text(
                    'Your photos and files stay on your own computer. '
                    'This app just talks to it.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xE6FFFFFF), fontSize: 14.5, height: 1.4),
                  ),
                ]),
              ),
              Transform.translate(
                offset: const Offset(0, -26),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Container(
                      padding: EdgeInsets.fromLTRB(22, 26, 22, 16 + bottom),
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Signed out because somebody removed this phone from
                          // the Signed-in devices list on another device. Said
                          // here, beside the way back in, not in a passing message.
                          if (removed) ...[
                            Container(
                              key: const Key('removed-notice'),
                              padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
                              decoration: BoxDecoration(
                                color: hintBg,
                                border: Border.all(color: hintLine),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Icon(Icons.mobile_off_outlined, size: 20, color: hintInk),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text('This phone was removed',
                                        style: TextStyle(color: hintInk, fontSize: 14.5, fontWeight: FontWeight.w700)),
                                    const SizedBox(height: 3),
                                    Text(
                                      'It was taken off your ${widget.brand.name}\'s signed-in devices, so it '
                                      'is signed out. To use it again, connect it with the QR code.',
                                      style: TextStyle(color: hintInk, fontSize: 13.5, height: 1.35),
                                    ),
                                  ]),
                                ),
                              ]),
                            ),
                            const SizedBox(height: 14),
                          ],
                          // SCANNING IS THE PRIMARY ACTION. The code carries the
                          // address and a one-time sign-in, so it answers the two
                          // questions this screen used to make people type: which
                          // computer is theirs, and what its password is.
                          SizedBox(
                            height: 58,
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFF1D4ED8),
                                foregroundColor: Colors.white,
                                elevation: 6,
                                shadowColor: const Color(0x661D4ED8),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                              ),
                              onPressed: busy ? null : _scan,
                              icon: const Icon(Icons.qr_code_scanner, size: 24),
                              label: const Text('Scan QR code',
                                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: hintBg,
                              border: Border.all(color: hintLine),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(children: [
                              Icon(Icons.desktop_windows_outlined, size: 18, color: hintInk),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text.rich(
                                  TextSpan(children: [
                                    const TextSpan(text: 'On your computer, click '),
                                    const TextSpan(
                                        text: 'Connect my phone', style: TextStyle(fontWeight: FontWeight.w700)),
                                    const TextSpan(text: ' to show the code.'),
                                  ]),
                                  style: TextStyle(color: hintInk, fontSize: 13.5, height: 1.35),
                                ),
                              ),
                            ]),
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            height: 50,
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                backgroundColor: greenBg,
                                foregroundColor: greenInk,
                                side: BorderSide(color: greenLine),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                              onPressed: busy ? null : _find,
                              icon: _finding
                                  ? SizedBox(
                                      width: 17,
                                      height: 17,
                                      child: CircularProgressIndicator(strokeWidth: 2.2, color: greenInk))
                                  : const Icon(Icons.wifi_find, size: 20),
                              label: Text(_finding ? 'Looking on this Wi-Fi…' : 'Find my computer on this Wi-Fi',
                                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                            ),
                          ),
                          const SizedBox(height: 18),
                          Row(children: [
                            Expanded(child: Divider(color: scheme.outlineVariant)),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              child: Text('or sign in by hand',
                                  style: TextStyle(
                                      fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant)),
                            ),
                            Expanded(child: Divider(color: scheme.outlineVariant)),
                          ]),
                          const SizedBox(height: 16),
                          TextField(
                            controller: _address,
                            keyboardType: TextInputType.url,
                            autocorrect: false,
                            decoration: const InputDecoration(
                              labelText: 'Address of your SafeNest',
                              hintText: 'safenest.example.com, or 192.168.0.170:8080',
                              prefixIcon: Icon(Icons.dns_outlined),
                            ),
                          ),

                          // The addresses this phone has used before, as taps. Home
                          // and away are usually two entries for one computer, and
                          // which works depends on where you are, so both are
                          // offered rather than the last one winning.
                          if (_known.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                for (final a in _known)
                                  ActionChip(
                                    avatar: Icon(
                                        a.contains('://192.168.') ||
                                                a.contains('://10.') ||
                                                a.contains('://172.')
                                            ? Icons.home_outlined
                                            : Icons.public,
                                        size: 16),
                                    label: Text(
                                      a.replaceFirst(RegExp(r'^https?://'), ''),
                                      style: const TextStyle(fontSize: 12.5),
                                    ),
                                    onPressed: () => setState(() => _address.text = a),
                                  ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 12),
                          TextField(
                            controller: _email,
                            keyboardType: TextInputType.emailAddress,
                            autocorrect: false,
                            decoration: const InputDecoration(
                              labelText: 'Email',
                              prefixIcon: Icon(Icons.person_outline),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _password,
                            obscureText: !_show,
                            onSubmitted: (_) => _busy ? null : _submit(),
                            decoration: InputDecoration(
                              labelText: 'Password',
                              prefixIcon: const Icon(Icons.lock_outline),
                              suffixIcon: IconButton(
                                tooltip: _show ? 'Hide password' : 'Show password',
                                icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
                                onPressed: () => setState(() => _show = !_show),
                              ),
                            ),
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 14),
                            Text(_error!, style: TextStyle(color: scheme.error)),
                          ],
                          const SizedBox(height: 18),
                          SizedBox(
                            height: 48,
                            child: TextButton(
                              style: TextButton.styleFrom(
                                backgroundColor: softBg,
                                foregroundColor: softInk,
                                disabledBackgroundColor: softBg.withValues(alpha: 0.6),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                              onPressed: _busy ? null : _submit,
                              child: _busy
                                  ? SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(strokeWidth: 2.4, color: softInk))
                                  : const Text('Sign in', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextButton.icon(
                            onPressed: () => showModalBottomSheet(
                              context: context,
                              showDragHandle: true,
                              isScrollControlled: true,
                              builder: (_) => const _AddressHelp(),
                            ),
                            icon: const Icon(Icons.help_outline, size: 18),
                            label: const Text('What address do I use?'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Which address to type, for someone who has just installed both halves.
///
/// Two answers, and the difference matters: at home the phone can reach the
/// computer directly, and from anywhere it cannot unless a web address has been
/// set up on the computer first. Getting this wrong is the most likely reason a
/// new install fails, and "cannot reach your SafeNest" does not distinguish
/// between a wrong address, a sleeping computer and a tunnel that was never
/// created.
class _AddressHelp extends StatelessWidget {
  const _AddressHelp();

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 28),
        children: [
          Text('What address do I use?',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 18),

          Container(
            padding: const EdgeInsets.all(14),
            margin: const EdgeInsets.only(bottom: 20),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              'Easiest: on the computer, click Connect my phone and tap Scan QR '
              'code here. The code carries the address and signs you in, so '
              'there is nothing to type.',
              style: small?.copyWith(
                  height: 1.45,
                  color: Theme.of(context).colorScheme.onPrimaryContainer),
            ),
          ),
          const _Step(
            n: 1,
            title: 'At home, on the same Wi-Fi',
            body: 'Use the computer’s own address on your network — it looks '
                'like 192.168.1.5:8080.\n\n'
                'Find it in SafeNest on that computer: Profile → Connect devices. '
                'The phone talks to it directly, which is the fastest way to '
                'back up photos and never leaves your house.',
          ),
          const _Step(
            n: 2,
            title: 'From anywhere — set a web address first',
            body: 'A home address only works at home. To reach your SafeNest '
                'from outside, open it on the computer and go to '
                'Profile → Connect devices → Web address.\n\n'
                'Pick a free address there, or use a domain of your own. It sets '
                'everything up for you and checks it opens from outside.',
          ),
          const _Step(
            n: 3,
            title: 'Then use that domain here',
            body: 'Type it as safenest.yourdomain.com — no https:// needed, the '
                'app adds it.\n\n'
                'Home addresses may use plain http because a computer on your '
                'own network cannot have a certificate. Anything on the internet '
                'is forced to https, so your password is never sent in the '
                'clear.',
          ),

          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              'Whichever you use, the computer running SafeNest has to be switched '
              'on — it is where everything of yours actually lives. If it sleeps, '
              'this app will say it cannot reach it, and that is the honest '
              'answer rather than showing you a stale copy.',
              style: small,
            ),
          ),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.n, required this.title, required this.body});
  final int n;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 13,
              backgroundColor: Theme.of(context).colorScheme.primaryContainer,
              child: Text('$n',
                  style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onPrimaryContainer)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 5),
                  Text(body,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(height: 1.5)),
                ],
              ),
            ),
          ],
        ),
      );
}
