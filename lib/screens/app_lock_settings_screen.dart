/// Profile → App lock: turn it on, change the PIN, fingerprint / face, and how
/// soon it locks after leaving.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../lock/app_lock.dart';
import '../lock/lock_screen.dart';
import '../lock/pin.dart';
import '../theme.dart';
import 'profile_screen.dart' show SettingsGroup, SettingsRow;

class AppLockSettingsScreen extends StatelessWidget {
  const AppLockSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final lock = context.watch<AppLock>();
    final messenger = ScaffoldMessenger.of(context);
    final vaultTint = kModuleColours['vault'] ?? kBrand;

    Future<void> toggle(bool on) async {
      if (on) {
        if (await setUpAppLock(context, lock)) {
          messenger.showSnackBar(
              const SnackBar(content: Text('App lock is on')));
        }
        return;
      }
      if (!await confirmWithLock(context, lock,
          title: 'Turn off app lock',
          subtitle: 'Enter your PIN to turn the lock off.')) {
        return;
      }
      await lock.disable();
      messenger.showSnackBar(const SnackBar(content: Text('App lock is off')));
    }

    Future<void> changePin() async {
      if (!await confirmWithLock(context, lock,
          title: 'Change PIN', subtitle: 'Enter your current PIN first.')) {
        return;
      }
      if (!context.mounted) return;
      final pin = await chooseNewPin(context);
      if (pin == null) return;
      await lock.changePin(pin);
      messenger.showSnackBar(const SnackBar(content: Text('PIN changed')));
    }

    Future<void> chooseGrace() async {
      final picked = await showModalBottomSheet<Duration>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('Lock after leaving the app',
                  style: Theme.of(ctx).textTheme.titleMedium),
            ),
            for (final d in kGraceChoices)
              ListTile(
                title: Text(graceLabel(d)),
                trailing: d == lock.grace
                    ? const Icon(Icons.check, color: kBrand)
                    : null,
                onTap: () => Navigator.pop(ctx, d),
              ),
            const SizedBox(height: 8),
          ]),
        ),
      );
      if (picked != null) await lock.setGrace(picked);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('App lock')),
      body: ListView(
        padding: const EdgeInsets.only(top: 12, bottom: 28),
        children: [
          SettingsGroup(
            title: 'Lock',
            footer: lock.enabled
                ? 'SafeNest asks for your PIN when it opens and when you come '
                    'back to it. The vault always asks.'
                : 'Recommended. Without a lock, anyone holding your unlocked '
                    'phone can open SafeNest — including the vault, if it is '
                    'kept on this phone for offline use.',
            children: [
              SettingsRow(
                icon: Icons.lock_outline_rounded,
                tint: vaultTint,
                label: 'App lock',
                trailing: Switch(
                  key: const ValueKey('applock-switch'),
                  value: lock.enabled,
                  onChanged: toggle,
                ),
                onTap: () => toggle(!lock.enabled),
              ),
              if (lock.enabled) ...[
                SettingsRow(
                  icon: Icons.pin_outlined,
                  tint: kBrand,
                  label: 'Change PIN',
                  onTap: changePin,
                ),
                SettingsRow(
                  icon: Icons.fingerprint_rounded,
                  tint: kOk,
                  label: 'Fingerprint or face',
                  value: lock.biometricAvailable ? null : 'Not set up on this phone',
                  trailing: lock.biometricAvailable
                      ? Switch(
                          value: lock.useBiometrics,
                          onChanged: (on) => lock.setBiometrics(on),
                        )
                      : null,
                ),
                SettingsRow(
                  icon: Icons.timer_outlined,
                  tint: kWarn,
                  label: 'Lock after leaving',
                  value: graceLabel(lock.grace),
                  onTap: chooseGrace,
                ),
              ],
            ],
          ),
          const SettingsGroup(
            title: 'Forgot your PIN?',
            footer: 'It cannot be recovered. On the lock screen choose Forgot '
                'PIN: you are signed out, the lock is removed, and what this '
                'phone keeps offline is deleted (anything unsent is sent first '
                'if your computer can be reached). Sign in again with your '
                'SafeNest password and set a new PIN.\n\nFive wrong PINs in a '
                'row pause entry for 30 seconds, and each wrong PIN after that '
                'pauses it for longer, up to an hour.',
            children: [],
          ),
        ],
      ),
    );
  }
}
