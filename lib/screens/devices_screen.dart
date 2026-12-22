/// Profile › Account & security › Signed-in devices.
///
/// Every phone and browser signed in to this account (backend signins.py,
/// /api/signins), and a way to sign any one of them out without touching the
/// rest. Before this the only lever was changing the password, which signs out
/// everything at once and cannot say what was signed in to begin with. The
/// computer has the same list under Profile › Connect devices.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../session.dart';
import '../theme.dart';
import 'profile_screen.dart' show SettingsGroup;

/// One row of /api/signins, in the server's own words.
class SignedInDevice {
  SignedInDevice.fromJson(Map<String, dynamic> j)
      : id = (j['id'] as num?)?.toInt() ?? 0,
        name = '${j['name'] ?? 'Device'}',
        kind = '${j['kind'] ?? 'computer'}',
        system = '${j['system'] ?? ''}',
        app = '${j['app'] ?? ''}',
        how = '${j['how'] ?? ''}',
        since = '${j['since'] ?? ''}',
        seen = '${j['seen'] ?? ''}',
        network = '${j['network'] ?? ''}',
        active = j['active'] == true,
        current = j['current'] == true;

  final int id;
  final String name;

  /// "phone", "tablet" or "computer".
  final String kind;
  final String system;
  final String app;
  final String how;
  final String since;
  final String seen;
  final String network;
  final bool active;
  final bool current;

  bool get handheld => kind != 'computer';

  /// "Connected by QR code · 22 Dec 2026 · Android 14 · App 2.0.15"
  String get detail => [how, since, system, if (app.isNotEmpty) 'App $app']
      .where((s) => s.isNotEmpty)
      .join(' · ');

  /// "Active now · Home Wi-Fi"
  String get lastSeen =>
      [seen, network].where((s) => s.isNotEmpty).join(' · ');
}

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key, this.appName = 'SafeNest'});
  final String appName;

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  List<SignedInDevice>? _devices;
  int _others = 0;
  String? _err;

  /// The computer runs a SafeNest from before this list existed.
  bool _old = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final out = await context.read<Session>().api.get('/api/signins');
      if (!mounted) return;
      final m = out is Map ? out : const {};
      setState(() {
        _devices = ((m['devices'] as List?) ?? const [])
            .whereType<Map>()
            .map((d) => SignedInDevice.fromJson(Map<String, dynamic>.from(d)))
            .toList();
        _others = (m['others'] as num?)?.toInt() ?? 0;
        _err = null;
        _old = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        // FastAPI's own "Not Found" is a route that does not exist yet.
        _old = e.status == 404 && e.message == 'Not Found';
        _err = _old ? null : e.message;
      });
    }
  }

  Future<void> _remove(SignedInDevice d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => _Confirm(
        title: 'Remove ${d.name}?',
        body: 'It is signed out right away. To use it again, '
            '${d.handheld ? 'it has to scan the QR code on your computer' : 'someone has to sign in on it with your password'}. '
            'Nothing on your computer is deleted.',
        facts: [d.detail, if (d.lastSeen.isNotEmpty) d.lastSeen],
        action: 'Remove',
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final api = context.read<Session>().api;
    setState(() => _busy = true);
    try {
      await api.delete('/api/signins/${d.id}');
      messenger.showSnackBar(SnackBar(content: Text('${d.name} is signed out')));
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) await _load();
  }

  Future<void> _signOutOthers() async {
    final n = _others;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => _Confirm(
        title: 'Sign out all other devices?',
        body: '${n == 1 ? 'The other device is' : 'All $n other devices are'} '
            'signed out right away. This phone stays signed in. Each can come '
            'back by signing in with your password, or a phone by scanning the '
            'QR code.',
        action: n == 1 ? 'Sign out 1 device' : 'Sign out $n devices',
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final session = context.read<Session>();
    setState(() => _busy = true);
    try {
      final out = await session.api.post('/api/signins/sign-out-others');
      // This phone's old token is retired with the others, so the new one
      // is kept at once, or the next request would sign this phone out too.
      await session.adoptToken(out is Map ? out['token'] as String? : null);
      final gone = out is Map ? (out['signed_out'] as num?)?.toInt() ?? n : n;
      messenger.showSnackBar(SnackBar(
          content: Text(gone == 1 ? '1 device signed out' : '$gone devices signed out')));
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final devices = _devices;
    return Scaffold(
      appBar: AppBar(title: const Text('Signed-in devices')),
      body: _old
          ? const _Message(
              icon: Icons.system_update_alt,
              text: 'Update SafeNest on your computer to see and remove the '
                  'devices signed in to it.')
          : devices == null
              ? (_err == null
                  ? const Center(child: CircularProgressIndicator())
                  : _Message(
                      icon: Icons.cloud_off_outlined,
                      text: _err!,
                      onRetry: _load))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(0, 12, 0, 24),
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
                        child: Text(
                          'Everything signed in to your ${widget.appName}. '
                          "Remove anything you don't recognise.",
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      SettingsGroup(
                        title: devices.length == 1
                            ? '1 device'
                            : '${devices.length} devices',
                        children: [
                          for (var i = 0; i < devices.length; i++) ...[
                            if (i > 0) const Divider(height: 1, indent: 58),
                            _DeviceRow(
                              key: ValueKey('device-${devices[i].id}'),
                              device: devices[i],
                              onRemove: _busy ? null : () => _remove(devices[i]),
                            ),
                          ],
                        ],
                      ),
                      if (_others > 0)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
                          child: OutlinedButton.icon(
                            key: const Key('sign-out-others'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: kDanger,
                              side: BorderSide(color: kDanger.withValues(alpha: 0.45)),
                              minimumSize: const Size.fromHeight(48),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(kRadiusSm)),
                            ),
                            onPressed: _busy ? null : _signOutOthers,
                            icon: const Icon(Icons.logout, size: 19),
                            label: Text('Sign out all other devices ($_others)',
                                style: const TextStyle(fontWeight: FontWeight.w700)),
                          ),
                        ),
                      const _AddPhoneHint(),
                    ],
                  ),
                ),
    );
  }
}

class _DeviceRow extends StatelessWidget {
  const _DeviceRow({super.key, required this.device, this.onRemove});
  final SignedInDevice device;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final d = device;
    final tint = d.handheld ? const Color(0xFF6D28D9) : kBrand;
    final small = theme.textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          height: 32,
          width: 32,
          decoration: BoxDecoration(
            color: tint.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(
              d.handheld ? Icons.smartphone_outlined : Icons.laptop_outlined,
              size: 18,
              color: tint),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(d.name,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                if (d.current)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: kOk.withValues(alpha: 0.13),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text('This phone',
                        style: TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.w700, color: kOk)),
                  ),
              ],
            ),
            if (d.detail.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(d.detail, style: small),
            ],
            if (d.lastSeen.isNotEmpty) ...[
              const SizedBox(height: 3),
              Row(children: [
                Container(
                  height: 7,
                  width: 7,
                  decoration: BoxDecoration(
                    color: d.active ? kOk : theme.colorScheme.outline,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(d.lastSeen,
                      style: small?.copyWith(
                          color: d.active ? kOk : null,
                          fontWeight: d.active ? FontWeight.w600 : null)),
                ),
              ]),
            ],
          ]),
        ),
        if (!d.current)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: kDanger),
            onPressed: onRemove,
            child: Text('Remove', semanticsLabel: 'Remove ${d.name}'),
          ),
      ]),
    );
  }
}

/// How a new phone gets on the list, for somebody who came here to add one.
class _AddPhoneHint extends StatelessWidget {
  const _AddPhoneHint();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 0),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(kRadiusSm),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.qr_code_2, size: 20, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(
              const TextSpan(children: [
                TextSpan(text: 'To add a phone, click '),
                TextSpan(
                    text: 'Connect my phone',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                TextSpan(
                    text: ' on your computer and scan the code with that phone.'),
              ]),
              style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
            ),
          ),
        ]),
      ),
    );
  }
}

class _Confirm extends StatelessWidget {
  const _Confirm({
    required this.title,
    required this.body,
    required this.action,
    this.facts = const [],
  });
  final String title;
  final String body;
  final String action;

  /// What the device is, so the right one is removed.
  final List<String> facts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shown = facts.where((f) => f.isNotEmpty).toList();
    return AlertDialog(
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(body),
          if (shown.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [for (final f in shown) Text(f, style: theme.textTheme.bodySmall)],
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: kDanger),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(action),
        ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text, this.onRetry});
  final IconData icon;
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 34, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(height: 12),
          Text(text, textAlign: TextAlign.center),
          if (onRetry != null) ...[
            const SizedBox(height: 12),
            TextButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ]),
      ),
    );
  }
}
