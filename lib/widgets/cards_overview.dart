/// The top of the Credit cards screen (design v1, 11 Dec 2026): what is still
/// to pay this month, the next bills, the month's bill and due days on one
/// strip, the card to buy with today, and tips worked out from the cards.
///
/// Everything comes from `/api/cards/overview`, which is pure and tested on
/// the server (`money.card_overview`), so the web and the phone say the same.
/// The bill date and the due date are two different days here, as on a card.
library;

import 'package:flutter/material.dart';

import 'card_face.dart' show gradientFor;

typedef JsonLoader = Future<Map<String, dynamic>> Function();

const _brand = Color(0xFFA81B62);
const _ok = Color(0xFF0B7A50);
const _warn = Color(0xFFB45309);
const _bad = Color(0xFFC81E4A);
const _info = Color(0xFF2563EB);

num _n(dynamic v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0;

/// ₹48,200 / ₹3,00,000 — Indian grouping, as the server's `money.inr`.
String inr(num v) {
  final n = v.round();
  var s = n.abs().toString();
  if (s.length > 3) {
    var head = s.substring(0, s.length - 3);
    final tail = s.substring(s.length - 3);
    final parts = <String>[];
    while (head.length > 2) {
      parts.insert(0, head.substring(head.length - 2));
      head = head.substring(0, head.length - 2);
    }
    if (head.isNotEmpty) parts.insert(0, head);
    s = [...parts, tail].join(',');
  }
  return '${n < 0 ? '-' : ''}₹$s';
}

/// ₹8.5L / ₹1.2Cr for the small stat tiles.
String inrShort(num v) {
  if (v >= 10000000) return '₹${(v / 10000000).toStringAsFixed(1)}Cr';
  if (v >= 100000) return '₹${(v / 100000).toStringAsFixed(1).replaceAll('.0', '')}L';
  return inr(v);
}

class CardsOverview extends StatefulWidget {
  const CardsOverview({
    super.key,
    required this.load,
    this.version,
    required this.onPay,
    required this.onOpen,
    this.debugData,
  });

  final JsonLoader load;

  /// Changes whenever the list reloads, so a payment updates this too.
  final Object? version;
  final ValueChanged<int> onPay;
  final ValueChanged<int> onOpen;

  /// Tests hand the overview in directly.
  final Map<String, dynamic>? debugData;

  @override
  State<CardsOverview> createState() => _CardsOverviewState();
}

class _CardsOverviewState extends State<CardsOverview> {
  Map<String, dynamic>? _d;

  @override
  void initState() {
    super.initState();
    _d = widget.debugData;
    if (_d == null) _fetch();
  }

  @override
  void didUpdateWidget(covariant CardsOverview old) {
    super.didUpdateWidget(old);
    if (widget.debugData == null && !identical(old.version, widget.version)) _fetch();
  }

  Future<void> _fetch() async {
    try {
      final d = await widget.load();
      if (mounted) setState(() => _d = d);
    } catch (_) {
      // Offline or an older server without /overview: the card list below
      // still works, so the screen carries on without the summary.
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    if (d == null) return const SizedBox.shrink();
    final sum = (d['summary'] as Map?)?.cast<String, dynamic>() ?? const {};
    if (_n(sum['total']) == 0) return const SizedBox.shrink();
    final next = ((d['next'] as List?) ?? const []).cast<Map>();
    final best = ((d['best'] as List?) ?? const []).cast<Map>();
    final tips = ((d['tips'] as List?) ?? const []).cast<Map>();
    final month = (d['month'] as Map?)?.cast<String, dynamic>();

    return Column(
      key: const ValueKey('cards-overview'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Summary(sum: sum),
        if (next.isNotEmpty) ...[
          const _Head('NEXT DUE'),
          _NextDue(rows: next, onPay: widget.onPay, onOpen: widget.onOpen),
        ],
        if (month != null) ...[
          const SizedBox(height: 10),
          _MonthStrip(month: month),
        ],
        if (best.isNotEmpty) ...[
          const _Head('BUY WITH WHICH CARD TODAY'),
          _Best(rows: best),
        ],
        if (tips.isNotEmpty) ...[
          const _Head('TIPS FOR YOUR CARDS'),
          _Tips(rows: tips),
        ],
        _Head('YOUR CARDS · ${_n(sum['total'])}'),
      ],
    );
  }
}

class _Head extends StatelessWidget {
  const _Head(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
        child: Text(text,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.1,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            )),
      );
}

class _Box extends StatelessWidget {
  const _Box({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: child,
    );
  }
}

// ── 1. This month ───────────────────────────────────────────────────────────

class _Summary extends StatelessWidget {
  const _Summary({required this.sum});
  final Map<String, dynamic> sum;

  @override
  Widget build(BuildContext context) {
    final total = _n(sum['total']).toInt();
    final paid = _n(sum['paid']).toInt();
    final toPay = _n(sum['to_pay']);
    final unknown = _n(sum['to_pay_unknown']).toInt();
    final used = sum['used_pct'];
    const white = Colors.white;
    Widget stat(String big, String small) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
            decoration: BoxDecoration(
                color: white.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(big,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: white, fontSize: 13.5, fontWeight: FontWeight.w800)),
              Text(small,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: white.withValues(alpha: 0.85), fontSize: 10.5)),
            ]),
          ),
        );
    return Container(
      key: const ValueKey('cards-summary'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_brand, Color(0xFF6D1A7E)],
        ),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${sum['month'] ?? ''} · still to pay',
            style: TextStyle(color: white.withValues(alpha: 0.85), fontSize: 11.5)),
        const SizedBox(height: 2),
        Text(
          toPay > 0 ? inr(toPay) : (paid == total ? 'All paid ✓' : '—'),
          style: const TextStyle(
              color: white,
              fontSize: 26,
              fontWeight: FontWeight.w800,
              fontFeatures: [FontFeature.tabularFigures()]),
        ),
        if (unknown > 0)
          Text(
            '+ $unknown bill${unknown == 1 ? '' : 's'} with no amount yet. Add it on the card.',
            style: TextStyle(color: white.withValues(alpha: 0.85), fontSize: 11),
          ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: total == 0 ? 0 : paid / total,
            minHeight: 6,
            backgroundColor: white.withValues(alpha: 0.22),
            valueColor: const AlwaysStoppedAnimation(white),
          ),
        ),
        const SizedBox(height: 10),
        Row(children: [
          stat('$paid of $total', 'bills paid'),
          const SizedBox(width: 8),
          stat(_n(sum['total_limit']) > 0 ? inrShort(_n(sum['total_limit'])) : '—', 'total limit'),
          const SizedBox(width: 8),
          stat(used == null ? '—' : '$used%', 'limit in use'),
        ]),
      ]),
    );
  }
}

// ── 2. Next due ─────────────────────────────────────────────────────────────

(String, Color, Color) _daysPill(int d) {
  if (d < 0) return ('${-d}d late', _bad, const Color(0xFFFDE5EB));
  if (d == 0) return ('today', _bad, const Color(0xFFFDE5EB));
  if (d == 1) return ('tomorrow', _bad, const Color(0xFFFDE5EB));
  if (d <= 3) return ('in $d days', _bad, const Color(0xFFFDE5EB));
  if (d <= 14) return ('in $d days', _warn, const Color(0xFFFEF2DC));
  return ('in $d days', _ok, const Color(0xFFE3F5EC));
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _wdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// Design C (11 Dec 2026): each unpaid bill is a ticket — the due date big on
/// its bank's colour on the left, the card, amount and its own Mark paid on
/// the right — so every date reads at a glance.
class _NextDue extends StatelessWidget {
  const _NextDue({required this.rows, required this.onPay, required this.onOpen});
  final List<Map> rows;
  final ValueChanged<int> onPay;
  final ValueChanged<int> onOpen;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget ticket(Map r, int i) {
      final id = _n(r['id']).toInt();
      final days = _n(r['days']).toInt();
      final (label, fg, bg) = _daysPill(days);
      final g = gradientFor('${r['bank'] ?? ''}');
      final due = DateTime.tryParse('${r['due']}');
      final bill = r['bill_fmt'];
      final white = TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 10.5);
      return Padding(
        padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
        child: Material(
          color: cs.surface,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('cards-ticket-$id'),
            onTap: () => onOpen(id),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
              ),
              child: IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  // The date stub, in the bank's colour.
                  Container(
                    width: 78,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                          begin: Alignment.topLeft, end: Alignment.bottomRight, colors: g),
                    ),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Text(due == null ? '' : _months[due.month - 1].toUpperCase(),
                          style: white.copyWith(letterSpacing: 1.2)),
                      Text(due == null ? '—' : '${due.day}',
                          style: const TextStyle(
                              color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800, height: 1.05)),
                      Text(due == null ? '' : _wdays[due.weekday - 1],
                          style: white.copyWith(fontWeight: FontWeight.w700, fontSize: 11)),
                    ]),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(
                            child: Text('${r['name']}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
                            child: Text(label,
                                style: TextStyle(color: fg, fontSize: 10.5, fontWeight: FontWeight.w700)),
                          ),
                        ]),
                        const SizedBox(height: 2),
                        Text(bill != null ? 'Bill was $bill' : 'Due ${r['due_fmt']}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
                        const SizedBox(height: 6),
                        Row(children: [
                          Expanded(
                            child: Text(
                              r['amount'] == null ? 'Amount not added' : inr(_n(r['amount'])),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: r['amount'] == null
                                  ? TextStyle(fontSize: 12, color: cs.onSurfaceVariant)
                                  : const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 17,
                                      fontFeatures: [FontFeature.tabularFigures()]),
                            ),
                          ),
                          const SizedBox(width: 6),
                          FilledButton(
                            key: i == 0 ? const ValueKey('cards-next-pay') : null,
                            style: FilledButton.styleFrom(
                              backgroundColor: g.last,
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                            ),
                            onPressed: () => onPay(id),
                            child: const Text('Mark paid'),
                          ),
                        ]),
                      ]),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      key: const ValueKey('cards-next'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (var i = 0; i < rows.length && i < 3; i++) ticket(rows[i], i)],
    );
  }
}

// ── 3. The month at a glance ────────────────────────────────────────────────

class _MonthStrip extends StatelessWidget {
  const _MonthStrip({required this.month});
  final Map<String, dynamic> month;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final days = _n(month['days']).toInt().clamp(28, 31);
    final today = _n(month['today']).toInt();
    final marks = ((month['marks'] as List?) ?? const []).cast<Map>();
    final small = TextStyle(fontSize: 10, color: cs.onSurfaceVariant);

    Widget cell(int day) {
      final here = marks.where((m) => _n(m['day']).toInt() == day).toList();
      final bills = here.where((m) => m['kind'] == 'bill').toList();
      final dues = here.where((m) => m['kind'] == 'due').toList();
      Color colourOf(Map m) => gradientFor('${m['bank'] ?? ''}').last;
      return Expanded(
        child: Container(
          height: 32,
          margin: const EdgeInsets.symmetric(horizontal: 0.5),
          decoration: BoxDecoration(
            color: day == today ? cs.onSurface : cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(3),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: bills.isEmpty
                  ? const SizedBox(height: 7)
                  : Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: colourOf(bills.first), width: 2),
                      ),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: dues.isEmpty
                  ? const SizedBox(height: 7)
                  : Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: colourOf(dues.first)
                            .withValues(alpha: dues.first['paid'] == true ? 0.35 : 1),
                      ),
                    ),
            ),
          ]),
        ),
      );
    }

    return _Box(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${'${month['label'] ?? ''}'.toUpperCase()} AT A GLANCE',
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.1,
                color: cs.onSurfaceVariant)),
        const SizedBox(height: 8),
        Row(key: const ValueKey('cards-month'), children: [for (var i = 1; i <= days; i++) cell(i)]),
        const SizedBox(height: 4),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text('1', style: small),
          Text('Today $today', style: small.copyWith(fontWeight: FontWeight.w700)),
          Text('$days', style: small),
        ]),
        const SizedBox(height: 6),
        Wrap(spacing: 12, runSpacing: 4, children: [
          _legend(Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                  shape: BoxShape.circle, border: Border.all(color: cs.onSurfaceVariant, width: 2))),
              'Bill date', small),
          _legend(Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(shape: BoxShape.circle, color: cs.onSurfaceVariant)),
              'Due date', small),
          _legend(Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                  shape: BoxShape.circle, color: cs.onSurfaceVariant.withValues(alpha: 0.35))),
              'Paid', small),
        ]),
      ]),
    );
  }

  Widget _legend(Widget dot, String text, TextStyle style) =>
      Row(mainAxisSize: MainAxisSize.min, children: [dot, const SizedBox(width: 4), Text(text, style: style)]);
}

// ── 4. Which card today ─────────────────────────────────────────────────────

class _Best extends StatelessWidget {
  const _Best({required this.rows});
  final List<Map> rows;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final top = rows.first;
    final most = rows.map((r) => _n(r['days'])).fold<num>(1, (a, b) => b > a ? b : a);
    String bankOf(Map r) => '${r['bank'] ?? 'Card'}';
    // The card whose bill is made in the next few days gets a jump; say so.
    final jump = rows.where((r) {
      final best = DateTime.tryParse('${r['best_day']}');
      if (best == null) return false;
      final wait = best.difference(DateUtils.dateOnly(DateTime.now())).inDays;
      return wait >= 1 && wait <= 3 && _n(r['best_days']) - _n(r['days']) >= 10;
    }).toList();

    return _Box(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          key: const ValueKey('cards-best'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
              color: const Color(0xFFE3F5EC), borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            const Text('✦', style: TextStyle(fontSize: 17, color: _ok)),
            const SizedBox(width: 10),
            Expanded(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: 'Use ${bankOf(top)} today',
                      style: const TextStyle(fontWeight: FontWeight.w800, color: _ok)),
                  TextSpan(text: ': pay by ${top['pay_by_fmt']}, '),
                  TextSpan(
                      text: '${_n(top['days'])} days',
                      style: const TextStyle(fontWeight: FontWeight.w800, color: _ok)),
                  const TextSpan(text: ' interest-free.'),
                ]),
                style: const TextStyle(fontSize: 12.5, color: Color(0xFF1C1424)),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 6),
        for (final r in rows.take(5))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              SizedBox(
                width: 64,
                child: Text(bankOf(r),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
              ),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: _n(r['days']) / most,
                    minHeight: 10,
                    backgroundColor: cs.surfaceContainerHighest,
                    valueColor: AlwaysStoppedAnimation(gradientFor(bankOf(r)).last),
                  ),
                ),
              ),
              SizedBox(
                width: 46,
                child: Text('${_n(r['days'])} days',
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
              ),
            ]),
          ),
        for (final r in jump.take(1))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '${bankOf(r)} goes up to ${_n(r['best_days'])} days from ${r['best_day_fmt']}. Its bill is made the day before.',
              style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
            ),
          ),
        if (rows.any((r) => r['estimated'] == true))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Cards with no bill date are worked out as if the bill comes 20 days before the due date.',
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          ),
      ]),
    );
  }
}

// ── 5. Tips ─────────────────────────────────────────────────────────────────

class _Tips extends StatelessWidget {
  const _Tips({required this.rows});
  final List<Map> rows;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    (String, Color, Color) look(String tone) => switch (tone) {
          'bad' => ('!', _bad, const Color(0xFFFDE5EB)),
          'warn' => ('%', _warn, const Color(0xFFFEF2DC)),
          'good' => ('✓', _ok, const Color(0xFFE3F5EC)),
          _ => ('⏳', _info, const Color(0xFFE4ECFF)),
        };
    return _Box(
      child: Column(key: const ValueKey('cards-tips'), children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) Divider(height: 18, color: cs.outlineVariant.withValues(alpha: 0.5)),
          Builder(builder: (_) {
            final (icon, fg, bg) = look('${rows[i]['tone']}');
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(9)),
                child: Text(icon, style: TextStyle(color: fg, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${rows[i]['title']}',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  const SizedBox(height: 2),
                  Text('${rows[i]['body']}',
                      style: TextStyle(fontSize: 12, height: 1.4, color: cs.onSurfaceVariant)),
                ]),
              ),
            ]);
          }),
        ],
      ]),
    );
  }
}
