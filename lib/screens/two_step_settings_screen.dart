/// Profile → Two-step sign-in. The phone's copy of the web app's 2FA settings.
///
/// Every change here re-asks for the password (or proves an emailed code), and
/// every one that retires other sessions hands this phone a fresh token
/// (`adopt_token: true`) which is stored at once — otherwise the next request
/// would be a 401 and a sign-out with no reason given.
///
/// Wrong passwords answer 403, wrong codes 422; both come back as the server's
/// sentence and are shown inside the dialog that asked, so a typo costs a
/// retype, not the whole flow.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../api.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/sn_name_dialog.dart' show showSnConfirm;
import 'profile_screen.dart' show SettingsGroup, SettingsRow;

class TwoStepSettingsScreen extends StatefulWidget {
  const TwoStepSettingsScreen({super.key});

  @override
  State<TwoStepSettingsScreen> createState() => _TwoStepSettingsScreenState();
}

class _TwoStepSettingsScreenState extends State<TwoStepSettingsScreen> {
  Map<String, dynamic>? _s;
  String? _loadError;
  bool _busy = false;

  Session get _session => context.read<Session>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final out = await _session.api.get('/api/auth/2fa');
      if (!mounted) return;
      setState(() {
        _s = out is Map ? Map<String, dynamic>.from(out) : <String, dynamic>{};
        _loadError = null;
      });
    } on ApiError catch (e) {
      if (mounted) setState(() => _loadError = e.message);
    } catch (e) {
      if (mounted) setState(() => _loadError = '$e');
    }
  }

  bool get _totp => _s?['totp'] == true || _s?['enabled'] == true;
  bool get _email => _s?['email'] == true;
  bool get _emailAvailable => _s?['email_available'] == true;
  bool get _any => _s?['any'] == true || _totp || _email;
  int get _left => (_s?['recovery_left'] as num?)?.toInt() ?? 0;

  void _say(String msg) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(msg)));
  }

  /// POST, store any re-issued token, and hand the reply back.
  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body) async {
    final out = await _session.api.post(path, body);
    final map = out is Map ? Map<String, dynamic>.from(out) : <String, dynamic>{};
    await _session.adoptToken(map['token'] as String?);
    return map;
  }

  List<String> _codesOf(Map<String, dynamic> out) =>
      [for (final c in (out['recovery_codes'] as List? ?? const [])) '$c'];

  // ---------------------------------------------------------- authenticator

  Future<void> _setUpTotp() async {
    setState(() => _busy = true);
    Map<String, dynamic> setup;
    try {
      final out = await _session.api.post('/api/auth/2fa/setup', {});
      setup = out is Map ? Map<String, dynamic>.from(out) : {};
    } on ApiError catch (e) {
      if (mounted) setState(() => _busy = false);
      _say(e.message);
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    final secret = '${setup['secret'] ?? ''}';
    final uri = setup['uri'] as String?;

    final codes = await showDialog<List<String>>(
      context: context,
      builder: (_) => _FormDialog(
        title: 'Set up an authenticator app',
        icon: Icons.phonelink_lock_outlined,
        intro: _SecretBox(secret: secret, uri: uri),
        fields: const [
          _Field('code', 'Code from the app', digits: true),
          _Field('password', 'Your password', obscure: true),
        ],
        cta: 'Turn on',
        submit: (v) async {
          final out = await _post('/api/auth/2fa/enable', {
            'code': v['code'],
            'password': v['password'],
            'adopt_token': true,
          });
          return _codesOf(out);
        },
      ),
    );
    if (codes == null || !mounted) return;
    await _load();
    if (!mounted) return;
    await _showRecoveryCodes(codes);
  }

  Future<void> _turnOffTotp() async {
    final ok = await showSnConfirm(
      context,
      title: 'Turn off the authenticator app?',
      message: _email
          ? 'Email codes stay on, so signing in will still need a code.'
          : 'Signing in will need only your password. Other devices are signed out.',
      confirmLabel: 'Continue',
    );
    if (!ok || !mounted) return;
    final done = await _askPassword(
      title: 'Turn off the authenticator app',
      path: '/api/auth/2fa/disable',
    );
    if (done != null && mounted) {
      _say('Authenticator app turned off');
      await _load();
    }
  }

  // ------------------------------------------------------------------ email

  Future<void> _turnOnEmail() async {
    final hint = _s?['email_hint'] as String?;
    // Step one: the password, which also sends the code.
    final sent = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _FormDialog(
        title: 'Turn on email codes',
        icon: Icons.mail_outline,
        message: 'We will email a code to ${hint ?? 'your address'} to make sure '
            'it arrives.',
        fields: const [_Field('password', 'Your password', obscure: true)],
        cta: 'Send code',
        submit: (v) => _session.api
            .post('/api/auth/2fa/email/start', {'password': v['password']})
            .then((o) => o is Map ? Map<String, dynamic>.from(o) : <String, dynamic>{}),
      ),
    );
    if (sent == null || !mounted) return;
    final to = (sent['email_hint'] as String?) ?? hint ?? 'your email';
    // Step two: the code that arrived.
    final codes = await showDialog<List<String>>(
      context: context,
      builder: (_) => _FormDialog(
        title: 'Check your email',
        icon: Icons.mark_email_read_outlined,
        message: 'Type the 6-digit code we sent to $to.',
        fields: const [_Field('code', 'Code', digits: true)],
        cta: 'Turn on',
        submit: (v) async {
          final out = await _post('/api/auth/2fa/email/enable',
              {'code': v['code'], 'adopt_token': true});
          return _codesOf(out);
        },
      ),
    );
    if (codes == null || !mounted) return;
    await _load();
    if (!mounted) return;
    if (codes.isNotEmpty) await _showRecoveryCodes(codes);
  }

  Future<void> _turnOffEmail() async {
    final done = await _askPassword(
      title: 'Turn off email codes',
      message: _totp
          ? 'The authenticator app stays on.'
          : 'Signing in will need only your password. Other devices are signed out.',
      path: '/api/auth/2fa/email/disable',
    );
    if (done != null && mounted) {
      _say('Email codes turned off');
      await _load();
    }
  }

  // --------------------------------------------------------------- recovery

  Future<void> _newRecoveryCodes() async {
    final out = await _askPassword(
      title: 'New recovery codes',
      message: 'Your old codes stop working, and other devices are signed out.',
      path: '/api/auth/2fa/recovery/new',
      cta: 'Make new codes',
    );
    if (out == null || !mounted) return;
    await _load();
    if (!mounted) return;
    await _showRecoveryCodes(_codesOf(out));
  }

  /// Password dialog that posts `{password, adopt_token}` to [path].
  Future<Map<String, dynamic>?> _askPassword({
    required String title,
    required String path,
    String? message,
    String cta = 'Turn off',
  }) =>
      showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => _FormDialog(
          title: title,
          icon: Icons.lock_outline,
          message: message,
          fields: const [_Field('password', 'Your password', obscure: true)],
          cta: cta,
          submit: (v) =>
              _post(path, {'password': v['password'], 'adopt_token': true}),
        ),
      );

  Future<void> _showRecoveryCodes(List<String> codes) => showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _RecoveryCodesDialog(codes: codes),
      );

  @override
  Widget build(BuildContext context) {
    final t = context.skin;
    final s = _s;
    return Scaffold(
      appBar: AppBar(title: const Text('Two-step sign-in')),
      body: s == null
          ? Center(
              child: _loadError == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(_loadError!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        TextButton(onPressed: _load, child: const Text('Try again')),
                      ]),
                    ))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 12),
                children: [
                  SettingsGroup(
                    title: 'Ways to prove it is you',
                    footer: 'After your password, signing in asks for a code from '
                        'one of these. Changing them signs out your other devices.',
                    children: [
                      SettingsRow(
                        key: const ValueKey('2fa-totp-row'),
                        icon: Icons.phonelink_lock_outlined,
                        tint: t.brand,
                        label: 'Authenticator app',
                        value: _totp ? 'On' : 'Off',
                        onTap: _busy ? null : (_totp ? _turnOffTotp : _setUpTotp),
                      ),
                      SettingsRow(
                        key: const ValueKey('2fa-email-row'),
                        icon: Icons.mail_outline,
                        tint: t.brand,
                        label: 'Email codes',
                        value: _email
                            ? 'On'
                            : _emailAvailable
                                ? 'Off'
                                : 'This server cannot send email',
                        onTap: _busy
                            ? null
                            : _email
                                ? _turnOffEmail
                                : _emailAvailable
                                    ? _turnOnEmail
                                    : null,
                      ),
                    ],
                  ),
                  if (_any)
                    SettingsGroup(
                      title: 'Recovery codes',
                      footer: 'For when you cannot get a code any other way. '
                          'Each works once.',
                      children: [
                        SettingsRow(
                          key: const ValueKey('2fa-recovery-row'),
                          icon: Icons.vpn_key_outlined,
                          tint: t.brand,
                          label: 'New recovery codes',
                          value: '$_left left',
                          onTap: _busy ? null : _newRecoveryCodes,
                        ),
                      ],
                    ),
                ],
              ),
            ),
    );
  }
}

// ------------------------------------------------------------------ dialogs

class _Field {
  const _Field(this.key, this.label, {this.obscure = false, this.digits = false});
  final String key;
  final String label;
  final bool obscure;
  final bool digits;
}

/// A small form dialog that runs [submit] itself and shows the server's
/// sentence inline on failure. Pops with whatever [submit] returned.
class _FormDialog<T> extends StatefulWidget {
  const _FormDialog({
    required this.title,
    required this.fields,
    required this.submit,
    required this.cta,
    this.icon,
    this.message,
    this.intro,
  });

  final String title;
  final String? message;
  final Widget? intro;
  final IconData? icon;
  final List<_Field> fields;
  final String cta;
  final Future<T> Function(Map<String, String> values) submit;

  @override
  State<_FormDialog<T>> createState() => _FormDialogState<T>();
}

class _FormDialogState<T> extends State<_FormDialog<T>> {
  late final Map<String, TextEditingController> _c = {
    for (final f in widget.fields) f.key: TextEditingController(),
  };
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _go() async {
    final values = {for (final e in _c.entries) e.key: e.value.text.trim()};
    if (values.values.any((v) => v.isEmpty)) {
      setState(() => _error = 'Fill in every box.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final out = await widget.submit(values);
      if (mounted) Navigator.of(context).pop(out);
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.skin;
    return AlertDialog(
      icon: widget.icon == null ? null : Icon(widget.icon, color: t.brand),
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.message != null) ...[
              Text(widget.message!,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              const SizedBox(height: 12),
            ],
            if (widget.intro != null) ...[widget.intro!, const SizedBox(height: 12)],
            for (final (i, f) in widget.fields.indexed) ...[
              TextField(
                key: ValueKey('2fa-field-${f.key}'),
                controller: _c[f.key],
                autofocus: i == 0,
                enabled: !_busy,
                obscureText: f.obscure,
                keyboardType: f.digits ? TextInputType.number : null,
                autofillHints: f.digits
                    ? const [AutofillHints.oneTimeCode]
                    : f.obscure
                        ? const [AutofillHints.password]
                        : null,
                inputFormatters: f.digits
                    ? [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(6),
                      ]
                    : null,
                textInputAction: i == widget.fields.length - 1
                    ? TextInputAction.done
                    : TextInputAction.next,
                onSubmitted: i == widget.fields.length - 1 ? (_) => _go() : null,
                decoration: InputDecoration(labelText: f.label),
              ),
              const SizedBox(height: 10),
            ],
            if (_error != null)
              Text(_error!,
                  key: const ValueKey('2fa-dialog-error'),
                  style: TextStyle(color: theme.colorScheme.error)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _go,
          child: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Text(widget.cta),
        ),
      ],
    );
  }
}

class _SecretBox extends StatelessWidget {
  const _SecretBox({required this.secret, this.uri});
  final String secret;
  final String? uri;

  String get _grouped => secret
      .replaceAllMapped(RegExp(r'.{4}'), (m) => '${m[0]} ')
      .trim();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    void copy(String text, String what) {
      Clipboard.setData(ClipboardData(text: text));
      messenger?.showSnackBar(SnackBar(content: Text('$what copied')));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'In your authenticator app, add an account and type this key '
          '(or copy it and paste it in). Then type the 6-digit code it shows.',
          style: theme.textTheme.bodyMedium
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(children: [
            Expanded(
              child: SelectableText(
                _grouped,
                key: const ValueKey('2fa-secret'),
                style: const TextStyle(
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1),
              ),
            ),
            IconButton(
              tooltip: 'Copy key',
              icon: const Icon(Icons.copy_rounded, size: 20),
              onPressed: () => copy(secret, 'Key'),
            ),
          ]),
        ),
        if (uri != null && uri!.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => copy(uri!, 'Setup link'),
              icon: const Icon(Icons.link_rounded, size: 18),
              label: const Text('Copy setup link'),
            ),
          ),
      ],
    );
  }
}

class _RecoveryCodesDialog extends StatelessWidget {
  const _RecoveryCodesDialog({required this.codes});
  final List<String> codes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = codes.join('\n');
    return AlertDialog(
      icon: const Icon(Icons.vpn_key_outlined),
      title: const Text('Save your recovery codes'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'This is the only time they are shown. Each one signs you in '
              'once if you cannot get a code.',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: SelectableText(
                text,
                key: const ValueKey('2fa-recovery-codes'),
                style: const TextStyle(
                    fontFamily: 'monospace', fontWeight: FontWeight.w600, height: 1.6),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: text));
            ScaffoldMessenger.maybeOf(context)
                ?.showSnackBar(const SnackBar(content: Text('Codes copied')));
          },
          icon: const Icon(Icons.copy_rounded, size: 18),
          label: const Text('Copy'),
        ),
        TextButton.icon(
          onPressed: () => SharePlus.instance
              .share(ShareParams(text: 'SafeNest recovery codes\n\n$text'))
              .catchError((_) => ShareResult.unavailable),
          icon: const Icon(Icons.ios_share_rounded, size: 18),
          label: const Text('Share'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('I saved them'),
        ),
      ],
    );
  }
}
