/// The vault: passwords, encrypted on the owner's own machine — and now, at
/// their explicit request, on this phone as well.
///
/// THIS SCREEN USED TO DO THE LEAST IT POSSIBLY COULD, and the reasoning is
/// worth keeping because it is still true about the risk:
///
/// > The secret is AES-256-GCM on the server under a key that never leaves that
/// > computer. This app lists titles and usernames and asks for one password at
/// > a time, only when someone taps Reveal. It never fetches passwords with the
/// > list, never caches a revealed one, and never writes one to disk. So the
/// > exposure of a stolen phone is the session token — revocable from the
/// > computer by changing the password — and NOT the vault.
///
/// **That last sentence is no longer true, deliberately.** The owner asked, and
/// then asked again, for the vault to work with the computer switched off. The
/// consequence was stated plainly and accepted: a lost or stolen phone now
/// carries the passwords, and recovery means changing all of them. Revoking the
/// session token no longer helps, because the copy on the phone does not need
/// one.
///
/// What stands between "on the phone" and "readable by whoever finds it":
///   * the payload is sealed by `OfflineStore` under a key held in the Keychain
///     / EncryptedSharedPreferences — not beside the database, which is only as
///     private as the filesystem;
///   * the passwords arrive by `GET /api/vault/sync`, which is rate limited to
///     three calls per fifteen minutes and audited as its own action, so
///     draining a vault is both hard and loud;
///   * they are cached only when the owner has switched Working offline on, or
///     the phone has actually been offline. A device that never leaves the house
///     never holds them.
///
/// Reveal still prefers the computer and falls back to the cached copy, so an
/// installation that never syncs behaves exactly as it always did.
library;

import 'dart:io' show Platform;
import 'dart:math' show Random;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../api.dart';
import '../lock/app_lock.dart';
import '../lock/lock_screen.dart';
import '../offline/notice.dart';
import '../offline/records.dart';
import '../secure_screen.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/bold_empty.dart';
import '../widgets/brand_button.dart';
import '../widgets/money_banner.dart';
import '../widgets/money_form.dart';
import '../widgets/sn_banner.dart';
import '../widgets/sn_menu.dart';
import '../widgets/sn_name_dialog.dart';
import '../widgets/pill.dart';
import '../widgets/skeleton.dart';
import '../widgets/smart_tips.dart';

class VaultScreen extends StatefulWidget {
  const VaultScreen({super.key});
  @override
  State<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends State<VaultScreen> {
  List<Map<String, dynamic>> _items = [];
  // Bumped after a save or delete. The health check is rate limited on the
  // server, so it is asked on open and after changes, not on every refresh.
  int _healthV = 0;
  bool _loading = true;
  String? _error;
  String _filter = '';

  /// Whether the vault has been opened with the PIN / biometric this time.
  /// Starts false whenever an AppLock exists; nothing is loaded until it is
  /// true.
  bool _open = false;

  @override
  void initState() {
    super.initState();
    // Passwords are on this screen: keep it out of screenshots, recordings
    // and the Recents thumbnail (Android FLAG_SECURE; a no-op elsewhere).
    SecureScreen.acquire();
    final lock = context.read<AppLock?>();
    if (lock == null) {
      // No lock in this tree (widget tests): behave as before.
      _open = true;
      _load();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _enter(lock));
    }
  }

  static const _kOffered = 'applock.vaultOffered';

  /// THE VAULT ALWAYS ASKS when the app lock is on — even straight after the
  /// app itself was unlocked, except within a few seconds of it, so opening
  /// the vault as the first thing after unlocking does not ask twice in a
  /// row. With the lock off, the first visit offers to turn it on, once.
  Future<void> _enter(AppLock lock) async {
    if (!mounted) return;
    if (lock.enabled) {
      if (lock.authenticatedWithin(const Duration(seconds: 10)) ||
          await confirmWithLock(context, lock,
              title: 'Unlock the vault',
              subtitle: 'Enter your PIN to see your passwords.',
              reason: 'Unlock the vault')) {
        _unlock();
      } else if (mounted) {
        setState(() => _loading = false);
      }
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    if (prefs.getBool(_kOffered) != true) {
      await prefs.setBool(_kOffered, true);
      if (!mounted) return;
      final yes = await showSnConfirm(
        context,
        title: 'Lock the vault?',
        message: 'Set a PIN so the vault — and the rest of SafeNest — cannot be '
            'opened by anyone else holding your phone. You can also use your '
            'fingerprint or face. Change this any time in Profile → App lock.',
        confirmLabel: 'Set a PIN',
        cancelLabel: 'Not now',
        danger: false,
      );
      if (yes && mounted) await setUpAppLock(context, lock);
    }
    _unlock();
  }

  void _unlock() {
    if (!mounted) return;
    setState(() => _open = true);
    _load();
  }

  @override
  void dispose() {
    SecureScreen.release();
    super.dispose();
  }

  /// True when this list came from the phone rather than the computer.
  bool _fromCache = false;
  Loaded? _cacheInfo;

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      // Through the offline layer, which knows that the vault's list lives at
      // /api/vault/sync when it is being cached -- /api/vault returns metadata
      // only, so caching that would give an offline vault every title and no
      // password at all.
      final loaded = await context.read<OfflineRecords>().list(
        context.read<Session>().api,
        'vault',
      );
      if (!mounted) return;
      setState(() {
        _items = loaded.rows;
        _fromCache = loaded.fromCache;
        _cacheInfo = loaded;
        _loading = false;
        _error = null;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _reveal(Map<String, dynamic> item) async {
    String? secret;
    String? failure;
    var fromPhone = false;

    // THE COMPUTER FIRST, ALWAYS. Its copy is the true one, the request is
    // audited there, and an installation that never syncs then behaves exactly
    // as it always did. The phone's copy is the fallback, not the default.
    try {
      final d = await context.read<Session>().api.post(
        '/api/vault/${item['id']}/reveal',
      );
      if (d is Map) {
        secret = '${d['password'] ?? d['secret'] ?? d['value'] ?? ''}';
      }
    } on ApiError catch (e) {
      // Only when the computer could not be REACHED. A refusal is the computer
      // answering -- no permission, no such item, rate limited -- and quietly
      // producing a cached password instead would hide exactly the answer the
      // owner needs to see.
      final cached = e.status == 0 ? '${item['password'] ?? ''}' : '';
      if (cached.isNotEmpty) {
        secret = cached;
        fromPhone = true;
      } else {
        failure = e.message;
      }
    }
    if (!mounted) return;

    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isDismissible: true,
      builder: (ctx) => _RevealSheet(
        title: '${item['title'] ?? 'Entry'}',
        username: '${item['username'] ?? ''}',
        secret: secret,
        failure: failure,
        fromPhone: fromPhone,
      ),
    );
    // Nothing is retained: `secret` goes out of scope with the sheet, and there
    // is no field on this State holding it.
  }

  /// Add (or edit) a vault entry. This screen shipped with NO way to add one —
  /// the server has POST /api/vault, the phone just never called it, so the vault
  /// could be revealed and searched but never filled. This is that missing door.
  Future<void> _openEdit([Map<String, dynamic>? existing]) async {
    final saved = await showMoneyForm<bool>(
      context,
      tone: _tone,
      icon: Icons.key_outlined,
      title: existing == null ? 'New password' : 'Edit ${existing['title'] ?? 'entry'}',
      subtitle: 'Encrypted on your computer',
      builder: (_) => _VaultEditSheet(existing: existing),
    );
    if (saved == true) {
      setState(() => _healthV++);
      _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(existing == null ? 'Saved to vault' : 'Saved'),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Color get _tone => kModuleColours['vault']!;

  /// Password health above the list: only unlocked, not while searching, and
  /// only when the server has something to measure.
  bool get _showHealth => _open && !_fromCache && _filter.isEmpty && _items.isNotEmpty;

  /// Delete one entry, after asking (web: the edit form's Delete).
  Future<void> _delete(Map<String, dynamic> v) async {
    final ok = await showSnConfirm(
      context,
      title: 'Delete this password?',
      message: '“${v['title'] ?? 'This entry'}” is removed from the vault on your computer. '
          'This cannot be undone.',
      tone: _tone,
    );
    if (!ok || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await context.read<Session>().api.delete('/api/vault/${v['id']}');
      await _load();
      if (mounted) setState(() => _healthV++);
      messenger.showSnackBar(const SnackBar(content: Text('Deleted'), behavior: SnackBarBehavior.floating));
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final shown = _filter.isEmpty
        ? _items
        : _items
              .where(
                (i) => '${i['title'] ?? ''} ${i['username'] ?? ''}'
                    .toLowerCase()
                    .contains(_filter.toLowerCase()),
              )
              .toList();

    final info = moduleBannerInfo('vault', _items);
    return Scaffold(
      floatingActionButton: !_open ? null : Container(
        width: 58,
        height: 58,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [snMixVault(_tone), _tone],
          ),
          boxShadow: [
            BoxShadow(
              color: _tone.withValues(alpha: 0.44),
              blurRadius: 28,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: Semantics(
            button: true,
            label: 'Add a password',
            child: Tooltip(
              message: 'Add a password',
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () => _openEdit(),
                child: const Icon(Icons.add, size: 30, color: Colors.white),
              ),
            ),
          ),
        ),
      ),
      body: SnBandSafeArea(
        colours: SnBannerColours.fromTone(_tone),
        bottom: false,
        child: Column(
        children: [
          // The banner (web `.mod-band`), with the search inside it.
          SnModuleBanner(
            key: const ValueKey('module-banner'),
            bleed: true,
            title: 'Vault',
            icon: Icons.key_outlined,
            subtitle: info.subtitle,
            colours: SnBannerColours.fromTone(_tone),
            onBack: Navigator.of(context).canPop() ? () => Navigator.of(context).maybePop() : null,
            onNew: _open ? () => _openEdit() : null,
            stats: info.stats,
            searchHint: 'Find an entry',
            onSearchChanged: (v) => setState(() => _filter = v),
          ),
          // The vault is the one list where a stale copy can send somebody to a
          // login box with last month's password, so say it plainly.
          if (_fromCache && !_loading)
            OfflineNotice(
              why: _cacheInfo?.why,
              asOf: _cacheInfo?.asOf,
              detail: _cacheInfo?.detail,
              onRetry: _load,
            ),
          Expanded(
            child: _loading
                ? const SkeletonList()
                : !_open
                ? _VaultLocked(onUnlock: () {
                    final lock = context.read<AppLock?>();
                    if (lock != null) _enter(lock);
                  })
                : _error != null
                ? _VaultProblem(message: _error!, onRetry: _load)
                : shown.isEmpty
                ? _VaultEmpty(filtered: _filter.isNotEmpty)
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView.builder(
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
                      itemCount: shown.length + (_showHealth ? 1 : 0),
                      itemBuilder: (ctx, i) {
                        if (_showHealth) {
                          if (i == 0) {
                            return PasswordHealthCard(
                              key: const ValueKey('password-health'),
                              load: () async => Map<String, dynamic>.from(
                                  await context.read<Session>().api.get('/api/vault/health') as Map),
                              version: _healthV,
                              onOpen: (id) {
                                final m = _items.where((x) => '${x['id']}' == '$id');
                                if (m.isNotEmpty) _openEdit(m.first);
                              },
                            );
                          }
                          i -= 1;
                        }
                        final v = shown[i];
                        final cat = '${v['category'] ?? ''}';
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: BrandCard(
                            padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                            child: Row(
                              children: [
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: kModuleColours['vault'],
                                    borderRadius: BorderRadius.circular(13),
                                    boxShadow: [
                                      BoxShadow(
                                        color: kModuleColours['vault']!
                                            .withValues(alpha: 0.32),
                                        blurRadius: 10,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: const Icon(
                                    Icons.key_outlined,
                                    size: 22,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${v['title'] ?? 'Entry'}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      if ('${v['username'] ?? ''}'
                                          .isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          '${v['username']}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(
                                            ctx,
                                          ).textTheme.bodySmall,
                                        ),
                                      ],
                                      if (cat.isNotEmpty) ...[
                                        const SizedBox(height: 7),
                                        Pill(
                                          cat,
                                          colour: kModuleColours['vault'],
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                // Still a button, still one entry at a
                                // time, still nothing kept. The colour
                                // changed; what it does did not.
                                TextButton(
                                  onPressed: () => _reveal(v),
                                  child: const Text('Reveal'),
                                ),
                                SnMoreButton<String>(
                                  tooltip: 'Actions',
                                  icon: Icons.more_vert_rounded,
                                  title: '${v['title'] ?? 'Entry'}',
                                  items: [
                                    SnMenuItem(label: 'Reveal', icon: SnActIcons.eye, onTap: () => _reveal(v)),
                                    SnMenuItem(label: 'Edit', icon: SnActIcons.edit, onTap: () => _openEdit(v)),
                                    SnMenuItem(
                                      label: 'Delete',
                                      icon: SnActIcons.trash,
                                      danger: true,
                                      onTap: () => _delete(v),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
      ),
    );
  }
}

/// Wipe a copied password from the clipboard a minute later — but only if it
/// is still the thing on it, so whatever the person copied since is left
/// alone. Android only: reading the clipboard on iOS raises a paste-permission
/// prompt, which would be a worse surprise than the password lingering.
void _clearClipboardLater(String secret) {
  if (kIsWeb || !Platform.isAndroid) return;
  Future<void>.delayed(const Duration(seconds: 60), () async {
    try {
      final now = await Clipboard.getData(Clipboard.kTextPlain);
      if (now?.text == secret) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
    } catch (_) {
      // The app may be in the background, where Android refuses clipboard
      // reads. Nothing more can be done from here.
    }
  });
}

/// The FAB's darker gradient stop.
Color snMixVault(Color c) => Color.lerp(Colors.black, c, 0.8)!;

class _RevealSheet extends StatefulWidget {
  const _RevealSheet({
    required this.title,
    required this.username,
    required this.secret,
    required this.failure,
    this.fromPhone = false,
  });
  final String title;
  final String username;
  final String? secret;
  final String? failure;

  /// True when the computer could not be reached and this is the copy held on
  /// this phone. Said on the sheet, because a password shown without comment
  /// implies it was just checked against the computer -- and if it was changed
  /// there this morning, this one is wrong.
  final bool fromPhone;

  @override
  State<_RevealSheet> createState() => _RevealSheetState();
}

class _RevealSheetState extends State<_RevealSheet> {
  bool _shown = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.secret;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
            if (widget.username.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                widget.username,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            // Where this password came from, when it was not the computer.
            // Shown before the secret, not after: somebody about to type it
            // into a login box should know it may be out of date first.
            if (widget.fromPhone) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  const Icon(Icons.cloud_off, size: 15, color: kWarn),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'From this phone — your computer could not be reached, so '
                      'this may be out of date',
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 18),
            if (widget.failure != null)
              Text(
                widget.failure!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              )
            else if (s == null || s.isEmpty)
              const Text('Nothing was returned for this entry.')
            else ...[
              // Hidden until asked for even here, because a sheet that opens
              // straight onto a password is one that can be read over a
              // shoulder before anyone reacts.
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SelectableText(
                  _shown ? s : '•' * s.length.clamp(8, 24),
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 16,
                    letterSpacing: 1,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: () => setState(() => _shown = !_shown),
                    icon: Icon(
                      _shown ? Icons.visibility_off : Icons.visibility,
                      size: 18,
                    ),
                    label: Text(_shown ? 'Hide' : 'Show'),
                  ),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: s));
                      _clearClipboardLater(s);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Copied — the clipboard is shared '
                              'with other apps, so paste it and move on',
                            ),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Copy'),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Text(
              'Closing this hides it again. The offline copy on this phone '
              'stays encrypted.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

/// The vault's empty state, which has a job the other modules' do not: say what
/// this app does with a secret. "Nothing here yet" is fine for expenses; for the
/// place someone keeps their passwords, the reassurance IS the content.
class _VaultEmpty extends StatelessWidget {
  const _VaultEmpty({required this.filtered});
  final bool filtered;

  @override
  Widget build(BuildContext context) => ListView(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 40, 22, 20),
        child: Column(
          children: [
            if (context.skin.isBold && !filtered)
              BoldEmptyArt(
                colour: kModuleColours['vault']!,
                icon: Icons.lock_outline,
              )
            else
              Container(
                width: 66,
                height: 66,
                decoration: BoxDecoration(
                  color: kModuleColours['vault'],
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: [
                    BoxShadow(
                      color: kModuleColours['vault']!.withValues(alpha: 0.38),
                      blurRadius: 28,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.lock_outline,
                  size: 30,
                  color: Colors.white,
                ),
              ),
            const SizedBox(height: 16),
            Text(
              filtered ? 'Nothing matches' : 'Nothing in the vault yet',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.38,
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: Text(
                filtered
                    ? 'Try a different search'
                    : 'Entries are encrypted on your own computer. This app '
                          'shows them one at a time and keeps none.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.55,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

/// The vault before the PIN has been given — nothing loaded, nothing shown.
class _VaultLocked extends StatelessWidget {
  const _VaultLocked({required this.onUnlock});
  final VoidCallback onUnlock;

  @override
  Widget build(BuildContext context) => ListView(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 48, 22, 20),
        child: Column(
          children: [
            Container(
              width: 66,
              height: 66,
              decoration: BoxDecoration(
                color: kModuleColours['vault'],
                borderRadius: BorderRadius.circular(22),
              ),
              child: const Icon(Icons.lock_outline, size: 30, color: Colors.white),
            ),
            const SizedBox(height: 16),
            const Text(
              'The vault is locked',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              'Enter your PIN, or use your fingerprint or face, to see your passwords.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.55,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 18),
            BrandButton(label: 'Unlock', icon: Icons.lock_open_rounded, onPressed: onUnlock),
          ],
        ),
      ),
    ],
  );
}

/// A vault that will not load is the most alarming version of this screen, so
/// it says plainly that nothing has been lost and nothing has been exposed.
class _VaultProblem extends StatelessWidget {
  const _VaultProblem({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => ListView(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 40, 22, 20),
        child: Column(
          children: [
            Container(
              width: 66,
              height: 66,
              decoration: BoxDecoration(
                color: kWarn.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(22),
              ),
              child: const Center(
                child: Text('📡', style: TextStyle(fontSize: 30)),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Can’t open the vault right now',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.38,
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.55,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: Text(
                'Your entries are safe and still encrypted on your computer. '
                'Nothing was sent anywhere.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.5,
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
            ),
            const SizedBox(height: 20),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 190),
              child: BrandButton(label: 'Try again', onPressed: onRetry),
            ),
          ],
        ),
      ),
    ],
  );
}

/// Add or edit a vault entry. Title is required; the password is optional on an
/// edit (blank keeps the stored one) and is encrypted server-side — nothing here
/// or on the phone holds it in the clear.
class _VaultEditSheet extends StatefulWidget {
  const _VaultEditSheet({this.existing});
  final Map<String, dynamic>? existing;
  @override
  State<_VaultEditSheet> createState() => _VaultEditSheetState();
}

class _VaultEditSheetState extends State<_VaultEditSheet> {
  late final TextEditingController _title;
  late final TextEditingController _username;
  late final TextEditingController _password;
  late final TextEditingController _url;
  late final TextEditingController _category;
  bool _show = false;
  bool _busy = false;
  String? _error;
  String? _titleError;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _title = TextEditingController(text: '${e?['title'] ?? ''}');
    _username = TextEditingController(text: '${e?['username'] ?? ''}');
    _password = TextEditingController();
    _url = TextEditingController(text: '${e?['url'] ?? ''}');
    _category = TextEditingController(text: '${e?['category'] ?? ''}');
  }

  @override
  void dispose() {
    _title.dispose();
    _username.dispose();
    _password.dispose();
    _url.dispose();
    _category.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _titleError = 'A title is needed');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final body = <String, dynamic>{
      'title': title,
      'username': _username.text.trim(),
      'url': _url.text.trim(),
      'category': _category.text.trim(),
      if (_password.text.isNotEmpty) 'password': _password.text,
    };
    try {
      final api = context.read<Session>().api;
      final id = widget.existing?['id'];
      if (id != null) {
        await api.put('/api/vault/$id', body);
      } else {
        await api.post('/api/vault', body);
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final editing = widget.existing != null;
    // Inside the toned popup (showMoneyForm), which scrolls and pads.
    return Padding(
      padding: EdgeInsets.zero,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _title,
              autofocus: !editing,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) {
                if (_titleError != null) setState(() => _titleError = null);
              },
              decoration: InputDecoration(
                labelText: 'Title *',
                hintText: 'Gmail, Bank, Wi-Fi…',
                prefixIcon: const Icon(Icons.label_outline),
                errorText: _titleError,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _username,
              decoration: const InputDecoration(
                labelText: 'Username or email',
                prefixIcon: Icon(Icons.person_outline),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: !_show,
              decoration: InputDecoration(
                labelText: editing
                    ? 'New password (blank keeps it)'
                    : 'Password',
                prefixIcon: const Icon(Icons.key_outlined),
                suffixIcon: IconButton(
                  icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
                  onPressed: () => setState(() => _show = !_show),
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('vault-generate'),
                icon: const Icon(Icons.auto_fix_high_outlined, size: 18),
                label: const Text('Make a strong password'),
                onPressed: () => setState(() {
                  _password.text = strongPassword();
                  _show = true;
                }),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Website',
                prefixIcon: Icon(Icons.link),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _category,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Category',
                prefixIcon: Icon(Icons.folder_outlined),
              ),
            ),
            const SizedBox(height: 16),
            if (_error != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: theme.colorScheme.error.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(kRadiusSm),
                  border: Border.all(
                    color: theme.colorScheme.error.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.error_outline,
                      color: theme.colorScheme.error,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: theme.colorScheme.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            MoneySaveButton(
              label: editing ? 'Save changes' : 'Save to vault',
              busy: _busy,
              onPressed: _busy ? null : _save,
            ),
            const SizedBox(height: 8),
            Text(
              'The password is encrypted on your computer. Nothing from the '
              'vault is stored on this phone.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}


/// 16 characters from the OS's secure random source, skipping look-alikes
/// (0/O, 1/l). Matches the web's generator.
String strongPassword([int length = 16]) {
  const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789!@#\$%&*?-_';
  final r = Random.secure();
  return List.generate(length, (_) => chars[r.nextInt(chars.length)]).join();
}
