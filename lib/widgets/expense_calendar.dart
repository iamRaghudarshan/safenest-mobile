/// Expenses as a month you can see at a glance — the phone half of the web's
/// screens/Expenses.tsx (`.exp-cal`, `.exp-day`, the day popup).
///
/// Every day shows what was spent (and earned) on it, shaded by how heavy the
/// day was, so the month's shape is visible without reading a list. Tapping a
/// day opens ONE popup for that date: its entries, each editable or deletable,
/// and a form to add another. Under the calendar sit "Where it went" by
/// category and the latest entries, as beside it on a computer.
///
/// It works off the rows the screen already holds (no new endpoint), grouping
/// them by `txn_date`. The sums are pure functions so each figure has a test.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../dates.dart';
import 'money_banner.dart';
import 'money_form.dart';
import 'sn_banner.dart';
import 'sn_menu.dart';
import 'sn_name_dialog.dart';
import 'sn_pickers.dart';
import 'sn_tone.dart';

// ─────────────────────────────────────────────────────────── vocabulary

/// The web's EXP_CATS / INC_CATS / METHODS, word for word.
const kExpenseCats = ['Food', 'Groceries', 'Transport', 'Shopping', 'Bills', 'Health', 'Entertainment', 'Rent', 'Education', 'Others'];
const kIncomeCats = ['Salary', 'Business', 'Freelance', 'Interest', 'Dividend', 'Rental', 'Gift', 'Others'];
const kExpenseMethods = ['UPI', 'Card', 'Cash', 'Netbanking', 'Wallet'];

const kExpenseMonths = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/// The banner's orange (`--fb2` of `.exp-band`) — the tone of the day popup.
const kExpenseTone = Color(0xFFEA580C);
const _kOutInk = Color(0xFF9A3412);
const _kInInk = Color(0xFF15803D);
const _kHeat = Color(0xFFF97316);
const _kWeekend = Color(0xFFBE123C);

const _cats = <(String, String, Color)>[
  ('food', '🍔', Color(0xFFF59E0B)), ('groc', '🛒', Color(0xFF10B981)),
  ('transport', '🚗', Color(0xFF3B82F6)), ('shop', '🛍️', Color(0xFFEC4899)),
  ('bill', '📄', Color(0xFF8B5CF6)), ('health', '💊', Color(0xFFEF4444)),
  ('entertain', '🎬', Color(0xFFF43F5E)), ('educat', '📚', Color(0xFF14B8A6)),
  ('salary', '💰', Color(0xFF10B981)), ('business', '💼', Color(0xFF0EA5E9)),
  ('freelance', '💻', Color(0xFF8B5CF6)), ('interest', '🏦', Color(0xFF10B981)),
  ('dividend', '📈', Color(0xFF10B981)), ('rental', '🏢', Color(0xFF0EA5E9)),
  ('rent', '🏠', Color(0xFF6366F1)), ('gift', '🎁', Color(0xFFEC4899)),
];

/// Category → emoji and colour, matched by keyword so "Food & Dining" is Food
/// (web `catMeta`).
({String emoji, Color colour}) expenseCatMeta(String category) {
  final s = category.toLowerCase();
  for (final c in _cats) {
    if (s.contains(c.$1)) return (emoji: c.$2, colour: c.$3);
  }
  return (emoji: '💸', colour: const Color(0xFF64748B));
}

/// Short money for a calendar cell: ₹850, ₹2.4k, ₹1.2L (web `short`).
String expenseShort(num n) {
  if (n >= 100000) return '₹${(n / 100000).toStringAsFixed(n >= 1000000 ? 0 : 1)}L';
  if (n >= 1000) return '₹${(n / 1000).toStringAsFixed(n >= 10000 ? 0 : 1)}k';
  return '₹${n.round()}';
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// "Today", "Yesterday", or dd-mm-yyyy (web `dayLabel`).
String expenseDayLabel(DateTime d, {DateTime? now}) {
  final t = _day(now ?? DateTime.now());
  final x = _day(d);
  if (x == t) return 'Today';
  if (x == t.subtract(const Duration(days: 1))) return 'Yesterday';
  return fmtDate(x);
}

double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
bool _isIncome(Map<String, dynamic> r) => '${r['kind'] ?? ''}' == 'income';

// ─────────────────────────────────────────────────────────── the arithmetic

/// One day's totals.
class ExpenseDay {
  ExpenseDay();
  double out = 0, inc = 0;
  int n = 0;
}

/// Everything the banner, the calendar and the side cards say about a month.
class ExpenseMonthTotals {
  const ExpenseMonthTotals({
    required this.income,
    required this.spent,
    required this.perDay,
    required this.byCategory,
    required this.avgPerDay,
    required this.entries,
  });
  final double income, spent;

  /// Keyed by midnight. Covers the visible grid, which includes the edges of
  /// the neighbouring months, as the web's does.
  final Map<DateTime, ExpenseDay> perDay;

  /// Spending by category, biggest first.
  final List<MapEntry<String, double>> byCategory;

  /// Spent ÷ days so far (this month) or days in the month (any other).
  final double avgPerDay;

  /// This month's rows, newest first.
  final List<Map<String, dynamic>> entries;

  double get saved => income - spent > 0 ? income - spent : 0;

  /// Saved as a share of income, or null with no income.
  int? get savedPct => income > 0 ? (saved / income * 100).round() : null;
}

ExpenseMonthTotals expenseMonthTotals(
  List<Map<String, dynamic>> rows, {
  required DateTime month,
  String dateField = 'txn_date',
  String amountField = 'amount',
  DateTime? now,
}) {
  final today = _day(now ?? DateTime.now());
  var income = 0.0, spent = 0.0;
  final perDay = <DateTime, ExpenseDay>{};
  final cats = <String, double>{};
  final entries = <(DateTime, Map<String, dynamic>)>[];
  for (final r in rows) {
    final d = parseDate('${r[dateField] ?? ''}');
    if (d == null) continue;
    final k = _day(d);
    final a = _num(r[amountField]);
    final v = perDay.putIfAbsent(k, ExpenseDay.new);
    if (_isIncome(r)) {
      v.inc += a;
    } else {
      v.out += a;
    }
    v.n++;
    if (k.year != month.year || k.month != month.month) continue;
    entries.add((k, r));
    if (_isIncome(r)) {
      income += a;
    } else {
      spent += a;
      final c = '${r['category'] ?? ''}'.trim();
      cats[c.isEmpty ? 'Others' : c] = (cats[c.isEmpty ? 'Others' : c] ?? 0) + a;
    }
  }
  final byCat = cats.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  entries.sort((a, b) {
    final c = b.$1.compareTo(a.$1);
    if (c != 0) return c;
    return _num(b.$2['id']).compareTo(_num(a.$2['id']));
  });
  final isThis = month.year == today.year && month.month == today.month;
  final days = isThis ? today.day : DateTime(month.year, month.month + 1, 0).day;
  return ExpenseMonthTotals(
    income: income,
    spent: spent,
    perDay: perDay,
    byCategory: byCat,
    avgPerDay: spent / (days < 1 ? 1 : days),
    entries: [for (final e in entries) e.$2],
  );
}

/// The rows dated [date].
List<Map<String, dynamic>> expenseRowsOn(List<Map<String, dynamic>> rows, DateTime date, {String dateField = 'txn_date'}) {
  final k = _day(date);
  return [
    for (final r in rows)
      if (parseDate('${r[dateField] ?? ''}') case final d? when _day(d) == k) r,
  ];
}

// ─────────────────────────────────────────────────────────── banner pieces

/// The banner's figures for the month: Income, Spent, Saved (web `.exp-stats`).
List<SnBannerStat> expenseBannerStats(ExpenseMonthTotals t) => [
      SnBannerStat(label: 'Income', value: moneyFull(t.income)),
      SnBannerStat(label: 'Spent', value: moneyFull(t.spent)),
      SnBannerStat(
        label: t.savedPct == null ? 'Saved' : 'Saved · ${t.savedPct}%',
        value: moneyFull(t.saved),
        tone: t.income > 0 && t.saved > 0 ? SnStatTone.good : null,
      ),
    ];

/// `.exp-month` — ‹ December 2026 › and, off the current month, "This month".
class ExpenseMonthBar extends StatelessWidget {
  const ExpenseMonthBar({super.key, required this.month, required this.onChanged, this.now});
  final DateTime month;
  final ValueChanged<DateTime> onChanged;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final t = now ?? DateTime.now();
    final isThis = month.year == t.year && month.month == t.month;
    Widget arrow(IconData i, String tip, int delta) => Tooltip(
          message: tip,
          child: InkWell(
            borderRadius: BorderRadius.circular(9),
            onTap: () => onChanged(DateTime(month.year, month.month + delta)),
            child: SizedBox(width: 44, height: 40, child: Icon(i, color: Colors.white, size: 24)),
          ),
        );
    return Row(children: [
      Expanded(
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 2),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
          ),
          child: Row(children: [
            arrow(Icons.chevron_left_rounded, 'Previous month', -1),
            Expanded(
              child: Text('${kExpenseMonths[month.month - 1]} ${month.year}',
                  key: const ValueKey('exp-month-label'),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
            ),
            arrow(Icons.chevron_right_rounded, 'Next month', 1),
          ]),
        ),
      ),
      if (!isThis) ...[
        const SizedBox(width: 8),
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(11),
          child: InkWell(
            borderRadius: BorderRadius.circular(11),
            onTap: () => onChanged(DateTime(t.year, t.month)),
            child: const SizedBox(
              height: 44,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: Center(
                  child: Text('This month',
                      style: TextStyle(color: Color(0xFFC2410C), fontSize: 13, fontWeight: FontWeight.w800)),
                ),
              ),
            ),
          ),
        ),
      ],
    ]);
  }
}

// ─────────────────────────────────────────────────────────── the calendar

class ExpenseCalendar extends StatelessWidget {
  const ExpenseCalendar({
    super.key,
    required this.rows,
    required this.month,
    required this.onDayTap,
    this.dateField = 'txn_date',
    this.amountField = 'amount',
    this.now,
    this.padding = const EdgeInsets.fromLTRB(14, 4, 14, 96),
    this.extra,
  });

  /// Under the month grid: this month against the usual, repeat payments.
  final Widget? extra;

  final List<Map<String, dynamic>> rows;

  /// First of the visible month.
  final DateTime month;
  final ValueChanged<DateTime> onDayTap;
  final String dateField;
  final String amountField;
  final DateTime? now;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final t = expenseMonthTotals(rows, month: month, dateField: dateField, amountField: amountField, now: now);
    return ListView(
      padding: padding,
      children: [
        _CalendarCard(totals: t, month: month, now: now, onDayTap: onDayTap),
        const SizedBox(height: 14),
        ?extra,
        _WhereItWent(totals: t, month: month),
        const SizedBox(height: 14),
        _Latest(totals: t, month: month, now: now, onDayTap: onDayTap),
      ],
    );
  }
}

BoxDecoration _card(BuildContext context) {
  final theme = Theme.of(context);
  return BoxDecoration(
    color: theme.colorScheme.surface,
    borderRadius: BorderRadius.circular(16),
    border: Border.all(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
    boxShadow: const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 14, offset: Offset(0, 4))],
  );
}

class _CalendarCard extends StatelessWidget {
  const _CalendarCard({required this.totals, required this.month, required this.onDayTap, this.now});
  final ExpenseMonthTotals totals;
  final DateTime month;
  final DateTime? now;
  final ValueChanged<DateTime> onDayTap;

  static const _dow = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final first = DateTime(month.year, month.month, 1);
    final lead = first.weekday % 7;
    final daysIn = DateTime(month.year, month.month + 1, 0).day;
    final weeks = ((lead + daysIn) / 7).ceil();
    final start = DateTime(month.year, month.month, 1 - lead);
    var maxDay = 1.0;
    totals.perDay.forEach((_, v) {
      if (v.out > maxDay) maxDay = v.out;
    });
    final today = _day(now ?? DateTime.now());

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: _card(context),
      child: Column(children: [
        Row(children: [
          for (var i = 0; i < 7; i++)
            Expanded(
              child: Container(
                margin: const EdgeInsets.all(2),
                padding: const EdgeInsets.symmetric(vertical: 4),
                decoration: BoxDecoration(
                  color: i == 0 || i == 6
                      ? snMix(_kWeekend, dark ? 0.2 : 0.06, theme.colorScheme.surface)
                      : theme.colorScheme.surfaceContainerHighest.withValues(alpha: dark ? 0.5 : 0.45),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(_dow[i],
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: i == 0 || i == 6
                          ? (dark ? const Color(0xFFFDA4AF) : _kWeekend)
                          : theme.colorScheme.onSurfaceVariant,
                    )),
              ),
            ),
        ]),
        const SizedBox(height: 2),
        for (var w = 0; w < weeks; w++)
          Row(children: [
            for (var d = 0; d < 7; d++)
              Expanded(
                child: _DayCell(
                  date: DateTime(start.year, start.month, start.day + w * 7 + d),
                  month: month,
                  today: today,
                  totals: totals,
                  maxDay: maxDay,
                  onTap: onDayTap,
                ),
              ),
          ]),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(children: [
            _swatch(const Color(0xFFFB923C)),
            Text(' Spent', style: _footStyle(theme)),
            const SizedBox(width: 12),
            _swatch(const Color(0xFF22C55E)),
            Text(' Earned', style: _footStyle(theme)),
            const Spacer(),
            Flexible(
              child: Text('Average ${moneyFull(totals.avgPerDay.round())} a day',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: dark ? const Color(0xFFFDBA74) : const Color(0xFFC2410C),
                  )),
            ),
          ]),
        ),
      ]),
    );
  }

  static TextStyle _footStyle(ThemeData t) => TextStyle(fontSize: 12.5, color: t.colorScheme.onSurfaceVariant);
  static Widget _swatch(Color c) =>
      Container(width: 10, height: 10, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3)));
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.month,
    required this.today,
    required this.totals,
    required this.maxDay,
    required this.onTap,
  });
  final DateTime date, month, today;
  final ExpenseMonthTotals totals;
  final double maxDay;
  final ValueChanged<DateTime> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final surface = theme.colorScheme.surface;
    final inMonth = date.month == month.month && date.year == month.year;
    final isToday = date == today;
    final we = date.weekday == DateTime.saturday || date.weekday == DateTime.sunday;
    final v = totals.perDay[date];
    final heat = v == null || v.out <= 0 ? 0.0 : (v.out / maxDay).clamp(0.12, 1.0) * 0.38;

    final Color bg = !inMonth
        ? (dark ? theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.25) : const Color(0xFFFAFAFA))
        : snMix(_kHeat, dark ? heat * 1.1 : heat, surface);
    final numColour = !inMonth
        ? (dark ? const Color(0xFF475569) : const Color(0xFFCBD5E1))
        : we
            ? (dark ? const Color(0xFFFDA4AF) : _kWeekend)
            : theme.colorScheme.onSurface;
    final label = '${expenseDayLabel(date, now: today)}'
        '${v == null ? ', nothing yet' : ': spent ${moneyFull(v.out)}${v.inc > 0 ? ', earned ${moneyFull(v.inc)}' : ''}'}';

    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: isToday
                ? const BorderSide(color: kExpenseTone, width: 2)
                : BorderSide(
                    color: dark ? theme.colorScheme.outlineVariant.withValues(alpha: 0.5) : const Color(0xFFEEF2F7)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('exp-day-${wireDate(date)}'),
            onTap: () => onTap(date),
            child: SizedBox(
              height: 62,
              child: Stack(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(5, 4, 3, 3),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    isToday
                        ? Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            decoration: BoxDecoration(color: kExpenseTone, borderRadius: BorderRadius.circular(999)),
                            child: Text('${date.day}',
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Colors.white)),
                          )
                        : Text('${date.day}', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: numColour)),
                    const Spacer(),
                    if (v != null && v.out > 0)
                      _amount('−${expenseShort(v.out)}', dark ? const Color(0xFFFDBA74) : _kOutInk),
                    if (v != null && v.inc > 0)
                      _amount('+${expenseShort(v.inc)}', dark ? const Color(0xFF86EFAC) : _kInInk),
                  ]),
                ),
                if (v != null && v.n > 1)
                  Positioned(
                    top: 4,
                    right: 3,
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 15),
                      height: 15,
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: surface,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: const Color(0xFFFED7AA)),
                      ),
                      child: Text('${v.n}',
                          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFFC2410C))),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  static Widget _amount(String s, Color c) => SizedBox(
        width: double.infinity,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(s, maxLines: 1, style: TextStyle(fontSize: 10.5, height: 1.2, fontWeight: FontWeight.w700, color: c)),
        ),
      );
}

class _CardHead extends StatelessWidget {
  const _CardHead(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(text.toUpperCase(),
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            )),
      );
}

Widget _catTile(BuildContext context, String category) {
  final m = expenseCatMeta(category);
  return Container(
    width: 34,
    height: 34,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: snMix(m.colour, Theme.of(context).brightness == Brightness.dark ? 0.3 : 0.16, Theme.of(context).colorScheme.surface),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(m.emoji, style: const TextStyle(fontSize: 16)),
  );
}

TextStyle _muted(BuildContext context) =>
    TextStyle(fontSize: 13.5, color: Theme.of(context).colorScheme.onSurfaceVariant.withValues(alpha: 0.8));

class _WhereItWent extends StatelessWidget {
  const _WhereItWent({required this.totals, required this.month});
  final ExpenseMonthTotals totals;
  final DateTime month;

  @override
  Widget build(BuildContext context) {
    final cats = totals.byCategory;
    final sum = cats.fold<double>(0, (a, e) => a + e.value);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: _card(context),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const _CardHead('Where it went'),
        if (cats.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text('Nothing spent in ${kExpenseMonths[month.month - 1]} yet.', style: _muted(context)),
          )
        else ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: SizedBox(
              height: 12,
              child: Row(children: [
                for (var i = 0; i < cats.length; i++) ...[
                  if (i > 0) const SizedBox(width: 2),
                  Expanded(
                    flex: (cats[i].value / (sum <= 0 ? 1 : sum) * 1000).round().clamp(8, 1000),
                    child: ColoredBox(color: expenseCatMeta(cats[i].key).colour),
                  ),
                ],
              ]),
            ),
          ),
          const SizedBox(height: 8),
          for (final e in cats.take(6))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                _catTile(context, e.key),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(e.key,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                ),
                Text('${(e.value / (sum <= 0 ? 1 : sum) * 100).round()}%',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: expenseCatMeta(e.key).colour)),
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 70),
                  child: Text(moneyFull(e.value),
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
                ),
              ]),
            ),
        ],
      ]),
    );
  }
}

class _Latest extends StatelessWidget {
  const _Latest({required this.totals, required this.month, required this.onDayTap, this.now});
  final ExpenseMonthTotals totals;
  final DateTime month;
  final DateTime? now;
  final ValueChanged<DateTime> onDayTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = totals.entries.take(7).toList();
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      decoration: _card(context),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const _CardHead('Latest entries'),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('No entries in ${kExpenseMonths[month.month - 1]}. Tap a day to add one.', style: _muted(context)),
          )
        else
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) Divider(height: 1, color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5)),
            _EntryRow(row: items[i], now: now, onTap: onDayTap),
          ],
      ]),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.row, required this.onTap, this.now});
  final Map<String, dynamic> row;
  final DateTime? now;
  final ValueChanged<DateTime> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inc = _isIncome(row);
    final cat = '${row['category'] ?? ''}';
    final note = '${row['note'] ?? ''}'.trim();
    final method = '${row['method'] ?? ''}'.trim();
    final d = parseDate('${row['txn_date'] ?? ''}');
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => onTap(d == null ? _day(now ?? DateTime.now()) : _day(d)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
        child: Row(children: [
          _catTile(context, cat),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(note.isNotEmpty ? note : (cat.isEmpty ? (inc ? 'Income' : 'Expense') : cat),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              Text('${d == null ? 'Undated' : expenseDayLabel(d, now: now)} · ${method.isNotEmpty ? method : cat}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant)),
            ]),
          ),
          const SizedBox(width: 8),
          Text('${inc ? '+' : '−'}${moneyFull(_num(row['amount']))}',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: inc ? _kInInk : theme.colorScheme.onSurface,
                fontFeatures: const [FontFeature.tabularFigures()],
              )),
        ]),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────── the day popup

/// Saves [body] (a new entry when [existing] is null). Returns null on
/// success, or what to tell the person when it was refused.
typedef ExpenseSave = Future<String?> Function(Map<String, dynamic> body, Map<String, dynamic>? existing);

/// Deletes [row]. Returns null on success, or the refusal.
typedef ExpenseDelete = Future<String?> Function(Map<String, dynamic> row);

/// The category field. Defaults to the web's fixed chips; the app passes its
/// own (the user's expense categories from Masters).
typedef ExpenseCategoryBuilder = Widget Function(
    BuildContext context, String kind, String? value, ValueChanged<String?> onChanged);

/// Open the popup for [date]: that day's entries, and the add / edit form.
///
/// [rows] is the screen's live list — the popup re-reads it after each save,
/// so an added entry appears in it without the popup closing.
Future<void> showExpenseDayPopup(
  BuildContext context, {
  required DateTime date,
  required ValueListenable<List<Map<String, dynamic>>> rows,
  required ExpenseSave onSave,
  required ExpenseDelete onDelete,
  ExpenseCategoryBuilder? categoryBuilder,
  Map<String, dynamic>? editing,
  DateTime? now,
  Future<String?> Function(String note)? suggestCategory,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => ExpenseDayPopup(
      date: date,
      rows: rows,
      onSave: onSave,
      onDelete: onDelete,
      categoryBuilder: categoryBuilder,
      editing: editing,
      now: now,
      suggestCategory: suggestCategory,
    ),
  );
}

class ExpenseDayPopup extends StatefulWidget {
  const ExpenseDayPopup({
    super.key,
    required this.date,
    required this.rows,
    required this.onSave,
    required this.onDelete,
    this.categoryBuilder,
    this.editing,
    this.now,
    this.suggestCategory,
  });

  /// The category a note most likely belongs to (learnt from past entries),
  /// or null. Pre-selected only until the person picks one themselves.
  final Future<String?> Function(String note)? suggestCategory;
  final DateTime date;
  final ValueListenable<List<Map<String, dynamic>>> rows;
  final ExpenseSave onSave;
  final ExpenseDelete onDelete;
  final ExpenseCategoryBuilder? categoryBuilder;
  final Map<String, dynamic>? editing;
  final DateTime? now;

  @override
  State<ExpenseDayPopup> createState() => _ExpenseDayPopupState();
}

class _ExpenseDayPopupState extends State<ExpenseDayPopup> {
  late DateTime _date = _day(widget.date);
  Map<String, dynamic>? _editing;
  String _kind = 'expense';
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String? _category;
  String _method = 'UPI';
  bool _busy = false;
  String? _error;
  String? _suggested;
  bool _picked = false;
  Timer? _suggestT;

  @override
  void initState() {
    super.initState();
    _note.addListener(_noteChanged);
    _amount.addListener(_refresh);
    widget.rows.addListener(_refresh);
    if (widget.editing != null) _edit(widget.editing!);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _noteChanged() {
    _suggestT?.cancel();
    final ask = widget.suggestCategory;
    final text = _note.text.trim();
    if (ask == null || _kind != 'expense' || _editing != null || text.length < 3) {
      if (_suggested != null) setState(() => _suggested = null);
      return;
    }
    _suggestT = Timer(const Duration(milliseconds: 350), () async {
      String? c;
      try {
        c = await ask(text);
      } catch (_) {
        return; // a hint only: typing goes on without it
      }
      if (!mounted || _note.text.trim() != text) return;
      setState(() {
        _suggested = c;
        if (c != null && !_picked) _category = c;
      });
    });
  }

  @override
  void dispose() {
    widget.rows.removeListener(_refresh);
    _suggestT?.cancel();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _reset() {
    _editing = null;
    _kind = 'expense';
    _amount.clear();
    _note.clear();
    _category = null;
    _method = 'UPI';
    _error = null;
    _suggested = null;
    _picked = false;
  }

  void _edit(Map<String, dynamic> e) {
    setState(() {
      _editing = e;
      _kind = _isIncome(e) ? 'income' : 'expense';
      final a = _num(e['amount']);
      _amount.text = a == a.roundToDouble() ? '${a.round()}' : '$a';
      _category = '${e['category'] ?? ''}'.isEmpty ? null : '${e['category']}';
      _method = '${e['method'] ?? ''}'.isEmpty ? 'UPI' : '${e['method']}';
      _note.text = '${e['note'] ?? ''}';
      _error = null;
    });
  }

  double get _amountValue => double.tryParse(_amount.text.trim().replaceAll(',', '')) ?? 0;

  Future<void> _save() async {
    if (_amountValue <= 0) return;
    final cat = (_category ?? '').trim();
    if (cat.isEmpty) {
      setState(() => _error = 'Pick a category');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final body = <String, dynamic>{
      'kind': _kind,
      'amount': _amount.text.trim().replaceAll(',', ''),
      'category': cat,
      'method': _method,
      'txn_date': wireDate(_date),
      'note': _note.text.trim(),
    };
    final err = await widget.onSave(body, _editing);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (err == null) {
        _reset();
      } else {
        _error = err;
      }
    });
  }

  Future<void> _delete(Map<String, dynamic> e) async {
    final ok = await showSnConfirm(
      context,
      title: 'Delete this entry?',
      message: 'Delete ${'${e['category'] ?? 'this entry'}'} ${moneyFull(_num(e['amount']))}? '
          'It is removed from your computer as well.',
      tone: kExpenseTone,
    );
    if (!ok || !mounted) return;
    final err = await widget.onDelete(e);
    if (!mounted) return;
    setState(() {
      if (err != null) {
        _error = err;
      } else if (_editing != null && _editing!['id'] == e['id']) {
        _reset();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final items = expenseRowsOn(widget.rows.value, _date);
    final out = items.where((e) => !_isIncome(e)).fold<double>(0, (a, e) => a + _num(e['amount']));
    final inc = items.where(_isIncome).fold<double>(0, (a, e) => a + _num(e['amount']));
    final label = expenseDayLabel(_date, now: widget.now);
    final title = label == fmtDate(_date) ? fmtDate(_date) : '$label · ${fmtDate(_date)}';
    return MoneyFormDialog(
      tone: kExpenseTone,
      title: title,
      subtitle: 'Spent ${moneyFull(out)} · Earned ${moneyFull(inc)}',
      icon: Icons.account_balance_wallet_outlined,
      child: _body(context, items, out, inc),
    );
  }

  Widget _body(BuildContext context, List<Map<String, dynamic>> items, double out, double inc) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final cats = _kind == 'income' ? kIncomeCats : kExpenseCats;
    final methods = [...kExpenseMethods, if (!kExpenseMethods.contains(_method)) _method];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(
          child: SnDateField(
            label: 'Day',
            value: _date,
            clearable: false,
            tone: kExpenseTone,
            onChanged: (d) {
              if (d != null) setState(() => _date = _day(d));
            },
          ),
        ),
      ]),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(child: _sumPill('Spent', out, dark ? const Color(0xFF431407) : const Color(0xFFFFF7ED), dark ? const Color(0xFFFDBA74) : _kOutInk)),
        const SizedBox(width: 8),
        Expanded(child: _sumPill('Earned', inc, dark ? const Color(0xFF052E16) : const Color(0xFFF0FDF4), dark ? const Color(0xFF86EFAC) : _kInInk)),
      ]),
      const SizedBox(height: 12),
      if (items.isNotEmpty) ...[
        for (final e in items)
          Padding(padding: const EdgeInsets.only(bottom: 6), child: _item(context, e)),
        const SizedBox(height: 8),
      ],
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: snMix(kExpenseTone, dark ? 0.1 : 0.05, theme.colorScheme.surface),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: snMix(kExpenseTone, dark ? 0.35 : 0.18, theme.colorScheme.surface)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(
              child: Text(
                _editing != null
                    ? 'Edit ${_editing!['category'] ?? 'entry'}'
                    : items.isNotEmpty
                        ? 'Add another'
                        : 'Add an entry',
                key: const ValueKey('exp-pop-heading'),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: dark ? snMix(kExpenseTone, 0.6, Colors.white) : snMix(kExpenseTone, 0.8, Colors.black),
                ),
              ),
            ),
            if (_editing != null)
              TextButton(onPressed: () => setState(_reset), child: const Text('Cancel edit')),
          ]),
          const SizedBox(height: 10),
          MoneySegment<String>(
            options: const [('expense', '− Expense'), ('income', '+ Income')],
            value: _kind,
            onChanged: (v) => setState(() {
              if (v == _kind) return;
              _kind = v;
              _category = null;
            }),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('exp-pop-amount'),
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Amount', prefixText: '₹ '),
          ),
          const SizedBox(height: 12),
          const MoneyLabel('Paid by'),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final m in methods)
              MoneyChip(label: m, selected: _method == m, onTap: () => setState(() => _method = m)),
          ]),
          const SizedBox(height: 12),
          if (widget.categoryBuilder != null)
            widget.categoryBuilder!(context, _kind, _category, (v) => setState(() {
                  _category = v;
                  _picked = true;
                  _error = null;
                }))
          else ...[
            const MoneyLabel('Category'),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final c in cats)
                MoneyChip(
                  label: c,
                  leading: expenseCatMeta(c).emoji,
                  colour: expenseCatMeta(c).colour,
                  selected: _category == c,
                  onTap: () => setState(() {
                    _category = c;
                    _picked = true;
                    _error = null;
                  }),
                ),
            ]),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _note,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Note (optional)', hintText: 'Lunch with team'),
          ),
          if (_suggested != null && _suggested != _category)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('exp-suggest'),
                onPressed: () => setState(() {
                  _category = _suggested;
                  _picked = true;
                }),
                icon: Text(expenseCatMeta(_suggested!).emoji),
                label: Text('Looks like $_suggested · use it'),
              ),
            )
          else if (_suggested != null && !_picked)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 2),
              child: Text('${expenseCatMeta(_suggested!).emoji} $_suggested picked from your note. Pick another category to change it.',
                  style: Theme.of(context).textTheme.bodySmall),
            ),
          if (_error != null) ...[const SizedBox(height: 10), MoneyError(_error!)],
          const SizedBox(height: 12),
          MoneySaveButton(
            key: const ValueKey('exp-pop-save'),
            label: _editing != null ? 'Save changes' : 'Add $_kind',
            busy: _busy,
            onPressed: _amountValue > 0 ? _save : null,
          ),
        ]),
      ),
    ]);
  }

  Widget _sumPill(String label, double v, Color bg, Color fg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(fontSize: 12, color: fg)),
          Text(moneyFull(v),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: fg)),
        ]),
      );

  Widget _item(BuildContext context, Map<String, dynamic> e) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final on = _editing != null && _editing!['id'] == e['id'];
    final inc = _isIncome(e);
    final cat = '${e['category'] ?? ''}';
    final method = '${e['method'] ?? ''}'.trim();
    final note = '${e['note'] ?? ''}'.trim();
    return Container(
      key: ValueKey('exp-pop-item-${e['id']}'),
      padding: const EdgeInsets.fromLTRB(10, 6, 2, 6),
      decoration: BoxDecoration(
        color: on
            ? snMix(kExpenseTone, dark ? 0.16 : 0.07, theme.colorScheme.surface)
            : (dark ? theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4) : const Color(0xFFF8FAFC)),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: on ? kExpenseTone : (dark ? theme.colorScheme.outlineVariant : const Color(0xFFEEF2F7))),
      ),
      child: Row(children: [
        _catTile(context, cat),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(cat.isEmpty ? (inc ? 'Income' : 'Expense') : cat,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            Text('${method.isEmpty ? '—' : method}${note.isEmpty ? '' : ' · $note'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant)),
          ]),
        ),
        Text('${inc ? '+' : '−'}${moneyFull(_num(e['amount']))}',
            style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: inc ? (dark ? const Color(0xFF86EFAC) : _kInInk) : theme.colorScheme.onSurface,
                fontFeatures: const [FontFeature.tabularFigures()])),
        IconButton(
          tooltip: 'Edit',
          icon: const Icon(SnActIcons.edit, size: 19),
          color: theme.colorScheme.onSurfaceVariant,
          onPressed: () => _edit(e),
        ),
        IconButton(
          tooltip: 'Delete',
          icon: const Icon(SnActIcons.trash, size: 19),
          color: const Color(0xFFDC2626),
          onPressed: () => _delete(e),
        ),
      ]),
    );
  }
}
