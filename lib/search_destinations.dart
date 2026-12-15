/// Everywhere the app can take you, so the search box can take you there.
///
/// The server searches what a person KEEPS — records, files, photos. It cannot
/// know this app's own screens and settings, and asking it would need the
/// network for something the phone already knows. So the places are listed
/// here, on the phone, and matched as the person types: "dark", "backup",
/// "pin", "excel" each go straight to the screen, with no round trip and with
/// the computer switched off.
///
/// Pure: no Flutter widgets, no I/O, so every rule here is pinned by a test.
library;

import 'package:flutter/material.dart' show IconData, Icons;

class Destination {
  const Destination(this.target, this.title, this.where, this.keywords, this.icon,
      {this.colourKey, this.mod, this.androidOnly = false});

  /// What opening it does:
  ///   `open:<key>`   — the module or tab with that key (the shell's `_open`);
  ///   `screen:<id>`  — a settings screen the search screen pushes itself;
  ///   `profile`      — a setting that only exists on the Profile screen.
  final String target;
  final String title;

  /// Shown under the title: "Module" or "Settings › Account".
  final String where;

  /// Other words people use for it. Spelled the way people type, not the way
  /// the code names things.
  final String keywords;
  final IconData icon;

  /// The module colour to wear, when it is a module.
  final String? colourKey;

  /// The permission it is behind, so a barred module is not offered.
  final String? mod;
  final bool androidOnly;
}

const kDestinations = <Destination>[
  // ── modules ──
  Destination('open:gallery', 'Photos', 'Module',
      'pictures images gallery media videos camera albums people faces favourites',
      Icons.photo_library_outlined, colourKey: 'gallery', mod: 'gallery'),
  Destination('open:documents', 'Files', 'Module',
      'documents drive pdf scans folders papers aadhaar pan passport certificates',
      Icons.folder_outlined, colourKey: 'documents', mod: 'documents'),
  Destination('open:sheets', 'Sheets', 'Module',
      'excel spreadsheet xlsx csv table workbook',
      Icons.grid_on_outlined, colourKey: 'sheets', mod: 'documents'),
  Destination('open:docs', 'Docs', 'Module',
      'word docx document letter resume write report',
      Icons.description_outlined, colourKey: 'docs', mod: 'documents'),
  Destination('open:notes', 'Notes', 'Module', 'checklist list memo write keep',
      Icons.sticky_note_2_outlined, colourKey: 'notes', mod: 'notes'),
  Destination('open:habits', 'Habits', 'Module', 'streak routine goals daily tracker',
      Icons.repeat, colourKey: 'habits', mod: 'habits'),
  Destination('open:vault', 'Passwords', 'Module', 'vault logins accounts secure secrets',
      Icons.lock_outline, colourKey: 'vault', mod: 'vault'),
  Destination('open:memory', 'Life memory', 'Module',
      'memories voice diary journal remember spoken recordings',
      Icons.mic_none, colourKey: 'memory', mod: 'memory'),
  Destination('open:track', 'Family location', 'Module',
      'track map gps where location places family safety',
      Icons.location_on_outlined, colourKey: 'track', mod: 'track'),
  Destination('open:expenses', 'Expenses', 'Module',
      'spend spending money bills income budget transactions payments',
      Icons.account_balance_wallet_outlined, colourKey: 'expenses', mod: 'expenses'),
  Destination('open:reminders', 'Reminders', 'Module', 'due alarm alerts dates bills due',
      Icons.notifications_active_outlined, colourKey: 'reminders', mod: 'reminders'),
  Destination('open:todos', 'Tasks', 'Module', 'todo to-do jobs checklist',
      Icons.check_circle_outline, colourKey: 'todos', mod: 'todos'),
  Destination('open:cards', 'Credit cards', 'Module', 'cards bank statement billing',
      Icons.credit_card, colourKey: 'cards', mod: 'cards'),
  Destination('open:loans', 'Loans', 'Module', 'emi borrow lender home loan',
      Icons.account_balance_outlined, colourKey: 'loans', mod: 'loans'),
  Destination('open:insurance', 'Insurance', 'Module',
      'policy policies premium cover health life vehicle',
      Icons.shield_outlined, colourKey: 'insurance', mod: 'insurance'),
  Destination('open:investments', 'Investments', 'Module',
      'sip mutual funds stocks shares fd deposit gold portfolio',
      Icons.trending_up, colourKey: 'investments', mod: 'investments'),
  Destination('open:modules', 'All modules', 'App', 'apps everything menu list',
      Icons.apps),

  // ── settings ──
  Destination('profile', 'Edit profile', 'Settings › Account',
      'name photo picture avatar account me', Icons.edit_outlined),
  Destination('profile', 'Change password', 'Settings › Account',
      'password security reset', Icons.lock_reset),
  Destination('screen:twostep', 'Two-step sign-in', 'Settings › Account',
      '2fa otp code verification security two factor', Icons.phonelink_lock_outlined),
  Destination('screen:applock', 'App lock', 'Settings › Account',
      'pin fingerprint biometric face lock security', Icons.pin_outlined),
  Destination('profile', 'Theme', 'Settings › Appearance',
      'dark mode light night appearance colours look', Icons.dark_mode_outlined),
  Destination('screen:shortcuts', 'Shortcuts on Home', 'Settings › Personalise',
      'home tiles customise customize quick buttons', Icons.apps_outlined),
  Destination('profile', 'Rearrange the bottom bar', 'Settings › Personalise',
      'tabs navigation bar customise customize menu reorder', Icons.reorder),
  Destination('screen:offline', 'Working offline', 'Settings › Your computer',
      'offline no internet computer asleep', Icons.cloud_off_outlined),
  Destination('screen:sync', 'Sync', 'Settings › Your computer',
      'synchronise synchronize upload send changes refresh', Icons.sync),
  Destination('screen:backup', 'Back up this phone', 'Settings › Media',
      'backup upload photos camera roll copy phone', Icons.backup_outlined),
  Destination('screen:masters', 'Manage lists', 'Settings › Customization',
      'categories banks lists masters dropdown options', Icons.category_outlined),
  Destination('profile', 'Daily summary', 'Settings › Notifications',
      'notification email digest summary alerts morning', Icons.mark_email_unread_outlined),
  Destination('screen:notifications', 'Notifications', 'Settings › My data',
      'alerts inbox messages bell', Icons.notifications_outlined),
  Destination('screen:activity', 'Activity log', 'Settings › My data',
      'history audit log logins activity', Icons.receipt_long_outlined),
  Destination('screen:storage', 'Storage', 'Settings › My data',
      'space disk drive full usage size', Icons.pie_chart_outline),
  Destination('profile', 'Your licence', 'Settings',
      'license licence key validity expiry plan', Icons.card_membership_outlined),
  Destination('profile', 'Computer address', 'Settings › This app',
      'server url address connection ip computer', Icons.dns_outlined),
  Destination('profile', 'Connect on home Wi-Fi', 'Settings › This app',
      'wifi direct lan local network connection', Icons.router_outlined),
  Destination('screen:updates', 'Check for updates', 'Settings › This app',
      'update version upgrade new latest', Icons.system_update_outlined,
      androidOnly: true),
  Destination('profile', 'App version', 'Settings › This app', 'version about build',
      Icons.info_outline),
  Destination('profile', 'Sign out', 'Settings', 'logout log out exit leave',
      Icons.logout),
];

const _stop = {
  'a', 'an', 'the', 'my', 'me', 'to', 'of', 'in', 'on', 'for', 'and', 'or',
  'open', 'go', 'show', 'how', 'where', 'is', 'change', 'set', 'settings',
  'setting', 'turn', 'i', 'do',
};

final _word = RegExp(r'[a-z0-9]+');

List<String> _words(String s) =>
    _word.allMatches(s.toLowerCase()).map((m) => m.group(0)!).toList();

/// Edit distance counting a swap of two letters as one, stopping past [cap].
int editDistance(String a, String b, int cap) {
  if ((a.length - b.length).abs() > cap) return cap + 1;
  List<int>? prev2;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    var rowMin = cur[0];
    for (var j = 1; j <= b.length; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      var v = [prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost]
          .reduce((x, y) => x < y ? x : y);
      if (prev2 != null &&
          i > 1 &&
          j > 1 &&
          a[i - 1] == b[j - 2] &&
          a[i - 2] == b[j - 1] &&
          prev2[j - 2] + 1 < v) {
        v = prev2[j - 2] + 1;
      }
      cur[j] = v;
      if (v < rowMin) rowMin = v;
    }
    if (rowMin > cap) return cap + 1;
    prev2 = prev;
    prev = cur;
  }
  return prev[b.length];
}

double _hit(String term, List<String> words, String text, {required bool headline}) {
  if (words.contains(term)) return 1.0;
  if (words.any((w) => w.startsWith(term))) return 0.85;
  if (headline && term.length >= 3 && text.contains(term)) return 0.7;
  final cap = term.length < 4 ? 0 : term.length < 8 ? 1 : 2;
  if (cap == 0) return 0;
  for (final w in words) {
    if (editDistance(term, w, cap) <= cap) return 0.45;
    if (term.length >= 5 &&
        w.length > term.length &&
        editDistance(term, w.substring(0, term.length), cap) <= cap) {
      return 0.45;
    }
  }
  return 0;
}

/// The places matching [query], best first. Every word must match somewhere
/// (title, other names for it, or where it lives); typos of a letter or two
/// still match. [allowed] hides modules this account may not open; [android]
/// hides what only exists on Android.
List<Destination> matchDestinations(String query,
    {Set<String>? allowed, bool android = true, int max = 5}) {
  final terms = [for (final w in _words(query)) if (!_stop.contains(w)) w];
  if (terms.isEmpty) return const [];
  final q = query.trim().toLowerCase();
  final scored = <(double, int, Destination)>[];
  for (var i = 0; i < kDestinations.length; i++) {
    final d = kDestinations[i];
    if (d.androidOnly && !android) continue;
    if (d.mod != null && allowed != null && !_permits(allowed, d.mod!)) continue;
    final title = d.title.toLowerCase();
    final fields = [
      (_words(title), title, 1.0, true),
      (_words(d.keywords), d.keywords, 0.8, false),
      (_words(d.where), d.where.toLowerCase(), 0.4, false),
    ];
    var total = 0.0;
    var all = true;
    for (final t in terms) {
      var best = 0.0;
      for (final (words, text, weight, headline) in fields) {
        final h = _hit(t, words, text, headline: headline) * weight;
        if (h > best) best = h;
      }
      if (best == 0) {
        all = false;
        break;
      }
      total += best;
    }
    if (!all) continue;
    if (title.startsWith(q)) total += 0.6;
    scored.add((total, i, d));
  }
  scored.sort((a, b) => a.$1 != b.$1 ? b.$1.compareTo(a.$1) : a.$2.compareTo(b.$2));
  return [for (final s in scored.take(max)) s.$3];
}

/// The server's permission key for To-dos is "todo"; the phone's is "todos".
bool _permits(Set<String> allowed, String mod) =>
    allowed.contains(mod) ||
    (mod.endsWith('s') && allowed.contains(mod.substring(0, mod.length - 1)));
