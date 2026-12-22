/// Profile — the settings the web app has, minus the ones that belong to a
/// computer rather than to a person.
///
/// WHAT IS HERE: since 1.98.2 the screen is a name card and a list of six
/// coloured groups (widgets/profile_groups.dart), each opening its own page —
/// the same groups and colours as the web app's Profile, which adds an eighth,
/// Administration, that the phone leaves out:
///   Account & security  edit profile, password, two-step, app lock, activity
///   Look & feel         light/dark/auto cards, Home shortcuts, bottom bar
///   Notifications       daily summary, history
///   Connect devices     address, connection, home Wi-Fi, offline, sync
///   Storage & data      storage, Manage lists
///   Licence & updates   read-only licence, version, check for updates
///
/// The middle two were missing for a long time and should not have been.
/// "Manage lists" is not a settings nicety — the categories and banks it edits
/// are what every record form offers, so without it the phone could pick from
/// those lists and never change them. The daily-summary settings are wanted on a
/// PHONE most of all, because the phone is the thing the message arrives on, and
/// they were reachable only from the laptop.
///
/// WHAT IS NOT, and deliberately: user management, licence ISSUING, app name and
/// icon, web address, household, services, storage and "this computer". Those
/// configure the machine, are done once, and are done at the machine. Building
/// them twice is how the two halves drift, and the more consequential half is
/// always the one nobody is looking at.
///
/// The test for whether something belongs here is not "does the web app have
/// it". It is "would somebody reasonably do this from a phone". Managing lists
/// and choosing when to be interrupted pass it; issuing a licence to a customer
/// does not.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../customize.dart';
import '../lock/app_lock.dart';
import '../widgets/owned_controllers.dart';
import 'app_lock_settings_screen.dart';
import 'devices_screen.dart';
import 'security_status_screen.dart';
import 'two_step_settings_screen.dart';
import '../widgets/home_shortcuts_sheet.dart';
import '../dates.dart';
import '../session.dart';
import '../update.dart';
import '../theme.dart';
import '../widgets/notification_settings.dart';
import '../widgets/profile_groups.dart';
import '../connect_route.dart';
import '../widgets/direct_connect_sheet.dart';
import '../widgets/sn_menu.dart';
import 'masters_screen.dart';
import '../widgets/brand_button.dart';
import '../widgets/avatar.dart';
import '../widgets/edit_profile_sheet.dart';
import 'activity_screen.dart';
import 'storage_screen.dart';
import 'offline_screen.dart';
import 'sync_screen.dart';
import 'notifications_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.brand,
    this.themeMode = ThemeMode.system,
    this.onThemeChanged,
    this.onCustomiseNav,
    this.allowed,
  });

  final Brand brand;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode>? onThemeChanged;

  /// Opens the "arrange the bottom bar" sheet. Provided by the home shell, which
  /// owns the tab list; null when Profile is shown outside it.
  final VoidCallback? onCustomiseNav;

  /// The modules this account may open — see DashboardScreen.allowed.
  final Set<String>? allowed;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  Map<String, dynamic>? _licence;
  String _version = '';

  @override
  void initState() {
    super.initState();
    _loadLicence();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    final info = await PackageInfo.fromPlatform();
    if (mounted) {
      // Build number as well as version: two builds can share a version number
      // while only one of them has the fix, and the build is what identifies
      // which one somebody is actually running.
      setState(() => _version = '${info.version} (${info.buildNumber})');
      _changed.value++;
    }
  }

  Future<void> _loadLicence() async {
    try {
      final d = await context.read<Session>().api.get('/api/licence/status');
      if (d is Map && mounted) {
        setState(() => _licence = Map<String, dynamic>.from(d));
        _changed.value++;
      }
    } catch (_) {
      // Shown as "could not read" with a retry, rather than the group simply
      // vanishing — a Licence page with no licence on it reads as broken.
      if (mounted) setState(() => _licenceFailed = true);
      _changed.value++;
    }
  }

  bool _licenceFailed = false;

  /// The theme the user last picked here. The pushed Look & feel page does not
  /// rebuild when the shell hands Profile a new [ProfileScreen.themeMode], so
  /// the choice is kept locally as well and the page redraws from this.
  late ThemeMode _mode = widget.themeMode;

  /// Bumped when something an open group page shows arrives late (the
  /// licence, the version), so that page redraws instead of keeping '…'.
  final _changed = ValueNotifier<int>(0);

  @override
  void dispose() {
    _changed.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(ProfileScreen old) {
    super.didUpdateWidget(old);
    if (old.themeMode != widget.themeMode) _mode = widget.themeMode;
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final appLock = context.watch<AppLock?>();
    final user = session.user;
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;

    // One short status line per group, so the list answers the common
    // question ("is app lock on?", "which version?") without opening anything.
    String status(ProfileGroup g) {
      switch (g.id) {
        case 'account':
          return appLock == null
              ? g.sub
              : 'App lock ${appLock.enabled ? 'on' : 'off'} · two-step, password';
        case 'look':
          return _mode == ThemeMode.light
              ? 'Light'
              : _mode == ThemeMode.dark
                  ? 'Dark'
                  : 'Follows the phone';
        case 'devices':
          return connectionStatusText(session);
        case 'licence':
          return _version.isEmpty ? g.sub : 'Version $_version';
        default:
          return g.sub;
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          // A soft card, not a gradient: the strong brand gradient that was
          // here read as loud next to the pastel groups below it.
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
            child: Material(
              color: Color.lerp(theme.colorScheme.surface, kBrand, dark ? 0.16 : 0.08),
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                onTap: () => _editProfile(context),
                borderRadius: BorderRadius.circular(18),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(children: [
                    Avatar(size: 54, onTap: () => _editProfile(context)),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('${user?['name'] ?? 'Signed in'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 17, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 1),
                          Text('${user?['email'] ?? ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall),
                          if (user?['role'] != null) ...[
                            const SizedBox(height: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 9, vertical: 2),
                              decoration: BoxDecoration(
                                color: kBrand.withValues(alpha: 0.13),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text('${user!['role']}',
                                  style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: kBrand)),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Icon(Icons.edit_outlined,
                        size: 19, color: theme.colorScheme.outline),
                  ]),
                ),
              ),
            ),
          ),

          SettingsGroup(title: '', children: [
            for (final g in kProfileGroups)
              ProfileGroupRow(
                key: Key('profile-group-${g.id}'),
                group: g,
                status: status(g),
                onTap: () => _openGroup(context, g),
              ),
          ]),

          SettingsGroup(title: '', children: [
            SettingsRow(
              icon: Icons.logout,
              tint: kDanger,
              label: 'Sign out',
              danger: true,
              onTap: () => session.signOut(),
            ),
          ]),
        ],
      ),
    );
  }

  void _openGroup(BuildContext context, ProfileGroup g) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ProfileGroupPage(
        group: g,
        refreshOn: _changed,
        body: (ctx, refresh) => _groupBody(ctx, g.id, refresh),
      ),
    ));
  }

  /// The rows of one group. Built in the pushed page's own context, so the
  /// Session it watches redraws that page and not only the list behind it.
  List<Widget> _groupBody(BuildContext context, String id, VoidCallback refresh) {
    final session = context.watch<Session>();
    final appLock = context.watch<AppLock?>();
    final theme = Theme.of(context);
    void push(Widget page) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

    switch (id) {
      case 'account':
        return [
          SettingsGroup(title: 'Sign-in', children: [
            SettingsRow(
              icon: Icons.verified_user_outlined,
              tint: const Color(0xFF14A04A),
              label: 'Security',
              value: 'Your protections, and the audit',
              onTap: () => push(const SecurityStatusScreen()),
            ),
            SettingsRow(
              icon: Icons.edit_outlined,
              tint: kBrand,
              label: 'Edit profile',
              value: 'Name and photo',
              onTap: () => _editProfile(context),
            ),
            SettingsRow(
              icon: Icons.lock_outline,
              tint: kModuleColours['vault']!,
              label: 'Change password',
              onTap: () => _changePassword(context),
            ),
            SettingsRow(
              icon: Icons.phonelink_lock_outlined,
              tint: kBrand,
              label: 'Two-step sign-in',
              value: 'A code as well as your password',
              onTap: () => push(const TwoStepSettingsScreen()),
            ),
            SettingsRow(
              key: const Key('signed-in-devices'),
              icon: Icons.devices_outlined,
              tint: const Color(0xFF6D28D9),
              label: 'Signed-in devices',
              value: 'Phones and browsers signed in',
              onTap: () => push(DevicesScreen(appName: widget.brand.name)),
            ),
            // Absent only where no AppLock is provided (some widget tests).
            if (appLock != null)
              SettingsRow(
                icon: Icons.pin_outlined,
                tint: kBrand,
                label: 'App lock',
                value: appLock.enabled ? 'On' : 'Off — recommended',
                onTap: () => push(const AppLockSettingsScreen()),
              ),
          ]),
          SettingsGroup(title: 'History', children: [
            SettingsRow(
              icon: Icons.receipt_long_outlined,
              tint: kModuleColours['insurance']!,
              label: 'Activity log',
              value: 'Added, edited, deleted',
              onTap: () => push(const ActivityScreen()),
            ),
          ]),
          SettingsGroup(title: 'Account', children: [
            SettingsRow(
              icon: Icons.delete_forever_outlined,
              tint: const Color(0xFFDC2626),
              label: 'Delete account',
              value: 'Your sign-in and everything you stored',
              onTap: () => _deleteAccount(context),
            ),
          ]),
        ];

      case 'look':
        // No theme-colour picker: since 2 Dec 2026 the phone has ONE look,
        // Bold+, at the owner's request.
        return [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
            child: ThemeModePicker(
              value: _mode,
              onChanged: (m) {
                setState(() => _mode = m);
                widget.onThemeChanged?.call(m);
                refresh();
              },
            ),
          ),
          SettingsGroup(
            title: 'Home and bottom bar',
            footer: 'Saved on this phone and used straight away.',
            children: [
              SettingsRow(
                icon: Icons.apps_outlined,
                tint: kModuleColours['documents']!,
                label: 'Shortcuts on Home',
                value: '${Customize.homeShortcuts.length}',
                onTap: () async {
                  await showHomeShortcutsSheet(context, allowed: widget.allowed);
                  if (mounted) setState(() {});
                  refresh();
                },
              ),
              if (widget.onCustomiseNav != null)
                SettingsRow(
                  icon: Icons.reorder,
                  tint: kModuleColours['reminders']!,
                  label: 'Rearrange the bottom bar',
                  onTap: widget.onCustomiseNav,
                ),
            ],
          ),
        ];

      case 'notify':
        return [
          // The daily summary is wanted on a phone most of all: it is the
          // device the message arrives on.
          const NotificationSettingsSection(),
          SettingsGroup(title: 'History', children: [
            SettingsRow(
              icon: Icons.notifications_outlined,
              tint: kModuleColours['reminders']!,
              label: 'Notification history',
              onTap: () => push(const NotificationsScreen()),
            ),
          ]),
        ];

      case 'devices':
        return [
          SettingsGroup(
            title: 'Your computer',
            footer: 'On the same Wi-Fi as your computer the phone can talk to '
                'it directly — faster, and it works without the internet. It '
                'checks the computer is really yours before connecting, and '
                'switches back to the internet by itself when you leave.',
            children: [
              SettingsRow(
                icon: Icons.dns_outlined,
                tint: kModuleColours['insurance']!,
                label: 'Address',
                value: session.homeAddress ?? '—',
                onTap: () => _changeAddress(context, session.homeAddress ?? ''),
              ),
              SettingsRow(
                key: const Key('connection-status'),
                icon: session.connectedDirectly
                    ? Icons.wifi_rounded
                    : Icons.public_rounded,
                tint: session.connectedDirectly ? kOk : kBrand,
                label: 'Connection',
                value: connectionStatusText(session),
              ),
              if (session.connectInfo != null &&
                  session.connectInfo!.lan.isNotEmpty)
                SettingsRow(
                  key: const Key('direct-mode'),
                  icon: Icons.router_outlined,
                  tint: const Color(0xFF00897B),
                  label: 'Connect directly on home Wi-Fi',
                  value: directModeLabel(session.directMode),
                  onTap: () => _pickDirectMode(context),
                ),
            ],
          ),
          SettingsGroup(
            title: 'Offline',
            footer: 'Records are kept on this phone too, so the app still works '
                'when your computer is asleep. Anything you change is sent when '
                'you press Sync.',
            children: [
              SettingsRow(
                icon: Icons.cloud_off_outlined,
                tint: kWarn,
                label: 'Working offline',
                onTap: () => push(const OfflineScreen()),
              ),
              SettingsRow(
                icon: Icons.sync,
                tint: kOk,
                label: 'Sync',
                onTap: () => push(const SyncScreen()),
              ),
            ],
          ),
        ];

      case 'storage':
        return [
          SettingsGroup(title: 'Space', children: [
            // Reading how much space photos take configures nothing; changing
            // the location stays on the computer.
            SettingsRow(
              icon: Icons.pie_chart_outline,
              tint: kModuleColours['investments']!,
              label: 'Storage',
              onTap: () => push(StorageScreen(appName: widget.brand.name)),
            ),
          ]),
          SettingsGroup(
            title: 'Lists',
            footer: 'These are the categories and banks the forms offer you.',
            children: [
              SettingsRow(
                icon: Icons.category_outlined,
                tint: kModuleColours['expenses']!,
                label: 'Manage lists',
                value: 'Categories, banks',
                onTap: () => push(const MastersScreen()),
              ),
            ],
          ),
        ];

      case 'licence':
        return [
          // Every state says what it is. The publisher's own installation
          // answers {licensed: false}: it issues licences, so needs none.
          if (_licence == null)
            SettingsGroup(title: 'Your licence', children: [
              SettingsRow(
                key: const Key('licence-state'),
                icon: _licenceFailed ? Icons.error_outline : Icons.hourglass_empty,
                tint: _licenceFailed ? kWarn : theme.colorScheme.outline,
                label: _licenceFailed
                    ? 'Could not read the licence'
                    : 'Reading the licence…',
                value: _licenceFailed ? 'Try again' : null,
                onTap: _licenceFailed
                    ? () {
                        setState(() => _licenceFailed = false);
                        refresh();
                        _loadLicence();
                      }
                    : null,
              ),
            ])
          else if (_licence!['licensed'] != true)
            SettingsGroup(
              title: 'Your licence',
              footer: "This is the publisher's copy of ${widget.brand.name}: it "
                  'issues licences to customers, so it does not need one itself '
                  'and never expires.',
              children: [
                SettingsRow(
                  key: const Key('licence-state'),
                  icon: Icons.verified_outlined,
                  tint: kOk,
                  label: 'Publisher copy',
                  value: 'No licence needed',
                ),
                SettingsRow(
                  icon: Icons.event_outlined,
                  tint: theme.colorScheme.outline,
                  label: 'Valid until',
                  value: 'Never expires',
                ),
              ],
            )
          else
            SettingsGroup(
              title: 'Your licence',
              // Read-only on the phone, and it says so: the key lives on the
              // customer's computer and can only be changed there.
              footer: 'Issued for the copy on your computer. It covers this app '
                  'too — there is no separate licence for the phone. To change '
                  'the licence key, use ${widget.brand.name} on your computer; '
                  'it cannot be changed from the phone.',
              children: [
                SettingsRow(
                  icon: Icons.card_membership_outlined,
                  tint: _licenceTint(),
                  label: '${_licence!['name'] ?? 'Licensed copy'}',
                  value: _licenceState(),
                ),
                if (_licence!['email'] != null &&
                    '${_licence!['email']}'.isNotEmpty)
                  SettingsRow(
                    icon: Icons.person_outline,
                    tint: theme.colorScheme.outline,
                    label: 'Registered to',
                    value: '${_licence!['email']}',
                  ),
                SettingsRow(
                  icon: Icons.event_outlined,
                  tint: theme.colorScheme.outline,
                  label: 'Valid until',
                  // A perpetual licence SAYS so rather than hiding the row.
                  value: _licence!['expires_on'] == null
                      ? 'Never expires'
                      : fmtDate(parseDate('${_licence!['expires_on']}')),
                ),
                if (_licence!['perpetual'] != true &&
                    _licence!['days_left'] != null &&
                    (_licence!['days_left'] as num) >= 0)
                  SettingsRow(
                    icon: Icons.hourglass_bottom_outlined,
                    tint: _licenceTint(),
                    label: 'Days remaining',
                    value: '${_licence!['days_left']}',
                  ),
                if (_licence!['key_id'] != null)
                  SettingsRow(
                    icon: Icons.tag,
                    tint: theme.colorScheme.outline,
                    label: 'Licence number',
                    value: '${_licence!['key_id']}',
                  ),
              ],
            ),
          SettingsGroup(
            title: 'This app',
            footer: 'Everything you see is read from ${widget.brand.name} on your '
                'computer and saved back to it. This app keeps only your sign-in '
                'and a list of which photos it has already sent.',
            children: [
              SettingsRow(
                icon: Icons.info_outline,
                tint: const Color(0xFF9A9DB5),
                label: 'Version',
                value: _version.isEmpty ? '…' : _version,
              ),
              // ASKABLE, not only automatic: the automatic check runs once per
              // cold start, so a build published while the app was open could
              // not be discovered without force-stopping it. It announces its
              // outcome, because a button that might have done nothing is
              // indistinguishable from a broken one.
              if (Platform.isAndroid)
                SettingsRow(
                  icon: Icons.system_update_outlined,
                  tint: const Color(0xFF2E7D32),
                  label: 'Check for updates',
                  value: '',
                  onTap: () => checkForUpdate(
                      context, context.read<Session>(), announce: true),
                ),
            ],
          ),
        ];
    }
    return const [];
  }

  Color _licenceTint() {
    switch ('${_licence?['state'] ?? ''}'.toUpperCase()) {
      case 'OK':
        return kOk;
      case 'EXPIRING':
      case 'GRACE':
        return kWarn;
      default:
        return kDanger;
    }
  }

  /// The state in words, not the server's own token.
  ///
  /// It printed whatever the API said — "ok", "GRACE", "EXPIRING" — which are
  /// names for the code's benefit. "GRACE" in particular tells the one person
  /// who needs to act nothing about what is happening to them, and it is the
  /// state where writing has already stopped working.
  String _licenceState() {
    final days = _licence?['days_left'];
    switch ('${_licence?['state'] ?? ''}'.toUpperCase()) {
      case 'OK':
        return days is int && days > 0 ? '$days days left' : 'Active';
      case 'EXPIRING':
        return days is int ? 'Expires in $days days' : 'Expiring soon';
      case 'GRACE':
        return 'Expired — renew to save changes';
      case 'EXPIRED':
        return 'Expired';
      case 'REVOKED':
        return 'Withdrawn';
      case 'INVALID':
        return 'Not valid';
      case 'MISSING':
        return 'No licence found';
      default:
        return 'Active';
    }
  }

  Future<void> _pickDirectMode(BuildContext context) async {
    final session = context.read<Session>();
    final picked = await showSnMenu<DirectMode>(
      context,
      title: 'Connect directly on home Wi-Fi',
      subtitle: 'When this phone is on the same Wi-Fi as your computer.',
      items: [
        for (final m in DirectMode.values)
          SnMenuItem(
            value: m,
            label: directModeLabel(m),
            hint: switch (m) {
              DirectMode.ask => 'Ask me the first time each visit',
              DirectMode.always => 'Connect directly without asking',
              DirectMode.never => 'Always go over the internet',
            },
            icon: m == session.directMode
                ? Icons.check_circle_rounded
                : Icons.circle_outlined,
          ),
      ],
    );
    if (picked != null) await session.setDirectMode(picked);
  }

  Future<void> _changeAddress(BuildContext context, String current) async {
    final session = context.read<Session>();
    final messenger = ScaffoldMessenger.of(context);

    final typed = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => OwnedControllers(
        initial: [current],
        builder: (ctx, c) => Padding(
        padding: EdgeInsets.fromLTRB(
            22, 0, 22, MediaQuery.of(ctx).viewInsets.bottom + 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Address of your SafeNest',
              style: Theme.of(ctx).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            'On your own Wi-Fi use the computer’s address, like '
            '192.168.1.5:8080 — the phone then talks to it directly and nothing '
            'leaves the house. Away from home, use your web address.',
            textAlign: TextAlign.center,
            style: Theme.of(ctx).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          TextField(
            controller: c[0],
            autofocus: true,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Address',
              hintText: 'safenest.example.com',
            ),
          ),
          const SizedBox(height: 18),
          BrandButton(label: 'Use this address',
              onPressed: () => Navigator.pop(ctx, c[0].text)),
        ]),
      ),
      ),
    );
    if (typed == null) return;
    try {
      final kept = await session.changeAddress(typed);
      messenger.showSnackBar(SnackBar(
        content: Text(kept
            ? 'Now using that address'
            : 'That is a different SafeNest — sign in again'),
      ));
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  /// The full sheet: photo AND name.
  ///
  /// This used to be a single text field. The web app's row has always said
  /// "Change your name or photo", POST/DELETE /api/auth/avatar have always
  /// existed, and the Avatar widget here already renders avatar_url — so the
  /// phone could show a profile picture and had no way to set one.
  Future<void> _editProfile(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const EditProfileSheet(),
    );
    if (saved == true) {
      messenger.showSnackBar(const SnackBar(content: Text('Saved')));
    }
  }

  Future<void> _changePassword(BuildContext context) async {
    final session = context.read<Session>();
    final messenger = ScaffoldMessenger.of(context);

    final typed = await showModalBottomSheet<({String cur, String next})>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => OwnedControllers(
        initial: const ['', ''],
        builder: (ctx, c) => Padding(
        padding: EdgeInsets.fromLTRB(
            22, 0, 22, MediaQuery.of(ctx).viewInsets.bottom + 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Change password', style: Theme.of(ctx).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            'Changing it signs out every other device, including the computer. '
            'That is deliberate — it is what makes a change worth making.',
            textAlign: TextAlign.center,
            style: Theme.of(ctx).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          TextField(
            controller: c[0],
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Current password'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: c[1],
            obscureText: true,
            decoration: const InputDecoration(labelText: 'New password'),
          ),
          const SizedBox(height: 18),
          BrandButton(
              label: 'Change it',
              onPressed: () =>
                  Navigator.pop(ctx, (cur: c[0].text, next: c[1].text))),
        ]),
      ),
      ),
    );
    if (typed == null) return;
    try {
      await session.api.post('/api/auth/change-password', {
        'current_password': typed.cur,
        'new_password': typed.next,
      });
      messenger.showSnackBar(const SnackBar(
          content: Text('Password changed — sign in again with the new one')));
      // token_version was just bumped on the server, so this session is dead.
      // Signing out here is honest; leaving it would mean every later call
      // failing with 401 and no explanation.
      await session.signOut();
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  /// Deleting your own account, which both app stores require. The server
  /// says first whether this account may go — the owner of the copy and the
  /// last administrator may not — so nobody types a password to be refused.
  Future<void> _deleteAccount(BuildContext context) async {
    final session = context.read<Session>();
    final messenger = ScaffoldMessenger.of(context);
    Map info;
    try {
      info = (await session.api.get('/api/auth/delete-account')) as Map;
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
      return;
    }
    if (!context.mounted) return;
    if (info['allowed'] != true) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('This account cannot be deleted'),
          content: Text('${info['reason'] ?? ''} To remove everything, '
              'uninstall the app from the computer it runs on, or contact support.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
          ],
        ),
      );
      return;
    }
    final summary = (info['summary'] as Map?) ?? const {};
    final rows = summary['totalRows'] ?? 0;
    final files = summary['files'] ?? 0;

    final typed = await showModalBottomSheet<({String pw, String word})>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => OwnedControllers(
        initial: const ['', ''],
        builder: (ctx, c) => Padding(
          padding: EdgeInsets.fromLTRB(
              22, 0, 22, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Delete account', style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              'This permanently deletes your sign-in and everything you stored'
              '${rows != 0 || files != 0 ? ' — $rows records and $files files' : ''}. '
              'It cannot be undone.',
              textAlign: TextAlign.center,
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: c[0],
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Your password'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: c[1],
              textCapitalization: TextCapitalization.characters,
              decoration:
                  const InputDecoration(labelText: 'Type DELETE to confirm'),
            ),
            const SizedBox(height: 18),
            BrandButton(
                label: 'Delete my account',
                onPressed: () =>
                    Navigator.pop(ctx, (pw: c[0].text, word: c[1].text))),
          ]),
        ),
      ),
    );
    if (typed == null) return;
    if (typed.word.trim().toUpperCase() != 'DELETE') {
      messenger.showSnackBar(
          const SnackBar(content: Text('Type DELETE to confirm.')));
      return;
    }
    try {
      await session.api.post('/api/auth/delete-account',
          {'password': typed.pw, 'confirm': typed.word});
      messenger.showSnackBar(
          const SnackBar(content: Text('Your account has been deleted')));
      await session.signOut();
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

/// The web app's SettingsGroup — a titled card of rows with an explaining
/// footer. The footer is what makes a long settings screen readable, so it is
/// part of the component rather than an afterthought.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({
    super.key,
    required this.title,
    required this.children,
    this.footer,
  });
  final String title;
  final List<Widget> children;
  final String? footer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text(title,
                  style: theme.textTheme.titleSmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ),
          if (children.isNotEmpty)
            DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(kRadius),
                boxShadow: softShadow(dark),
              ),
              child: Column(children: children),
            ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Text(footer!, style: theme.textTheme.bodySmall),
            ),
        ],
      ),
    );
  }
}

/// The web app's SettingsRow — tinted glyph, label, optional value, 52px tall.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.icon,
    required this.tint,
    required this.label,
    this.value,
    this.trailing,
    this.onTap,
    this.danger = false,
  });
  final IconData icon;
  final Color tint;
  final String label;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(children: [
          Container(
            height: 30,
            width: 30,
            decoration: BoxDecoration(
              color: tint.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 17, color: tint),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(label,
                style: TextStyle(
                    fontSize: 15,
                    color: danger ? kDanger : theme.colorScheme.onSurface)),
          ),
          if (value != null)
            Flexible(
              child: Text(value!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: theme.textTheme.bodySmall),
            ),
          if (trailing != null) ...[const SizedBox(width: 6), trailing!],
          if (onTap != null && trailing == null && !danger) ...[
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, size: 18, color: theme.colorScheme.outline),
          ],
        ]),
      ),
    );
  }
}
