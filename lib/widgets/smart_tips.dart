// The smart features' screens on the phone, matching the web (8 Dec 2026):
// this month against the usual and repeat payments (Expenses), which loan to
// pay off first and the prepay planner (Loans), the best card today (Cards),
// password health (Vault), and dates read from words (To-do, Reminders).
//
// Each widget takes a `load` callback instead of reaching for the session, so
// it stays testable and the screen decides where the data comes from. Every
// one is a hint: a failure hides it and the screen works exactly as before.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../dates.dart';

typedef JsonLoad = Future<Map<String, dynamic>> Function();

final _inr = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
String _money(Object? v) {
  final n = v is num ? v : num.tryParse('${v ?? ''}');
  return n == null ? '' : _inr.format(n);
}

double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

String _date(Object? iso) {
  final d = parseDate('${iso ?? ''}');
  return d == null ? '' : fmtDate(d);
}

/// The card every tip sits in: the screen's own card shape, theme colours.
class _TipCard extends StatelessWidget {
  const _TipCard({required this.title, required this.children, this.trailing});
  final String title;
  final Widget? trailing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Text(title.toUpperCase(),
                style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700, letterSpacing: .5, color: theme.colorScheme.onSurfaceVariant)),
          ),
          ?trailing,
        ]),
        const SizedBox(height: 6),
        ...children,
      ]),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.title, this.sub, this.lead, this.end, this.onTap});
  final String title;
  final String? sub;
  final Widget? lead;
  final Widget? end;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(children: [
        if (lead != null) ...[lead!, const SizedBox(width: 10)],
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
            if (sub != null && sub!.isNotEmpty)
              Text(sub!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ]),
        ),
        if (end != null) ...[const SizedBox(width: 8), end!],
      ]),
    );
    return onTap == null ? body : InkWell(borderRadius: BorderRadius.circular(8), onTap: onTap, child: body);
  }
}

Widget _badge(BuildContext context, String text, {bool first = false, Color? colour}) {
  final theme = Theme.of(context);
  final bg = colour ?? (first ? theme.colorScheme.primary : theme.colorScheme.surfaceContainerHighest);
  final fg = colour != null || first ? Colors.white : theme.colorScheme.onSurfaceVariant;
  return Container(
    constraints: const BoxConstraints(minWidth: 26),
    height: 26,
    padding: const EdgeInsets.symmetric(horizontal: 5),
    alignment: Alignment.center,
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
    child: Text(text, style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: 12.5)),
  );
}

Widget _pill(String text, Color fg, Color bg) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
      child: Text(text, style: TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.w700)),
    );

/// Loads once, and again whenever `version` changes (the list was reloaded).
abstract class _Loaded extends StatefulWidget {
  const _Loaded({super.key, required this.load, this.version});
  final JsonLoad load;
  final Object? version;
  Widget buildWith(BuildContext context, Map<String, dynamic> data);

  @override
  State<_Loaded> createState() => _LoadedState();
}

class _LoadedState extends State<_Loaded> {
  Map<String, dynamic>? _data;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void didUpdateWidget(covariant _Loaded old) {
    super.didUpdateWidget(old);
    if (!identical(old.version, widget.version)) _fetch();
  }

  Future<void> _fetch() async {
    try {
      final d = await widget.load();
      if (mounted) setState(() => _data = d);
    } catch (_) {
      // A hint only: offline or refused, the screen carries on without it.
    }
  }

  @override
  Widget build(BuildContext context) =>
      _data == null ? const SizedBox.shrink() : widget.buildWith(context, _data!);
}

// ─────────────────────────────────────────────────────────────── Expenses

/// This month against the usual months, where it will end, and repeat payments.
class ExpenseInsights extends _Loaded {
  const ExpenseInsights({super.key, required super.load, super.version});

  @override
  Widget buildWith(BuildContext context, Map<String, dynamic> d) {
    final theme = Theme.of(context);
    final o = (d['outlook'] as Map?)?.cast<String, dynamic>() ?? const {};
    final rec = ((d['recurring'] as List?) ?? const []).cast<Map>().take(6).toList();
    final compared = _num(o['months_compared']).round();
    final unusual = ((o['unusual'] as List?) ?? const []).cast<Map>().take(2);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (compared > 0)
        _TipCard(title: 'This month', children: [
          Text(_money(o['spent']), style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
          if (_num(o['forecast']) > _num(o['spent']))
            Text('≈ ${_money(o['forecast'])} by month end',
                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700, color: const Color(0xFFC2410C))),
          Text('Usual: ${_money(o['usual'])} · compared with $compared month${compared == 1 ? '' : 's'}',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          for (final c in unusual)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
              decoration: BoxDecoration(
                  color: const Color(0xFFC2410C).withValues(alpha: 0.10), borderRadius: BorderRadius.circular(8)),
              child: Text(
                '${c['category']} ${_money(c['so_far'])} · '
                '${_num(c['usual']) > 0 ? '${(_num(c['so_far']) / _num(c['usual'])).toStringAsFixed(1)}× your usual ${_money(c['usual'])}' : 'more than usual'}',
                style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
        ]),
      if (rec.isNotEmpty)
        _TipCard(
          title: 'Repeat payments',
          trailing: Text('${_money(d['recurring_per_month'])} / month',
              style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w800)),
          children: [
            for (final r in rec)
              _Row(
                title: '${r['merchant']}',
                sub: [
                  _cap('${r['every']}'),
                  if (r['every'] != 'monthly') '${_money(r['per_month'])} a month',
                  'next ${_date(r['next_due'])}',
                  if (r['went_up'] == true) 'up from ${_money(r['usual'])}',
                ].join(' · '),
                end: Text(_money(r['amount']), style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
          ],
        ),
    ]);
  }
}

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

// ─────────────────────────────────────────────────────────────── Loans

/// Which loan spare money should go to first. Only shown for two or more.
class PayoffOrder extends _Loaded {
  const PayoffOrder({super.key, required super.load, super.version, required this.onOpen});
  final ValueChanged<int> onOpen;

  @override
  Widget buildWith(BuildContext context, Map<String, dynamic> d) {
    final order = ((d['order'] as List?) ?? const []).cast<Map>();
    if (order.length < 2) return const SizedBox.shrink();
    return _TipCard(title: 'Pay off first', children: [
      Text('Spare money saves the most on the highest interest rate.',
          style: Theme.of(context).textTheme.bodySmall),
      for (var i = 0; i < order.length && i < 4; i++)
        _Row(
          lead: _badge(context, '${i + 1}', first: i == 0),
          title: '${order[i]['lender']}',
          sub: [
            '${order[i]['rate']}% · ${_money(order[i]['outstanding'])} left',
            if (order[i]['saves_per_10k'] != null) '₹10,000 extra saves ${_money(order[i]['saves_per_10k'])}',
          ].join('\n'),
          onTap: () => onOpen(_num(order[i]['id']).round()),
        ),
    ]);
  }
}

/// What a one-off prepayment or a bigger EMI would do to one loan.
class PrepayPlanner extends StatefulWidget {
  const PrepayPlanner({super.key, required this.load, this.tone});

  /// ('lump' | 'extra', amount) → the server's `loan.result`, or null.
  final Future<Map<String, dynamic>?> Function(String mode, double amount) load;
  final Color? tone;

  @override
  State<PrepayPlanner> createState() => _PrepayPlannerState();
}

class _PrepayPlannerState extends State<PrepayPlanner> {
  String _mode = 'lump';
  final _amount = TextEditingController();
  Timer? _debounce;
  Map<String, dynamic>? _res;
  bool _none = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _amount.dispose();
    super.dispose();
  }

  void _ask() {
    _debounce?.cancel();
    final n = double.tryParse(_amount.text.replaceAll(',', '').trim()) ?? 0;
    if (n <= 0) {
      setState(() {
        _res = null;
        _none = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      try {
        final r = await widget.load(_mode, n);
        if (mounted) {
          setState(() {
            _res = r;
            _none = r == null;
          });
        }
      } catch (_) {
        // The planner is optional; nothing to say if it cannot be reached.
      }
    });
  }

  static String _months(int n) {
    final y = n ~/ 12, m = n % 12;
    final s = [if (y > 0) '$y yr', if (m > 0) '$m mo'].join(' ');
    return s.isEmpty ? '0 mo' : s;
  }

  static String _closes(int months) {
    final n = DateTime.now();
    return DateFormat('MMM yyyy').format(DateTime(n.year, n.month + months, 1));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = _res;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Prepay planner', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'lump', label: Text('Pay once now')),
            ButtonSegment(value: 'extra', label: Text('Extra every month')),
          ],
          selected: {_mode},
          showSelectedIcon: false,
          onSelectionChanged: (s) {
            setState(() => _mode = s.first);
            _ask();
          },
        ),
        const SizedBox(height: 10),
        TextField(
          key: const ValueKey('prepay-amount'),
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
              labelText: _mode == 'lump' ? 'Amount to prepay' : 'Extra a month', prefixText: '₹ '),
          onChanged: (_) => _ask(),
        ),
        if (_none)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Add the outstanding amount, EMI and interest rate to see what a prepayment saves.',
                style: theme.textTheme.bodySmall),
          ),
        if (r != null)
          Container(
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
                color: const Color(0xFF16A34A).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${_money(r['interest_saved'])} interest saved',
                  key: const ValueKey('prepay-saved'),
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              Text(
                _num(r['months_saved']) > 0
                    ? '${_months(_num(r['months_saved']).round())} earlier · closes ${_closes(_num(r['months_after']).round())}'
                    : 'Closes ${_closes(_num(r['months_after']).round())}',
                style: theme.textTheme.bodySmall,
              ),
            ]),
          ),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────── Cards

/// The card to buy with today for the longest interest-free wait.
class BestCardTip extends _Loaded {
  const BestCardTip({super.key, required super.load, super.version});

  @override
  Widget buildWith(BuildContext context, Map<String, dynamic> d) {
    final cards = ((d['cards'] as List?) ?? const []).cast<Map>();
    if (cards.isEmpty) return const SizedBox.shrink();
    String name(Map c) => '${c['bank']}${'${c['last4'] ?? ''}'.isEmpty ? '' : ' ••${c['last4']}'}';
    final top = cards.first;
    return _TipCard(title: 'Best card today', children: [
      _Row(
        lead: _badge(context, '✓', first: true),
        title: 'Use ${name(top)} today',
        sub: '${top['days']} days interest-free · bill due ${_date(top['due'])}',
      ),
      for (final c in cards.skip(1).take(3))
        _Row(
          lead: _badge(context, '${c['days']}'),
          title: name(c),
          sub: '${c['days']} days today · best day to buy: ${_date(c['best_day'])}',
        ),
      if (cards.any((c) => c['estimated'] == true))
        Text('Assumes each statement comes about 20 days before its due date.',
            style: Theme.of(context).textTheme.bodySmall),
    ]);
  }
}

// ─────────────────────────────────────────────────────────────── Vault

/// Weak and reused passwords. Only names and reasons arrive, never a password.
class PasswordHealthCard extends _Loaded {
  const PasswordHealthCard({super.key, required super.load, super.version, required this.onOpen});
  final ValueChanged<int> onOpen;

  @override
  Widget buildWith(BuildContext context, Map<String, dynamic> d) {
    final theme = Theme.of(context);
    final checked = _num(d['checked']).round();
    if (checked == 0) return const SizedBox.shrink();
    final items = ((d['items'] as List?) ?? const []).cast<Map>();
    final names = {for (final i in items) _num(i['id']).round(): '${i['title'] ?? ''}'};
    List reused(Map i) => (i['reused_with'] as List?) ?? const [];
    final bad = items.where((i) => _num(i['score']) < 3 || reused(i).isNotEmpty).toList()
      ..sort((a, b) {
        final s = _num(a['score']).compareTo(_num(b['score']));
        return s != 0 ? s : reused(b).length.compareTo(reused(a).length);
      });
    final score = _num(d['score']).round();
    final (fg, bg) = score >= 80
        ? (const Color(0xFF15803D), const Color(0xFFDCFCE7))
        : score >= 50
            ? (const Color(0xFFB45309), const Color(0xFFFEF3C7))
            : (const Color(0xFFB91C1C), const Color(0xFFFEE2E2));
    return _TipCard(title: 'Password health', children: [
      Row(children: [
        Container(
          width: 46,
          height: 46,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
          child: Text('$score', style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: 17)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${checked - bad.length} of $checked passwords are fine',
                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
            Text('${d['weak']} weak · ${d['reused']} used on more than one site', style: theme.textTheme.bodySmall),
          ]),
        ),
      ]),
      const SizedBox(height: 4),
      for (final i in bad.take(6))
        _Row(
          lead: _num(i['score']) <= 1
              ? _pill('${i['label']}', const Color(0xFFB91C1C), const Color(0xFFFEE2E2))
              : _pill(reused(i).isNotEmpty ? 'Reused' : 'Could be stronger', const Color(0xFF92400E),
                  const Color(0xFFFEF3C7)),
          title: '${i['title']}',
          sub: reused(i).isNotEmpty
              ? 'Same as ${reused(i).map((j) => names[_num(j).round()] ?? 'another item').take(3).join(', ')}'
              : (((i['reasons'] as List?) ?? const []).isEmpty ? '' : '${(i['reasons'] as List).first}'),
          end: Text('Change', style: TextStyle(fontWeight: FontWeight.w700, color: theme.colorScheme.primary)),
          onTap: () => onOpen(_num(i['id']).round()),
        ),
      if (bad.length > 6) Text('and ${bad.length - 6} more', style: theme.textTheme.bodySmall),
      const SizedBox(height: 4),
      Text('Checked on your SafeNest server. Nothing is sent anywhere else.', style: theme.textTheme.bodySmall),
    ]);
  }
}

// ─────────────────────────────────────────────────── To-do and Reminders

/// What the words say: date, time, repeat, and the title that will be saved.
class PlainWordChips extends StatelessWidget {
  const PlainWordChips({super.key, required this.parsed, this.showTime = true});
  final Map<String, dynamic> parsed;
  final bool showTime;

  static String _clock(String t) {
    final p = t.split(':');
    final h = int.tryParse(p[0]) ?? 0, m = int.tryParse(p.length > 1 ? p[1] : '') ?? 0;
    return '${h % 12 == 0 ? 12 : h % 12}:${m.toString().padLeft(2, '0')} ${h < 12 ? 'am' : 'pm'}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const fg = Color(0xFF5B21B6), bg = Color(0xFFEDE9FE);
    final rec = '${parsed['recurrence'] ?? 'none'}';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 6, runSpacing: 6, children: [
        if (parsed['due_date'] != null) _pill('📅 ${_date(parsed['due_date'])}', fg, bg),
        if (showTime && parsed['due_time'] != null) _pill('⏰ ${_clock('${parsed['due_time']}')}', fg, bg),
        if (rec != 'none') _pill('↻ Repeats $rec', fg, bg),
        if (parsed['priority'] == 'high') _pill('! High priority', const Color(0xFFB91C1C), const Color(0xFFFEE2E2)),
      ]),
      const SizedBox(height: 4),
      Text('Saves as “${parsed['title']}”. Change anything in the fields below.', style: theme.textTheme.bodySmall),
    ]);
  }
}
