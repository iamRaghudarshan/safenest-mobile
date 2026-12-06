/// Everything the app lock draws: the keypad, the lock screen over the whole
/// app, the privacy cover, and the pushed pages used to set, change and
/// confirm a PIN.
///
/// THE LOCK SCREEN SITS ABOVE THE NAVIGATOR (MaterialApp.builder), so every
/// pushed route is under it, not beside it. That placement has two
/// consequences handled here rather than discovered later:
///   * there is no Navigator or Overlay above it, so it uses its own keypad
///     instead of a TextField (no selection handles to need an Overlay) and an
///     inline confirmation instead of a dialog;
///   * the system back button would still reach the Navigator underneath and
///     pop the screen the person was on, so [LockLifecycleGuard] — placed
///     ABOVE MaterialApp, so its observer is registered before the
///     Navigator's — swallows back while the lock is up.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';
import '../widgets/brand_logo.dart';
import '../widgets/sn_name_dialog.dart';
import 'app_lock.dart';
import 'pin.dart';

// ------------------------------------------------------------------ guard

/// Feeds lifecycle changes to the lock and swallows back while it is up.
///
/// MUST wrap MaterialApp, not sit inside it: WidgetsBinding asks observers in
/// the order they registered, and the first to answer `didPopRoute` wins. A
/// widget's initState runs before its children's, so an observer registered
/// here is asked before the Navigator's.
class LockLifecycleGuard extends StatefulWidget {
  const LockLifecycleGuard({
    super.key,
    required this.lock,
    required this.active,
    required this.child,
  });

  final AppLock lock;

  /// Whether the lock applies at all right now — false while signed out.
  final bool Function() active;
  final Widget child;

  @override
  State<LockLifecycleGuard> createState() => _LockLifecycleGuardState();
}

class _LockLifecycleGuardState extends State<LockLifecycleGuard>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.lock.addListener(_onLock);
  }

  @override
  void dispose() {
    widget.lock.removeListener(_onLock);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool get _covering => widget.active() && widget.lock.locked;

  void _onLock() {
    // Nothing typed underneath may keep the keyboard up over the lock screen.
    if (_covering) FocusManager.instance.primaryFocus?.unfocus();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.active()) widget.lock.lifecycle(state);
  }

  @override
  Future<bool> didPopRoute() async => _covering;

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) => _covering;

  @override
  Widget build(BuildContext context) => widget.child;
}

// ------------------------------------------------------------------ layer

/// What MaterialApp.builder puts on top of the app: the lock screen, the
/// privacy cover, or nothing.
class LockLayer extends StatelessWidget {
  const LockLayer({
    super.key,
    required this.lock,
    required this.active,
    required this.onForgot,
    required this.child,
  });

  final AppLock lock;
  final bool active;

  /// Sign out and clear the phone — the answer to a forgotten PIN.
  final Future<void> Function() onForgot;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: lock,
      builder: (context, _) {
        // Until the settings have been read we cannot know whether the lock
        // is on, and the cost of guessing "off" is a frame of somebody's
        // records — so a signed-in app is covered until they are.
        final showLock = active && (!lock.loaded || lock.locked);
        final showShield = active && !showLock && lock.shielded;
        final covered = showLock || showShield;
        return Stack(children: [
          // Kept in the tree so nothing underneath loses its place, but
          // hidden from screen readers while covered — a lock that reads the
          // screen behind it aloud is not a lock.
          Positioned.fill(
            child: ExcludeSemantics(excluding: covered, child: child),
          ),
          if (showLock)
            Positioned.fill(
              child: lock.loaded
                  ? LockScreen(lock: lock, onForgot: onForgot)
                  : const PrivacyShield(),
            )
          else if (showShield)
            const Positioned.fill(child: PrivacyShield()),
        ]);
      },
    );
  }
}

/// The plain cover drawn while the app is not in front. Opaque, branded,
/// and nothing else — this is what the Recents thumbnail shows.
class PrivacyShield extends StatelessWidget {
  const PrivacyShield({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      key: const ValueKey('privacy-shield'),
      color: theme.scaffoldBackgroundColor,
      child: const Center(child: BrandLogo(size: 72)),
    );
  }
}

// -------------------------------------------------------------- lock screen

class LockScreen extends StatefulWidget {
  const LockScreen({super.key, required this.lock, required this.onForgot});
  final AppLock lock;
  final Future<void> Function() onForgot;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  bool _confirmForget = false;
  bool _forgetting = false;

  Future<void> _forget() async {
    setState(() => _forgetting = true);
    try {
      await widget.onForgot();
    } finally {
      if (mounted) setState(() => _forgetting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      key: const ValueKey('lock-screen'),
      color: theme.scaffoldBackgroundColor,
      child: SafeArea(
        child: _confirmForget
            ? _ForgetPanel(
                busy: _forgetting,
                onCancel: () => setState(() => _confirmForget = false),
                onConfirm: _forget,
              )
            : PinUnlockPanel(
                lock: widget.lock,
                title: 'SafeNest is locked',
                autoBiometric: true,
                onUnlocked: () {},
                footer: TextButton(
                  onPressed: () => setState(() => _confirmForget = true),
                  child: const Text('Forgot PIN?'),
                ),
              ),
      ),
    );
  }
}

class _ForgetPanel extends StatelessWidget {
  const _ForgetPanel({
    required this.busy,
    required this.onCancel,
    required this.onConfirm,
  });
  final bool busy;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: kDanger.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Icon(Icons.logout_rounded, color: kDanger),
            ),
            const SizedBox(height: 16),
            Text('Reset by signing out',
                style: theme.textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            Text(
              'A forgotten PIN cannot be recovered. Signing out removes the lock '
              'and everything this phone keeps offline. Anything not yet sent '
              'to your computer is sent first if it can be reached; whatever '
              'cannot be sent is deleted.\n\nYou then sign in again with your '
              'SafeNest password and can set a new PIN.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 22),
            Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center,
                children: [
              SnDialogButton(label: 'Cancel', onTap: busy ? null : onCancel),
              SnDialogButton(
                label: busy ? 'Signing out…' : 'Sign out',
                primary: true,
                tone: kDanger,
                onTap: busy ? null : onConfirm,
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------ unlock panel

/// Enter the current PIN (or use a fingerprint / face). Used by the lock
/// screen and by [PinEntryPage], so both count towards the same lockout.
class PinUnlockPanel extends StatefulWidget {
  const PinUnlockPanel({
    super.key,
    required this.lock,
    required this.onUnlocked,
    this.title = 'Enter your PIN',
    this.subtitle,
    this.footer,
    this.autoBiometric = false,
    this.biometricReason = 'Unlock SafeNest',
  });

  final AppLock lock;
  final VoidCallback onUnlocked;
  final String title;
  final String? subtitle;
  final Widget? footer;

  /// Raise the biometric prompt as soon as the panel appears.
  final bool autoBiometric;
  final String biometricReason;

  @override
  State<PinUnlockPanel> createState() => _PinUnlockPanelState();
}

class _PinUnlockPanelState extends State<PinUnlockPanel> {
  String _entry = '';
  String? _error;
  bool _checking = false;
  Timer? _tick;

  AppLock get _lock => widget.lock;

  @override
  void initState() {
    super.initState();
    _startTickIfLocked();
    if (widget.autoBiometric && _lock.useBiometrics) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Only while the app is actually in front: a prompt raised while
        // backgrounded comes back as a failure the person never caused.
        final state = WidgetsBinding.instance.lifecycleState;
        if (mounted && (state == null || state == AppLifecycleState.resumed)) {
          _biometric();
        }
      });
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _startTickIfLocked() {
    _tick?.cancel();
    if (_lock.lockoutRemaining() == Duration.zero) return;
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      if (_lock.lockoutRemaining() == Duration.zero) {
        t.cancel();
        _error = null;
      }
      setState(() {});
    });
  }

  Future<void> _biometric() async {
    if (_checking) return;
    final ok = await _lock.unlockWithBiometrics(reason: widget.biometricReason);
    if (ok && mounted) widget.onUnlocked();
  }

  void _digit(String d) {
    if (_checking || _lock.lockoutRemaining() > Duration.zero) return;
    if (_entry.length >= kPinMaxLength) return;
    HapticFeedback.selectionClick();
    setState(() {
      _entry += d;
      _error = null;
    });
    if (_entry.length == _lock.pinLength) _submit();
  }

  void _back() {
    if (_entry.isEmpty || _checking) return;
    setState(() => _entry = _entry.substring(0, _entry.length - 1));
  }

  Future<void> _submit() async {
    setState(() => _checking = true);
    final r = await _lock.submitPin(_entry);
    if (!mounted) return;
    setState(() {
      _checking = false;
      _entry = '';
      switch (r.result) {
        case PinCheck.ok:
          _error = null;
        case PinCheck.wrong:
          _error = r.triesLeft == 1
              ? 'Wrong PIN. 1 try left before a pause.'
              : 'Wrong PIN. ${r.triesLeft} tries left before a pause.';
        case PinCheck.lockedOut:
          _error = null;
      }
    });
    if (r.result == PinCheck.ok) {
      widget.onUnlocked();
    } else {
      HapticFeedback.heavyImpact();
      _startTickIfLocked();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wait = _lock.lockoutRemaining();
    final locked = wait > Duration.zero;
    final message = locked
        ? 'Too many wrong PINs. Try again in ${_fmt(wait)}.'
        : _error ?? widget.subtitle ?? 'Enter your PIN';
    return LayoutBuilder(builder: (context, box) {
      return SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const BrandLogo(size: 64),
                const SizedBox(height: 16),
                Text(widget.title,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text(
                  message,
                  key: const ValueKey('pin-message'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: (locked || _error != null)
                        ? kDanger
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 22),
                PinDots(length: _lock.pinLength, filled: _entry.length),
                const SizedBox(height: 26),
                PinKeypad(
                  enabled: !locked && !_checking,
                  onDigit: _digit,
                  onBackspace: _back,
                  leading: _lock.useBiometrics
                      ? _KeyIcon(
                          icon: Icons.fingerprint_rounded,
                          tooltip: 'Use fingerprint or face',
                          onTap: locked ? null : _biometric,
                        )
                      : null,
                ),
                if (widget.footer != null) ...[
                  const SizedBox(height: 12),
                  widget.footer!,
                ],
              ],
            ),
          ),
        ),
      );
    });
  }
}

String _fmt(Duration d) {
  final s = d.inSeconds + (d.inMilliseconds % 1000 > 0 ? 1 : 0);
  if (s >= 3600) return '${(s / 3600).ceil()} h';
  final m = s ~/ 60, r = s % 60;
  return m > 0 ? '$m:${r.toString().padLeft(2, '0')}' : '$r s';
}

// ------------------------------------------------------------- the keypad

class PinDots extends StatelessWidget {
  const PinDots({super.key, required this.length, required this.filled});
  final int length;
  final int filled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: '$filled of $length digits entered',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < length; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              margin: const EdgeInsets.symmetric(horizontal: 8),
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: i < filled ? kBrand : Colors.transparent,
                border: Border.all(
                    color: i < filled ? kBrand : theme.colorScheme.outline,
                    width: 2),
              ),
            ),
        ],
      ),
    );
  }
}

class PinKeypad extends StatelessWidget {
  const PinKeypad({
    super.key,
    required this.onDigit,
    required this.onBackspace,
    this.leading,
    this.enabled = true,
  });

  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;

  /// Bottom-left key: biometrics on the lock screen, Continue when setting.
  final Widget? leading;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    Widget key(String d) => _KeyDigit(digit: d, onTap: enabled ? () => onDigit(d) : null);
    Widget row(List<Widget> keys) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final k in keys)
                Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: k),
            ],
          ),
        );
    return Column(mainAxisSize: MainAxisSize.min, children: [
      row([key('1'), key('2'), key('3')]),
      row([key('4'), key('5'), key('6')]),
      row([key('7'), key('8'), key('9')]),
      row([
        leading ?? const SizedBox(width: _kKey, height: _kKey),
        key('0'),
        _KeyIcon(
          icon: Icons.backspace_outlined,
          tooltip: 'Delete',
          onTap: enabled ? onBackspace : null,
        ),
      ]),
    ]);
  }
}

const _kKey = 70.0;

class _KeyDigit extends StatelessWidget {
  const _KeyDigit({required this.digit, required this.onTap});
  final String digit;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return SizedBox(
      width: _kKey,
      height: _kKey,
      child: Material(
        color: dark
            ? Colors.white.withValues(alpha: 0.07)
            : kBrand.withValues(alpha: 0.06),
        shape: const CircleBorder(),
        child: InkWell(
          key: ValueKey('pin-key-$digit'),
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Center(
            child: Text(digit,
                style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurface
                        .withValues(alpha: onTap == null ? 0.35 : 1))),
          ),
        ),
      ),
    );
  }
}

class _KeyIcon extends StatelessWidget {
  const _KeyIcon({required this.icon, required this.tooltip, this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: _kKey,
      height: _kKey,
      child: Semantics(
        button: true,
        label: tooltip,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Icon(icon,
              size: 28,
              color: Theme.of(context)
                  .colorScheme
                  .onSurfaceVariant
                  .withValues(alpha: onTap == null ? 0.35 : 1)),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------ pushed pages

/// Ask for the current PIN (or biometric) on a pushed page. True when given.
///
/// For the vault, and for the settings that must not change without the PIN:
/// turning the lock off and changing the PIN.
Future<bool> confirmWithLock(
  BuildContext context,
  AppLock lock, {
  String title = 'Enter your PIN',
  String? subtitle,
  String reason = 'Confirm it is you',
}) async {
  final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => PinEntryPage(
        lock: lock, title: title, subtitle: subtitle, reason: reason),
  ));
  return ok == true;
}

class PinEntryPage extends StatelessWidget {
  const PinEntryPage({
    super.key,
    required this.lock,
    required this.title,
    this.subtitle,
    this.reason = 'Confirm it is you',
  });
  final AppLock lock;
  final String title;
  final String? subtitle;
  final String reason;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: 'Cancel',
          onPressed: () => Navigator.of(context).pop(false),
        ),
      ),
      body: PinUnlockPanel(
        lock: lock,
        title: title,
        subtitle: subtitle,
        autoBiometric: true,
        biometricReason: reason,
        onUnlocked: () => Navigator.of(context).pop(true),
      ),
    );
  }
}

/// Have a new PIN typed twice. Returns it, or null if they backed out.
Future<String?> chooseNewPin(BuildContext context, {String? intro}) {
  return Navigator.of(context).push<String>(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => PinSetupPage(intro: intro),
  ));
}

class PinSetupPage extends StatefulWidget {
  const PinSetupPage({super.key, this.intro});
  final String? intro;

  @override
  State<PinSetupPage> createState() => _PinSetupPageState();
}

class _PinSetupPageState extends State<PinSetupPage> {
  String _entry = '';
  String? _first;
  String? _error;

  bool get _confirming => _first != null;

  void _digit(String d) {
    if (_entry.length >= kPinMaxLength) return;
    HapticFeedback.selectionClick();
    setState(() {
      _entry += d;
      _error = null;
    });
    // Confirming: the length is known, so finish the moment it is reached.
    if (_confirming && _entry.length == _first!.length) _next();
  }

  void _back() {
    if (_entry.isEmpty) return;
    setState(() => _entry = _entry.substring(0, _entry.length - 1));
  }

  void _next() {
    if (!_confirming) {
      final problem = pinProblem(_entry);
      if (problem != null) {
        setState(() {
          _error = problem;
          _entry = '';
        });
        return;
      }
      setState(() {
        _first = _entry;
        _entry = '';
      });
      return;
    }
    if (_entry == _first) {
      Navigator.of(context).pop(_entry);
    } else {
      HapticFeedback.heavyImpact();
      setState(() {
        _error = 'Those did not match. Start again.';
        _first = null;
        _entry = '';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canContinue = !_confirming && _entry.length >= kPinMinLength;
    final message = _error ??
        (_confirming
            ? 'Type it once more to confirm.'
            : widget.intro ?? 'Choose 4 to 6 digits.');
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: 'Cancel',
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: LayoutBuilder(builder: (context, box) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: kBrand.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Icon(Icons.lock_outline_rounded, color: kBrand),
                  ),
                  const SizedBox(height: 16),
                  Text(_confirming ? 'Confirm your PIN' : 'Choose a PIN',
                      style: theme.textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Text(message,
                      key: const ValueKey('pin-message'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                          color: _error != null
                              ? kDanger
                              : theme.colorScheme.onSurfaceVariant)),
                  const SizedBox(height: 22),
                  PinDots(
                    length: _confirming
                        ? _first!.length
                        : (_entry.length < kPinMinLength
                            ? kPinMinLength
                            : _entry.length),
                    filled: _entry.length,
                  ),
                  const SizedBox(height: 26),
                  PinKeypad(
                    onDigit: _digit,
                    onBackspace: _back,
                    leading: _confirming
                        ? null
                        : _KeyIcon(
                            icon: Icons.check_circle_rounded,
                            tooltip: 'Continue',
                            onTap: canContinue ? _next : null,
                          ),
                  ),
                ],
              ),
            ),
          ),
        );
      }),
    );
  }
}

/// After a PIN is first set: offer fingerprint / face when the phone has one.
Future<void> offerBiometrics(BuildContext context, AppLock lock) async {
  if (!lock.biometricAvailable || lock.useBiometrics) return;
  final yes = await showSnConfirm(
    context,
    title: 'Use fingerprint or face?',
    message: 'Unlock SafeNest with the fingerprint or face already set up on '
        'this phone. Your PIN still works, and is still needed if it fails.',
    confirmLabel: 'Use it',
    cancelLabel: 'Not now',
    danger: false,
  );
  if (yes) await lock.setBiometrics(true);
}

/// The whole "turn the lock on" flow: choose a PIN, enable, offer biometrics.
/// Returns whether the lock is now on.
Future<bool> setUpAppLock(BuildContext context, AppLock lock,
    {String? intro}) async {
  final pin = await chooseNewPin(context, intro: intro);
  if (pin == null) return false;
  await lock.enable(pin);
  if (context.mounted) await offerBiometrics(context, lock);
  return true;
}
