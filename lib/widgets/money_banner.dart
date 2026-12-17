/// What each module's coloured banner says — the subtitle and the up-to-three
/// figures the web's `ModuleScreen` shows (screens/Loans.tsx, Cards.tsx,
/// Insurance.tsx, Investments.tsx, Vault.tsx, Reminders.tsx, Todos.tsx,
/// Habits.tsx — each passes `sub` and `stats`).
///
/// PURE: rows in, words out, so every figure has a test and the phone and the
/// laptop cannot drift into saying different things about the same loans.
library;

import 'package:intl/intl.dart';

import 'sn_banner.dart';

double _n(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
bool _t(Object? v) => v == true || v == 1 || v == '1' || v == 'true';

/// format.ts `money(n, true)`: ₹1.25Cr, ₹12.50L, ₹4.5K, ₹850.
String moneyCompact(num v) {
  final a = v.abs();
  if (a >= 1e7) return '₹${(v / 1e7).toStringAsFixed(2)}Cr';
  if (a >= 1e5) return '₹${(v / 1e5).toStringAsFixed(2)}L';
  if (a >= 1e3) return '₹${(v / 1e3).toStringAsFixed(1)}K';
  return moneyFull(v);
}

/// format.ts `money(n)`: ₹1,24,500 in the Indian grouping.
String moneyFull(num v) =>
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0).format(v);

class MoneyBannerInfo {
  const MoneyBannerInfo({this.subtitle, this.stats = const []});
  final String? subtitle;
  final List<SnBannerStat> stats;
}

/// Done, for reminders (is_done) and to-dos (status) alike.
bool moneyRowDone(Map<String, dynamic> r) =>
    r['is_done'] == 1 || r['is_done'] == true || r['status'] == 'done';

/// The banner for [moduleKey] over [rows]. Unknown modules get a plain count.
MoneyBannerInfo moduleBannerInfo(String moduleKey, List<Map<String, dynamic>> rows) {
  switch (moduleKey) {
    case 'loans':
      final open = rows.where((l) => '${l['status'] ?? ''}' != 'closed').toList();
      final unpaid = open.where((l) => !_t(l['paid_this_month'])).length;
      return MoneyBannerInfo(subtitle: 'Unpaid EMIs first', stats: [
        SnBannerStat(label: 'Outstanding', value: moneyCompact(open.fold<double>(0, (a, l) => a + _n(l['outstanding'])))),
        SnBannerStat(label: 'EMI a month', value: moneyCompact(open.fold<double>(0, (a, l) => a + _n(l['emi'])))),
        SnBannerStat(
            label: 'Unpaid', value: '$unpaid this month', tone: unpaid > 0 ? SnStatTone.warn : SnStatTone.good),
      ]);
    case 'cards':
      // The cards endpoint sends `paid` and `days_left`. This read
      // paid_this_month and days_until, which cards never carry, so it said
      // "Due in 7 days 0" beside a card ten days late (fixed 17 Dec 2026).
      bool paid(Map<String, dynamic> c) => _t(c['paid']) || (c['paid'] == null && _t(c['paid_this_month']));
      final unpaid = rows.where((c) => !paid(c)).toList();
      final late = unpaid.where((c) {
        final d = c['days_left'] ?? c['days_until'];
        return d is num && d < 0;
      }).length;
      return MoneyBannerInfo(subtitle: 'Most urgent first', stats: [
        SnBannerStat(label: 'Cards', value: '${rows.length}'),
        SnBannerStat(label: 'Total limit', value: moneyCompact(rows.fold<double>(0, (a, c) => a + _n(c['credit_limit'])))),
        SnBannerStat(
          label: 'To pay',
          value: unpaid.isEmpty ? 'All paid' : late > 0 ? '${unpaid.length} · $late late' : '${unpaid.length}',
          tone: unpaid.isEmpty ? SnStatTone.good : SnStatTone.warn,
        ),
      ]);
    case 'insurance':
      final perYear = rows.fold<double>(0, (a, p) {
        final f = '${p['frequency'] ?? ''}'.toLowerCase();
        final times = f.startsWith('month')
            ? 12
            : f.startsWith('quarter')
                ? 4
                : f.startsWith('half')
                    ? 2
                    : 1;
        return a + _n(p['premium']) * times;
      });
      return MoneyBannerInfo(subtitle: '${rows.length} ${rows.length == 1 ? 'policy' : 'policies'}', stats: [
        SnBannerStat(label: 'Policies', value: '${rows.length}'),
        SnBannerStat(label: 'Premium a year', value: moneyCompact(perYear)),
        SnBannerStat(label: 'Total cover', value: moneyCompact(rows.fold<double>(0, (a, p) => a + _n(p['sum_assured'])))),
      ]);
    case 'investments':
      final cost = rows.fold<double>(0, (a, i) => a + _n(i['invested_amount']));
      final val = rows.fold<double>(0, (a, i) => a + _n(i['current_value']));
      final up = val >= cost;
      final pct = cost > 0 ? ' · ${((val - cost) / cost * 100).toStringAsFixed(1)}%' : '';
      return MoneyBannerInfo(subtitle: '${rows.length} ${rows.length == 1 ? 'holding' : 'holdings'}', stats: [
        SnBannerStat(label: 'Invested', value: moneyCompact(cost)),
        SnBannerStat(label: 'Value now', value: moneyCompact(val)),
        SnBannerStat(
          label: 'Gain',
          value: '${up ? '+' : '−'}${moneyCompact((val - cost).abs())}$pct',
          tone: up ? SnStatTone.good : SnStatTone.warn,
        ),
      ]);
    case 'vault':
      return MoneyBannerInfo(subtitle: 'AES-256 encrypted', stats: [
        SnBannerStat(label: 'Items', value: '${rows.length}'),
        SnBannerStat(label: 'With password', value: '${rows.where((v) => _t(v['has_password'])).length}'),
      ]);
    case 'reminders':
      final pending = rows.where((r) => !moneyRowDone(r)).toList();
      final overdue = pending.where((r) => r['days'] is num && (r['days'] as num) < 0).length;
      return MoneyBannerInfo(subtitle: 'Due soonest first', stats: [
        SnBannerStat(label: 'Pending', value: '${pending.length}'),
        SnBannerStat(label: 'Overdue', value: '$overdue', tone: overdue > 0 ? SnStatTone.warn : SnStatTone.good),
        SnBannerStat(label: 'Done', value: '${rows.length - pending.length}'),
      ]);
    case 'todos':
      final pending = rows.where((r) => !moneyRowDone(r)).toList();
      final high = pending.where((t) => '${t['priority'] ?? ''}' == 'high').length;
      return MoneyBannerInfo(subtitle: 'High priority first', stats: [
        SnBannerStat(label: 'To do', value: '${pending.length}'),
        SnBannerStat(label: 'High priority', value: '$high', tone: high > 0 ? SnStatTone.warn : null),
        SnBannerStat(label: 'Done', value: '${rows.length - pending.length}'),
      ]);
    case 'habits':
      final active = rows.where((h) => _t(h['active_today'])).length;
      final done = rows.where((h) => _t(h['done_today'])).length;
      return MoneyBannerInfo(subtitle: 'Keep the streak going', stats: [
        SnBannerStat(
          label: 'Today',
          value: '$done/$active done',
          tone: active > 0 && done == active ? SnStatTone.good : null,
        ),
        SnBannerStat(label: 'Habits', value: '${rows.length}'),
      ]);
    default:
      return MoneyBannerInfo(subtitle: '${rows.length} ${rows.length == 1 ? 'record' : 'records'}');
  }
}
