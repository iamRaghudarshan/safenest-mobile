/// Profile › Security: this phone's and this account's protections first —
/// the part the person can act on — then the result of the last audit of
/// SafeNest itself, read from the server (/api/auth/security), so the phone
/// never carries its own copy of the numbers.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../lock/app_lock.dart';
import '../session.dart';
import 'app_lock_settings_screen.dart';
import 'profile_screen.dart' show SettingsGroup, SettingsRow;
import 'two_step_settings_screen.dart';

const _ok = Color(0xFF14A04A);
const _wait = Color(0xFFE07A1F);

class SecurityStatusScreen extends StatefulWidget {
  const SecurityStatusScreen({super.key});

  @override
  State<SecurityStatusScreen> createState() => _SecurityStatusScreenState();
}

class _SecurityStatusScreenState extends State<SecurityStatusScreen> {
  Map<String, dynamic>? _r;
  String? _err;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final out = await context.read<Session>().api.get('/api/auth/security');
      if (!mounted) return;
      setState(() {
        _r = out is Map ? Map<String, dynamic>.from(out) : <String, dynamic>{};
        _err = null;
      });
    } on ApiError catch (e) {
      if (mounted) setState(() => _err = e.message);
    } catch (e) {
      if (mounted) setState(() => _err = '$e');
    }
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    return Scaffold(
      appBar: AppBar(title: const Text('Security')),
      body: r == null
          ? Center(
              child: _err == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(_err!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        TextButton(
                            onPressed: _load, child: const Text('Try again')),
                      ]),
                    ))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 12),
                children: [_mine(context, r), _audit(context, r)],
              ),
            ),
    );
  }

  Widget _mine(BuildContext context, Map<String, dynamic> r) {
    final account = (r['account'] as Map?) ?? const {};
    final lock = context.watch<AppLock?>();
    final lockOn = lock?.enabled == true;
    final two = account['two_factor'] == true;
    final left = account['recovery_left'];
    final base = context.read<Session>().baseUrl ?? '';
    final https = base.startsWith('https://');
    // Only what is shown is counted: no AppLock, no app-lock row, no point.
    final checks = [if (lock != null) lockOn, two, https];
    final on = checks.where((c) => c).length;
    return SettingsGroup(
      title: 'This phone and your account · $on of ${checks.length} on',
      children: [
        if (lock != null)
          SettingsRow(
            icon: Icons.pin_outlined,
            tint: lockOn ? _ok : _wait,
            label: 'App lock',
            value: lockOn ? 'On' : 'Turn on',
            onTap: () => _open(const AppLockSettingsScreen()),
          ),
        SettingsRow(
          icon: Icons.phonelink_lock_outlined,
          tint: two ? _ok : _wait,
          label: 'Two-step sign-in',
          value: two
              ? (left is num ? 'On · $left codes left' : 'On')
              : 'Turn on',
          onTap: () => _open(const TwoStepSettingsScreen()),
        ),
        SettingsRow(
          icon: Icons.lock_outline,
          tint: https ? _ok : _wait,
          label: 'Secure connection',
          value: https ? 'HTTPS' : 'Home network only',
        ),
      ],
    );
  }

  Widget _audit(BuildContext context, Map<String, dynamic> r) {
    final a = (r['audit'] as Map?) ?? const {};
    final cats = ((a['categories'] as List?) ?? const [])
        .whereType<Map>()
        .toList();
    final total = (a['total'] as num?)?.toInt() ?? 0;
    int n(String k) => (a[k] as num?)?.toInt() ?? 0;
    final text = Theme.of(context).textTheme;
    return SettingsGroup(
      title: 'SafeNest itself',
      footer: 'Last checked ${a['checked'] ?? ''}. ${a['disclaimer'] ?? ''}',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic, children: [
              Text('${n('passed')}',
                  style: text.headlineMedium
                      ?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(width: 8),
              Flexible(
                child: Text('of $total checks passed · ${n('failing')} failing',
                    style: text.bodyMedium),
              ),
            ]),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: SizedBox(
                height: 8,
                child: total == 0
                    ? const SizedBox()
                    : Row(children: [
                        // A zero flex is not "no width" to Flutter: an
                        // Expanded with flex 0 asks for unbounded width
                        // and throws. Empty parts are left out instead.
                        for (final (flex, colour) in [
                          (n('passed'), _ok),
                          (n('waiting'), _wait),
                          (n('accepted') + n('failing'), Colors.blueGrey.shade200),
                        ])
                          if (flex > 0)
                            Expanded(flex: flex, child: Container(color: colour)),
                      ]),
              ),
            ),
            const SizedBox(height: 8),
            Text(
                '${n('waiting')} waiting on a store or account setting · '
                '${n('accepted')} accepted with a reason',
                style: text.bodySmall),
          ]),
        ),
        for (final c in cats)
          SettingsRow(
            icon: c['passed'] == c['total']
                ? Icons.verified_outlined
                : Icons.pending_outlined,
            tint: c['passed'] == c['total'] ? _ok : _wait,
            label: '${c['label']}',
            value: '${c['passed']} of ${c['total']}',
          ),
      ],
    );
  }
}
