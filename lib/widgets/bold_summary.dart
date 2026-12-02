/// The coloured summary at the top of a module screen, in Bold+.
///
/// Designed on the "SafeNest Bold" canvas (Bold+ Expenses, Bold+ Reminders):
/// the module's own colour carries on from the app bar into a panel that says
/// what matters before the list does — this month's spend with a ring by
/// category and the week as bars for Expenses; today, this week and overdue
/// with a strip of days for Reminders and To-dos; a count (and a total, where
/// there is money) for everything else.
///
/// The sums are PURE functions over the rows the screen already loaded, so
/// nothing new is asked of the server and every number has a test.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../dates.dart';
import '../theme.dart';

// ─────────────────────────── the arithmetic ────────────────────────────────

double _num(Object? v) =>
    v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

/// What Expenses' panel shows, from its rows.
class ExpenseSummary {
  const ExpenseSummary({
    required this.spent,
    required this.income,
    required this.byCategory,
    required this.week,
  });

  /// This calendar month.
  final double spent;
  final double income;

  /// Biggest first; everything past the fourth folded into "Other".
  final List<MapEntry<String, double>> byCategory;

  /// Sunday..Saturday of the current week, spend per day.
  final List<double> week;
}

ExpenseSummary expenseSummary(
  List<Map<String, dynamic>> rows, {
  required String dateField,
  required String amountField,
  required DateTime now,
}) {
  var spent = 0.0, income = 0.0;
  final cats = <String, double>{};
  final week = List<double>.filled(7, 0);
  final today = DateTime(now.year, now.month, now.day);
  final sunday = today.subtract(Duration(days: today.weekday % 7));
  for (final r in rows) {
    final d = parseDate('${r[dateField] ?? ''}');
    if (d == null) continue;
    final amount = _num(r[amountField]);
    final isIncome = '${r['kind'] ?? 'expense'}' == 'income';
    if (d.year == now.year && d.month == now.month) {
      if (isIncome) {
        income += amount;
      } else {
        spent += amount;
        final c = '${r['category'] ?? ''}'.trim();
        cats[c.isEmpty ? 'Other' : c] =
            (cats[c.isEmpty ? 'Other' : c] ?? 0) + amount;
      }
    }
    final day = DateTime(d.year, d.month, d.day).difference(sunday).inDays;
    if (!isIncome && day >= 0 && day < 7) week[day] += amount;
  }
  final sorted = cats.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final top = sorted.take(4).toList();
  final rest = sorted.skip(4).fold<double>(0, (s, e) => s + e.value);
  if (rest > 0) top.add(MapEntry('Other', rest));
  return ExpenseSummary(
    spent: spent,
    income: income,
    byCategory: top,
    week: week,
  );
}

/// Today / this week / overdue, for anything with a due date and a "done".
class DueCounts {
  const DueCounts(this.today, this.week, this.overdue, this.days);
  final int today;
  final int week;
  final int overdue;

  /// Sunday..Saturday of this week: does any open item fall on it?
  final List<bool> days;
}

DueCounts dueCounts(
  List<Map<String, dynamic>> rows, {
  required String dateField,
  required bool Function(Map<String, dynamic>) isDone,
  required DateTime now,
}) {
  final today = DateTime(now.year, now.month, now.day);
  final sunday = today.subtract(Duration(days: today.weekday % 7));
  var t = 0, w = 0, o = 0;
  final days = List<bool>.filled(7, false);
  for (final r in rows) {
    if (isDone(r)) continue;
    final d = parseDate('${r[dateField] ?? ''}');
    if (d == null) continue;
    final diff = DateTime(d.year, d.month, d.day).difference(today).inDays;
    if (diff < 0) o++;
    if (diff == 0) t++;
    if (diff >= 0 && diff < 7) w++;
    final slot = DateTime(d.year, d.month, d.day).difference(sunday).inDays;
    if (slot >= 0 && slot < 7) days[slot] = true;
  }
  return DueCounts(t, w, o, days);
}

String _rupees(double v) => NumberFormat.currency(
  locale: 'en_IN',
  symbol: '₹',
  decimalDigits: 0,
).format(v);

// ─────────────────────────── the panels ────────────────────────────────────

/// The panel. [kind] picks the layout; the caller hands over the rows.
class BoldSummary extends StatelessWidget {
  const BoldSummary({
    super.key,
    required this.moduleKey,
    required this.rows,
    this.dateField,
    this.amountField,
    this.isDone,
    this.now,
  });

  final String moduleKey;
  final List<Map<String, dynamic>> rows;
  final String? dateField;
  final String? amountField;
  final bool Function(Map<String, dynamic>)? isDone;

  /// For tests. Defaults to the real clock.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final c = context.skin.module(moduleKey);
    final when = now ?? DateTime.now();
    final Widget inner;
    if (moduleKey == 'expenses' && dateField != null && amountField != null) {
      inner = _ExpensePanel(
        s: expenseSummary(
          rows,
          dateField: dateField!,
          amountField: amountField!,
          now: when,
        ),
        now: when,
      );
    } else if (dateField != null &&
        isDone != null &&
        (moduleKey == 'reminders' || moduleKey == 'todos')) {
      inner = _DuePanel(
        d: dueCounts(rows, dateField: dateField!, isDone: isDone!, now: when),
        now: when,
      );
    } else {
      final total = amountField == null
          ? null
          : rows.fold<double>(0, (s, r) => s + _num(r[amountField]));
      inner = _CountPanel(count: rows.length, total: total);
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [c, Color.lerp(c, Colors.black, 0.12)!],
        ),
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
      ),
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: Colors.white),
        child: inner,
      ),
    );
  }
}

class _ExpensePanel extends StatelessWidget {
  const _ExpensePanel({required this.s, required this.now});
  final ExpenseSummary s;
  final DateTime now;

  static const _shades = [1.0, 0.72, 0.5, 0.32, 0.18];

  @override
  Widget build(BuildContext context) {
    final maxDay = s.week.fold<double>(0, math.max);
    final todayIdx = now.weekday % 7;
    const days = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Spent in ${DateFormat('MMMM').format(now)}',
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
        ),
        Text(
          _rupees(s.spent),
          key: const ValueKey('bold-spent'),
          style: const TextStyle(
            fontSize: 34,
            fontWeight: FontWeight.w900,
            letterSpacing: -1,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        Text(
          'Income ${_rupees(s.income)}'
          '${s.income > 0 ? ' · ${_rupees(s.income - s.spent)} left' : ''}',
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            // The ring by category.
            SizedBox(
              width: 96,
              height: 96,
              child: CustomPaint(
                painter: _Ring([
                  for (final e in s.byCategory) e.value,
                ], _shades),
                child: Center(
                  child: Text(
                    '${s.byCategory.length}\ngroups',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 11,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: s.byCategory.isEmpty
                  ? const Text(
                      'Nothing spent yet this month.',
                      style: TextStyle(fontSize: 13),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < s.byCategory.length; i++)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              children: [
                                Container(
                                  width: 9,
                                  height: 9,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(
                                      alpha: _shades[i % _shades.length],
                                    ),
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    s.byCategory[i].key,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12.5),
                                  ),
                                ),
                                Text(
                                  _rupees(s.byCategory[i].value),
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        // The week as bars, today in full white.
        SizedBox(
          height: 64,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Container(
                        width: 20,
                        height: maxDay <= 0
                            ? 3
                            : math.max(3, 44 * s.week[i] / maxDay),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(
                            alpha: i == todayIdx ? 1 : 0.38,
                          ),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 4),
                      // One line, always: shrunk rather than wrapped, or a
                      // narrow phone with big text pushes the bars out of the
                      // panel (a test caught it at 375pt).
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          i == todayIdx ? 'Today' : days[i],
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: i == todayIdx
                                ? FontWeight.w800
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Ring extends CustomPainter {
  _Ring(this.values, this.shades);
  final List<double> values;
  final List<double> shades;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = 14.0;
    final rect = Offset.zero & size;
    final r = rect.deflate(stroke / 2);
    final total = values.fold<double>(0, (s, v) => s + v);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = Colors.white.withValues(alpha: 0.18);
    canvas.drawArc(r, 0, math.pi * 2, false, track);
    if (total <= 0) return;
    var start = -math.pi / 2;
    for (var i = 0; i < values.length; i++) {
      final sweep = math.pi * 2 * values[i] / total;
      canvas.drawArc(
        r,
        start,
        math.max(0, sweep - 0.04),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..color = Colors.white.withValues(alpha: shades[i % shades.length]),
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_Ring old) => old.values != values;
}

class _DuePanel extends StatelessWidget {
  const _DuePanel({required this.d, required this.now});
  final DueCounts d;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final c = context.skin; // for the today chip's text colour
    final colour = Theme.of(context).appBarTheme.backgroundColor ?? c.brand;
    final today = DateTime(now.year, now.month, now.day);
    final sunday = today.subtract(Duration(days: today.weekday % 7));
    const names = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    Widget stat(String n, String label, {bool lit = false}) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: lit ? Colors.white : Colors.white.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              n,
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w900,
                color: lit ? colour : Colors.white,
              ),
            ),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: lit ? colour : Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
    return Column(
      children: [
        Row(
          children: [
            for (var i = 0; i < 7; i++) ...[
              if (i > 0) const SizedBox(width: 5),
              Expanded(
                child: Container(
                  height: 62,
                  decoration: BoxDecoration(
                    color: i == today.weekday % 7
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          i == today.weekday % 7 ? 'Today' : names[i],
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: i == today.weekday % 7
                                ? colour
                                : Colors.white,
                          ),
                        ),
                      ),
                      Text(
                        '${sunday.add(Duration(days: i)).day}',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: i == today.weekday % 7 ? colour : Colors.white,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: d.days[i]
                              ? (i == today.weekday % 7
                                    ? colour
                                    : const Color(0xFFFDE68A))
                              : Colors.transparent,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            stat('${d.today}', 'Today', lit: true),
            const SizedBox(width: 8),
            stat('${d.week}', 'This week'),
            const SizedBox(width: 8),
            stat('${d.overdue}', 'Overdue'),
          ],
        ),
      ],
    );
  }
}

class _CountPanel extends StatelessWidget {
  const _CountPanel({required this.count, this.total});
  final int count;
  final double? total;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Text(
        '$count',
        style: const TextStyle(
          fontSize: 34,
          fontWeight: FontWeight.w900,
          letterSpacing: -1,
        ),
      ),
      const SizedBox(width: 8),
      Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Text(
          count == 1 ? 'record' : 'records',
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
      const Spacer(),
      if (total != null && total! > 0)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            _rupees(total!),
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
    ],
  );
}
