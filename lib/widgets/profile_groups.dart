/// Profile's group layout, the same groups and colours as the web app's
/// Profile (screens/Profile.tsx, PROFILE_GROUPS). Photos & backup is not a
/// group: photos are uploaded and backed up from the Photos screen. The phone
/// also leaves out the Administration group: user management and licence issuing are done at the
/// computer.
library;

import 'package:flutter/material.dart';

import '../theme.dart';

class ProfileGroup {
  const ProfileGroup(this.id, this.label, this.sub, this.icon, this.colour);
  final String id;
  final String label;
  final String sub;
  final IconData icon;
  final Color colour;
}

const kProfileGroups = <ProfileGroup>[
  ProfileGroup('account', 'Account & security', 'Password, two-step, app lock',
      Icons.shield_outlined, Color(0xFF2457E6)),
  ProfileGroup('look', 'Look & feel', 'Light, dark, Home and bottom bar',
      Icons.palette_outlined, Color(0xFF7C4DDB)),
  ProfileGroup('notify', 'Notifications', 'Daily summary and history',
      Icons.notifications_none_rounded, Color(0xFFE08A1E)),
  ProfileGroup('devices', 'Connect devices', 'Address, home Wi-Fi, offline',
      Icons.wifi_rounded, Color(0xFF1D8FC4)),
  ProfileGroup('storage', 'Storage & data', 'Space used, lists',
      Icons.storage_rounded, Color(0xFF5A6478)),
  ProfileGroup('licence', 'Licence & updates', 'Licence, version, updates',
      Icons.card_membership_outlined, Color(0xFFC2417A)),
];

/// The pastel chip behind a group's glyph.
Color groupTint(BuildContext context, Color c, [double light = 0.14]) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return Color.lerp(Theme.of(context).colorScheme.surface, c, dark ? light + 0.08 : light)!;
}

class ProfileGroupRow extends StatelessWidget {
  const ProfileGroupRow({
    super.key,
    required this.group,
    required this.status,
    required this.onTap,
  });
  final ProfileGroup group;
  final String status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: groupTint(context, group.colour),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(group.icon, size: 19, color: group.colour),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(group.label,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(height: 1),
                Text(status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          Icon(Icons.chevron_right, size: 20, color: theme.colorScheme.outline),
        ]),
      ),
    );
  }
}

/// One group, opened. A pastel title card in the group's colour, then its rows.
class ProfileGroupPage extends StatefulWidget {
  const ProfileGroupPage(
      {super.key, required this.group, required this.body, this.refreshOn});
  final ProfileGroup group;

  /// Redraws the page when it fires — for data that arrives after it opened.
  final Listenable? refreshOn;
  final List<Widget> Function(BuildContext context, VoidCallback refresh) body;

  @override
  State<ProfileGroupPage> createState() => _ProfileGroupPageState();
}

class _ProfileGroupPageState extends State<ProfileGroupPage> {
  @override
  void initState() {
    super.initState();
    widget.refreshOn?.addListener(_redraw);
  }

  @override
  void dispose() {
    widget.refreshOn?.removeListener(_redraw);
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.group;
    final theme = Theme.of(context);
    final titleColour = Color.lerp(g.colour, theme.colorScheme.onSurface, 0.3);
    return Scaffold(
      appBar: AppBar(),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: groupTint(context, g.colour, 0.12),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: g.colour,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(g.icon, color: Colors.white, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(g.label,
                          style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: titleColour)),
                      Text(g.sub, style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
              ]),
            ),
          ),
          ...widget.body(context, () => setState(() {})),
        ],
      ),
    );
  }
}

/// Light / Dark / Auto as three picture cards, each a tiny drawing of the app
/// in that mode, instead of three identical text rows.
class ThemeModePicker extends StatelessWidget {
  const ThemeModePicker({super.key, required this.value, required this.onChanged});
  final ThemeMode value;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget card(ThemeMode m, String label) {
      final on = value == m;
      return Expanded(
        child: Semantics(
          selected: on,
          button: true,
          label: label,
          child: GestureDetector(
            key: Key('theme-${m.name}'),
            onTap: () => onChanged(m),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: on ? kBrand : theme.colorScheme.outlineVariant,
                    width: on ? 2 : 1),
                boxShadow: on
                    ? [BoxShadow(color: kBrand.withValues(alpha: 0.18), blurRadius: 0, spreadRadius: 3)]
                    : null,
              ),
              child: Column(children: [
                _MiniApp(mode: m),
                const SizedBox(height: 6),
                Text(label,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                        color: on ? kBrand : theme.colorScheme.onSurface)),
              ]),
            ),
          ),
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text('Mode',
            style: theme.textTheme.titleSmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ),
      Row(children: [
        card(ThemeMode.light, 'Light'),
        const SizedBox(width: 8),
        card(ThemeMode.dark, 'Dark'),
        const SizedBox(width: 8),
        card(ThemeMode.system, 'Auto'),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
        child: Text('Auto follows the phone, so it changes with your system setting.',
            style: theme.textTheme.bodySmall),
      ),
    ]);
  }
}

class _MiniApp extends StatelessWidget {
  const _MiniApp({required this.mode});
  final ThemeMode mode;

  @override
  Widget build(BuildContext context) {
    Widget half(bool dark) => Expanded(
          child: Container(
            color: dark ? const Color(0xFF1B2030) : Colors.white,
            child: Column(children: [
              Container(height: 9, color: dark ? const Color(0xFF262C40) : const Color(0xFFECEFF6)),
              const Spacer(),
              Container(height: 7, color: dark ? const Color(0xFF20263A) : const Color(0xFFF3F5FA)),
            ]),
          ),
        );
    return ClipRRect(
      borderRadius: BorderRadius.circular(7),
      child: Container(
        height: 54,
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFDFE3EE)),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(children: [
          if (mode == ThemeMode.light) half(false),
          if (mode == ThemeMode.dark) half(true),
          if (mode == ThemeMode.system) ...[half(false), half(true)],
        ]),
      ),
    );
  }
}
