/// The second half of a sign-in, for accounts that ask for a code.
///
/// The app used to refuse these outright — "not supported in the phone app
/// yet" — which meant that turning on two-step sign-in anywhere locked you out
/// of the phone, including on the owner's own account.
///
/// The server names the methods it will take, in the order to offer them
/// (backend/app/routers/auth.py `_methods`): "totp" (an authenticator app),
/// "email" (a code we ask it to send) and "recovery" (always). Each is sent
/// with its `method`, so a wrong recovery code is not also tried as a TOTP.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../session.dart';
import '../theme.dart';

const _labels = {
  'totp': 'Authenticator app',
  'email': 'Email me a code',
  'recovery': 'Recovery code',
};

class TwoFactorScreen extends StatefulWidget {
  const TwoFactorScreen({
    super.key,
    required this.brand,
    required this.pending,
    this.onSignedIn,
  });

  final Brand brand;
  final TwoFactorRequired pending;
  final VoidCallback? onSignedIn;

  @override
  State<TwoFactorScreen> createState() => _TwoFactorScreenState();
}

class _TwoFactorScreenState extends State<TwoFactorScreen> {
  final _code = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false;
  String? _error;

  late final List<String> _methods;
  late String _method;

  // Email state.
  bool _emailSent = false;
  bool _sending = false;
  String? _emailHint;
  int _resendIn = 0;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _methods = [
      for (final m in widget.pending.methods)
        if (_labels.containsKey(m)) m,
    ];
    if (_methods.isEmpty) _methods.add('totp');
    _method = _methods.first;
    _emailHint = widget.pending.emailHint;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      // Email first means email is the account's way in: send it at once
      // rather than making somebody find a button for the only thing they can
      // do on this screen.
      if (_method == 'email' && !widget.pending.emailUnavailable) _sendEmail();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _code.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool get _isRecovery => _method == 'recovery';

  void _choose(String m) {
    if (m == _method || _busy) return;
    setState(() {
      _method = m;
      _code.clear();
      _error = null;
    });
    _focus.requestFocus();
    if (m == 'email' && !_emailSent && !widget.pending.emailUnavailable) {
      _sendEmail();
    }
  }

  void _startCountdown(int seconds) {
    _tick?.cancel();
    setState(() => _resendIn = seconds);
    if (seconds <= 0) return;
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _resendIn = _resendIn > 0 ? _resendIn - 1 : 0);
      if (_resendIn <= 0) t.cancel();
    });
  }

  /// The challenge is single-use and short-lived; once the server says it has
  /// expired there is nothing on this screen left to retry against.
  void _backToPassword(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).maybePop();
    messenger?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _sendEmail() async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final out = await context.read<Session>().sendTwoFactorEmail(
            url: widget.pending.url,
            challenge: widget.pending.challenge,
          );
      if (!mounted) return;
      setState(() {
        _emailSent = true;
        _sending = false;
        _emailHint = (out['email_hint'] as String?) ?? _emailHint;
      });
      _startCountdown((out['resend_in'] as num?)?.toInt() ?? 60);
    } on ApiError catch (e) {
      if (!mounted) return;
      if (e.status == 401) return _backToPassword(e.message);
      setState(() {
        _sending = false;
        _error = e.message;
      });
      // A 429 says how long to wait in its sentence; holding the button for
      // a minute stops somebody hammering a limit they have already hit.
      if (e.status == 429) _startCountdown(60);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = '$e';
      });
    }
  }

  Future<void> _submit() async {
    final code = _code.text.trim();
    if (code.isEmpty) {
      setState(() => _error = _isRecovery
          ? 'Type one of your recovery codes.'
          : _method == 'email'
              ? 'Type the code from the email.'
              : 'Type the code from your authenticator app.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.read<Session>().completeTwoFactor(
            url: widget.pending.url,
            challenge: widget.pending.challenge,
            code: code,
            method: _method,
          );
      widget.onSignedIn?.call();
      if (mounted) Navigator.of(context).maybePop();
    } on ApiError catch (e) {
      if (!mounted) return;
      if (e.status == 401 && e.message.toLowerCase().contains('expired')) {
        return _backToPassword(e.message);
      }
      setState(() {
        _error = e.message;
        _busy = false;
      });
      _code.clear();
      _focus.requestFocus();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _busy = false;
      });
    }
  }

  String get _title => switch (_method) {
        'recovery' => 'Use a recovery code',
        'email' => 'Check your email',
        _ => 'Enter your code',
      };

  String get _explain {
    switch (_method) {
      case 'recovery':
        return 'One of the codes you saved when you turned on two-step '
            'sign-in. Each one works once.';
      case 'email':
        if (widget.pending.emailUnavailable) {
          return 'This server cannot send email right now. Use another way '
              'in, or try again later.';
        }
        final to = _emailHint == null ? 'your email' : _emailHint!;
        return _emailSent
            ? 'We sent a 6-digit code to $to. It works for 10 minutes.'
            : _sending
                ? 'Sending a code to $to…'
                : 'We will send a 6-digit code to $to.';
      default:
        return 'Your password was right. Open your authenticator app and '
            'type the six digits it shows for SafeNest.';
    }
  }

  IconData _iconFor(String m) => switch (m) {
        'email' => Icons.mail_outline,
        'recovery' => Icons.vpn_key_outlined,
        _ => Icons.phonelink_lock_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.skin;

    return Scaffold(
      appBar: AppBar(title: const Text('One more step')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
          children: [
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: t.brand.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(t.radius),
              ),
              child: Icon(_iconFor(_method), color: t.brand, size: 28),
            ),
            const SizedBox(height: 18),
            Text(
              _title,
              style: theme.textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              _explain,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            if (_methods.length > 1) ...[
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final m in _methods)
                    ChoiceChip(
                      key: ValueKey('2fa-method-$m'),
                      avatar: Icon(_iconFor(m), size: 18),
                      label: Text(_labels[m]!),
                      selected: m == _method,
                      onSelected: _busy ? null : (_) => _choose(m),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 22),
            TextField(
              key: const ValueKey('2fa-code'),
              controller: _code,
              focusNode: _focus,
              autofocus: true,
              enabled: !_busy,
              // A recovery code is not six digits, so the keyboard and the
              // length limit both change with the mode.
              keyboardType:
                  _isRecovery ? TextInputType.text : TextInputType.number,
              textInputAction: TextInputAction.done,
              autofillHints:
                  _isRecovery ? null : const [AutofillHints.oneTimeCode],
              inputFormatters: _isRecovery
                  ? null
                  : [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
              style: _isRecovery
                  ? null
                  : const TextStyle(
                      fontSize: 26, letterSpacing: 8, fontWeight: FontWeight.w700),
              textAlign: _isRecovery ? TextAlign.start : TextAlign.center,
              decoration: InputDecoration(
                hintText: _isRecovery ? 'Recovery code' : '000000',
                errorText: _error,
                errorMaxLines: 3,
                prefixIcon:
                    Icon(_isRecovery ? Icons.vpn_key_outlined : Icons.pin_outlined),
              ),
              onChanged: (v) {
                if (_error != null) setState(() => _error = null);
                // Six digits is the whole answer — submit on the last one.
                if (!_isRecovery && v.length == 6 && !_busy) _submit();
              },
              onSubmitted: (_) => _busy ? null : _submit(),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Sign in'),
            ),
            if (_method == 'email' && !widget.pending.emailUnavailable) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                key: const ValueKey('2fa-resend'),
                onPressed: (_sending || _resendIn > 0 || _busy)
                    ? null
                    : _sendEmail,
                icon: const Icon(Icons.refresh_rounded),
                label: Text(_resendIn > 0
                    ? 'Resend in ${_resendIn}s'
                    : _emailSent
                        ? 'Resend code'
                        : 'Send code'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
