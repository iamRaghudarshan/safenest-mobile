/// The credit card (option A, approved 16 Dec 2026, the same as the web
/// app's card view): a real card face in the card's colour with its serial
/// number, bank, due-in tag, chip, last four and bill/due days; under it
/// "till bill + to pay = free days" for a purchase today, and Pay by with
/// Mark paid. Every number comes from the server's calendar-aware
/// `money.card_cycle`, so the phone does no date arithmetic of its own.
///
/// THE COLOUR COMES FROM THE CARD'S POSITION in the list, as on the web
/// (`SKINS` in frontend/src/screens/Cards.tsx, same order), so two cards
/// never share a colour while there are six or fewer.
library;

import 'package:flutter/material.dart';

/// The six, in the web app's order: [from, to, ink]. All deep enough for
/// white text.
const _skins = <List<Color>>[
  [Color(0xFF6D28D9), Color(0xFFC026D3), Color(0xFF7C3AED)],
  [Color(0xFF1E3A8A), Color(0xFF0284C7), Color(0xFF2563EB)],
  [Color(0xFF9F1239), Color(0xFFEA580C), Color(0xFFE11D48)],
  [Color(0xFF115E59), Color(0xFF15803D), Color(0xFF0D9488)],
  [Color(0xFF78350F), Color(0xFFD97706), Color(0xFFC2410C)],
  [Color(0xFF334155), Color(0xFF0F172A), Color(0xFF475569)],
];

List<Color> _skin(int i) => _skins[i.abs() % _skins.length];

/// The gradient of the card at [index] in the list.
List<Color> gradientAt(int index) => _skin(index).sublist(0, 2);

/// The card's ink: its free days and Mark paid are drawn in it.
Color inkAt(int index) => _skin(index)[2];

/// 5 -> 5th, 22 -> 22nd, 11 -> 11th. The web app's `ordinal()`, with JS's
/// sign-keeping % reproduced by `remainder()` (Dart's % would give "11st").
String ordinal(int n) {
  const s = ['th', 'st', 'nd', 'rd'];
  final v = n % 100;
  String? at(int i) => i >= 0 && i < s.length ? s[i] : null;
  return '$n${at((v - 20).remainder(10)) ?? at(v) ?? s[0]}';
}

const _mon = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// '2027-01-12' -> '12 Jan'. Read as a calendar date, no time zone involved.
String dayMonth(dynamic iso) {
  final p = '${iso ?? ''}'.split('-');
  if (p.length < 3) return '—';
  final m = int.tryParse(p[1]), d = int.tryParse(p[2].substring(0, p[2].length.clamp(0, 2)));
  if (m == null || d == null || m < 1 || m > 12) return '—';
  return '$d ${_mon[m - 1]}';
}

/// 'In 5 days', 'Tomorrow', 'Today', '3 days late'.
String inDays(int n) => n < 0
    ? '${-n} day${n == -1 ? '' : 's'} late'
    : n == 0
        ? 'Today'
        : n == 1
            ? 'Tomorrow'
            : 'In $n days';

/// Red within 3 days (or late), amber within 10, green after.
Color dueColour(int n) => n <= 3
    ? const Color(0xFFC81E1E)
    : n <= 10
        ? const Color(0xFFB45309)
        : const Color(0xFF15803D);

int? _int(dynamic v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');

/// ₹1,20,000 — Indian grouping, no paise.
String inrFull(num v) {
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

/// Days till bill + days to pay = free days. On a card ([onCard]) it is
/// white on the gradient with the total on white; on the page it uses
/// [ink] tints and shows the two dates under the numbers.
class FreeDaysSplit extends StatelessWidget {
  const FreeDaysSplit({super.key, required this.card, required this.ink, this.onCard = true});
  final Map<String, dynamic> card;
  final Color ink;
  final bool onCard;

  @override
  Widget build(BuildContext context) {
    final soft = onCard ? Colors.white : Theme.of(context).colorScheme.onSurfaceVariant;
    Widget cell(String n, String label, {bool sum = false, String? date}) => Expanded(
          flex: sum ? 11 : 10,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
            decoration: BoxDecoration(
              color: sum
                  ? (onCard ? Colors.white : ink.withValues(alpha: 0.12))
                  : (onCard ? Colors.transparent : Theme.of(context).colorScheme.surfaceContainerHighest),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(n,
                  style: TextStyle(
                      fontSize: onCard ? 17 : 20,
                      fontWeight: FontWeight.w800,
                      height: 1.1,
                      color: sum ? ink : (onCard ? Colors.white : null),
                      fontFeatures: const [FontFeature.tabularFigures()])),
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: sum ? ink : soft)),
              if (date != null) ...[
                const SizedBox(height: 3),
                DateChip(date, ink: ink, onCard: false, small: true),
              ],
            ]),
          ),
        );
    Widget op(String s) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Text(s,
              style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: soft.withValues(alpha: 0.75))),
        );
    final row = Row(children: [
      cell('${_int(card['to_bill']) ?? '—'}', onCard ? 'Till bill' : 'Days till bill',
          date: onCard ? null : 'Bill ${dayMonth(card['today_bill'])}'),
      op('+'),
      cell('${_int(card['to_pay']) ?? '—'}', onCard ? 'To pay' : 'Days to pay',
          date: onCard ? null : 'Due ${dayMonth(card['today_due'])}'),
      op('='),
      cell('${_int(card['free_days']) ?? '—'}', 'Free days', sum: true),
    ]);
    if (!onCard) return row;
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.13),
        border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
        borderRadius: BorderRadius.circular(11),
      ),
      child: row,
    );
  }
}

/// The server's money.card_cycle, for the form's preview before saving.
/// Dates in UTC so a day is always 24 hours. Keys match the API's.
Map<String, dynamic> cardCyclePreview(int billDay, int dueDay, DateTime now) {
  DateTime on(int y, int m, int d) {
    final last = DateTime.utc(y, m + 1, 0).day;
    return DateTime.utc(y, m, d < last ? d : last);
  }

  DateTime addM(DateTime t, int n, int d) => on(t.year, t.month + n, d);
  int days(DateTime a, DateTime b) => b.difference(a).inDays;
  String iso(DateTime t) => t.toIso8601String().substring(0, 10);
  DateTime dueAfter(DateTime bill) {
    final d = on(bill.year, bill.month, dueDay);
    return d.isAfter(bill) ? d : addM(d, 1, dueDay);
  }

  final today = DateTime.utc(now.year, now.month, now.day);
  var last = on(today.year, today.month, billDay);
  if (last.isAfter(today)) last = addM(last, -1, billDay);
  final from = addM(last, -1, billDay).add(const Duration(days: 1));
  final due = dueAfter(last);
  final next = addM(last, 1, billDay);
  final nextDue = dueAfter(next);
  return {
    'last_bill': iso(last), 'period_from': iso(from), 'period_to': iso(last),
    'cycle_days': days(from, last) + 1, 'pay_by': iso(due), 'grace_days': days(last, due),
    'free_max': days(last.add(const Duration(days: 1)), nextDue), 'free_min': days(next, nextDue),
  };
}

/// Under the card form's four dates: the period length, days to pay and
/// interest-free range, and a warning when the dates look wrong.
class CardDatesNote extends StatelessWidget {
  const CardDatesNote({super.key, required this.from, required this.to, required this.statement,
      required this.due, required this.billDay, required this.dueDay});
  final String? from, to, statement, due;
  final int billDay, dueDay;

  @override
  Widget build(BuildContext context) {
    DateTime? p(String? s) => (s == null || s.length < 10) ? null : DateTime.tryParse(s.substring(0, 10));
    final f = p(from), t = p(to), s = p(statement), d = p(due);
    final soft = TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant);
    const warn = TextStyle(fontSize: 12, color: Color(0xFFB45309), fontWeight: FontWeight.w600);
    if (f == null || t == null || s == null || d == null) {
      return const Text('Fill in all four dates.', style: warn);
    }
    if (f.isAfter(t) || t.isAfter(s) || !s.isBefore(d)) {
      return const Text('Dates must run: period from, period to, statement date, then due date.', style: warn);
    }
    final period = t.difference(f).inDays + 1, grace = d.difference(s).inDays;
    final auto = cardCyclePreview(billDay, dueDay, DateTime.now());
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text('$period days in the period · $grace days from statement to due date · '
          'interest-free ${auto['free_min']}–${auto['free_max']} days', style: soft),
      if (grace < 15)
        const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text('Banks give at least 15 days to pay (usually 18–25). Check the dates.', style: warn)),
      if (grace > 30 || period > 35 || period < 25)
        const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text('That is unusual for one bill. Check the dates on your statement.', style: warn)),
    ]);
  }
}

/// Under the card form's two days: what they mean on the calendar today.
class CardCyclePreview extends StatelessWidget {
  const CardCyclePreview({super.key, required this.billDay, required this.dueDay, required this.ink});
  final int billDay;
  final int dueDay;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    if (billDay == dueDay) {
      return _hint(context, 'The bill date and the due date are usually about 20 days apart. Check your statement.');
    }
    final p = cardCyclePreview(billDay, dueDay, DateTime.now());
    final grace = p['grace_days'] as int;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      BillPeriodStrip(card: p, ink: ink),
      const SizedBox(height: 6),
      Text('Interest-free: ${p['free_min']}–${p['free_max']} days, the most if you buy the day after the statement.',
          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      if (grace < 15)
        _hint(context, 'Only $grace days between statement and due date. Banks give at least 15 (usually 18–25). Check both dates.'),
      if (grace > 30)
        _hint(context, '$grace days between statement and due date is more than any bank gives. Check both dates.'),
    ]);
  }

  Widget _hint(BuildContext context, String t) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(t, style: const TextStyle(fontSize: 12, color: Color(0xFFB45309), fontWeight: FontWeight.w600)),
      );
}

/// The last statement as the bank prints it: statement date, the billing
/// period it covers (day after the previous statement through the statement
/// date, both counted) and the due date with the days between.
class BillPeriodStrip extends StatelessWidget {
  const BillPeriodStrip({super.key, required this.card, required this.ink});
  final Map<String, dynamic> card;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cycle = _int(card['cycle_days']);
    final grace = _int(card['grace_days']);
    Widget col(String label, String value, String? sub, {int flex = 10}) => Expanded(
          flex: flex,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(label,
                maxLines: 1,
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.3, color: scheme.onSurfaceVariant)),
            Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 12.5, fontWeight: FontWeight.w800, fontFeatures: [FontFeature.tabularFigures()])),
            if (sub != null)
              Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant)),
          ]),
        );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(color: ink.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(9)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        col('STATEMENT', dayMonth(card['last_bill']), null, flex: 8),
        col('BILL PERIOD', '${dayMonth(card['period_from'])} – ${dayMonth(card['period_to'])}',
            cycle == null ? null : '$cycle days', flex: 13),
        col('DUE', dayMonth(card['pay_by']), grace == null ? null : '$grace days after', flex: 9),
      ]),
    );
  }
}

/// A highlighted date. White with the card's ink on a card; a tint of the
/// module colour on the page.
class DateChip extends StatelessWidget {
  const DateChip(this.text, {super.key, required this.ink, this.onCard = true, this.small = false});
  final String text;
  final Color ink;
  final bool onCard;
  final bool small;

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.symmetric(horizontal: small ? 5 : 7, vertical: 1),
        decoration: BoxDecoration(
          color: onCard ? Colors.white : ink.withValues(alpha: 0.13),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(text,
            maxLines: 1,
            style: TextStyle(
                color: ink,
                fontSize: small ? 10.5 : 11.5,
                fontWeight: FontWeight.w800)),
      );
}

class CardFace extends StatelessWidget {
  const CardFace({
    super.key,
    required this.card,
    this.index = 0,
    this.best = false,
    this.compact = false,
    this.onTap,
    this.onPay,
  });

  /// A row of `/api/cards`, cycle fields included.
  final Map<String, dynamic> card;

  /// Position in the list: the serial number is index + 1, and the colour.
  final int index;

  /// The card to spend on today (`use_today` of `/api/cards/overview`).
  final bool best;

  /// Kept for callers; the card is already compact.
  final bool compact;
  final VoidCallback? onTap;

  /// Present in the list; without it there is nothing to press, so the
  /// Mark paid button is left off.
  final VoidCallback? onPay;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bank = '${card['bank'] ?? ''}';
    final g = gradientAt(index);
    final ink = inkAt(index);
    final paid = card['paid'] == true || (card['paid'] == null && card['paid_this_month'] == true);
    final last4 = '${card['last4'] ?? ''}';
    final limit = card['credit_limit'] is num
        ? card['credit_limit'] as num
        : num.tryParse('${card['credit_limit'] ?? ''}');
    final billDay = _int(card['bill_day']);
    final dueDay = _int(card['due_day']);
    final issuer = '${card['issuer_bank'] ?? ''}';
    final expiry = '${card['expiry'] ?? ''}';
    final left = _int(card['days_left']) ?? _int(card['days_until']) ?? 0;
    final hasCycle = card['free_days'] != null;
    const white = TextStyle(color: Colors.white);
    final dueText = paid
        ? '✓ Paid'
        : left < 0
            ? '${-left} day${left == -1 ? '' : 's'} late'
            : left == 0
                ? 'Due today'
                : 'Due in $left day${left == 1 ? '' : 's'}';

    Widget pill(String t, {Color? bg, Color? fg}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
              color: bg ?? Colors.white.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(99)),
          child: Text(t,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: fg ?? Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800)),
        );

    final face = Container(
      height: 156,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: g),
        borderRadius: BorderRadius.circular(14),
        boxShadow: [BoxShadow(color: g.first.withValues(alpha: 0.3), blurRadius: 16, offset: const Offset(0, 8))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.22), shape: BoxShape.circle),
            child: Text('${index + 1}', style: white.copyWith(fontSize: 11, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(bank.isEmpty ? 'Card' : bank,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: white.copyWith(fontSize: 15, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 120),
            child: pill(dueText, bg: Colors.white, fg: paid ? const Color(0xFF15803D) : dueColour(left)),
          ),
        ]),
        const Spacer(),
        Row(children: [
          Container(
            width: 34,
            height: 24,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(5),
              gradient: const LinearGradient(colors: [Color(0xFFFDE68A), Color(0xFFD4A017)]),
            ),
          ),
          const Spacer(),
          if (best) Flexible(child: pill('BEST TODAY')),
          if ('${card['network'] ?? ''}'.isNotEmpty) ...[
            const SizedBox(width: 6),
            Text('${card['network']}',
                style: white.copyWith(fontSize: 12.5, fontWeight: FontWeight.w800, letterSpacing: 0.4)),
          ],
        ]),
        const Spacer(),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text('••••  ${last4.isEmpty ? '····' : last4}',
                  style: white.copyWith(
                      fontSize: 15, letterSpacing: 2, fontFeatures: const [FontFeature.tabularFigures()])),
              if (limit != null && limit > 0 || issuer.isNotEmpty || expiry.isNotEmpty)
                Text(
                    [
                      if (issuer.isNotEmpty) issuer,
                      if (expiry.isNotEmpty) '${card['expired'] == true ? 'Expired' : 'Thru'} $expiry',
                      if (limit != null && limit > 0) 'Limit ${inrFull(limit)}',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: card['expired'] == true || card['expires_soon'] == true
                            ? const Color(0xFFFDE68A)
                            : Colors.white.withValues(alpha: 0.85),
                        fontSize: 11)),
            ]),
          ),
          Text('Bill ${billDay == null ? '—' : ordinal(billDay)}\nDue ${dueDay == null ? '—' : ordinal(dueDay)}',
              textAlign: TextAlign.right,
              style: white.copyWith(fontSize: 11.5, height: 1.35, fontWeight: FontWeight.w600)),
        ]),
      ]),
    );

    Widget part(String n, String label, {bool sum = false}) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
            decoration: BoxDecoration(
              color: sum ? ink : ink.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: n,
                    style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                        color: sum ? Colors.white : scheme.onSurface)),
                TextSpan(text: ' $label'),
              ]),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: sum ? Colors.white : scheme.onSurfaceVariant),
            ),
          ),
        );
    Widget op(String t) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(t, style: TextStyle(fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant)),
        );

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: ink.withValues(alpha: 0.3)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          face,
          if (hasCycle) ...[
            const SizedBox(height: 10),
            Row(children: [
              part('${_int(card['to_bill']) ?? '—'}', 'till bill'),
              op('+'),
              part('${_int(card['to_pay']) ?? '—'}', 'to pay'),
              op('='),
              part('${_int(card['free_days']) ?? '—'}', 'free days', sum: true),
            ]),
          ],
          if (card['period_from'] != null) ...[
            const SizedBox(height: 8),
            BillPeriodStrip(card: card, ink: ink),
          ],
          const SizedBox(height: 10),
          Row(children: [
            const SizedBox(width: 4),
            Expanded(
              child: Text.rich(
                paid
                    ? TextSpan(children: [
                        const TextSpan(text: 'Next bill '),
                        TextSpan(text: dayMonth(card['next_bill']), style: const TextStyle(fontWeight: FontWeight.w800)),
                      ])
                    : TextSpan(children: [
                        const TextSpan(text: 'Pay by '),
                        TextSpan(
                            text: dayMonth(card['pay_by'] ?? card['next_due']),
                            style: const TextStyle(fontWeight: FontWeight.w800)),
                        if (card['last_bill'] != null)
                          TextSpan(
                              text: ' · ${dayMonth(card['last_bill'])} bill',
                              style: TextStyle(color: scheme.onSurfaceVariant)),
                      ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
            // Paid shows Undo: the phone has no payment-history sheet, so
            // this is the only way back from a mis-tap.
            if (onPay != null)
              FilledButton(
                onPressed: onPay,
                style: FilledButton.styleFrom(
                  backgroundColor: paid ? scheme.surfaceContainerHighest : ink,
                  foregroundColor: paid ? scheme.onSurface : Colors.white,
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                  visualDensity: VisualDensity.compact,
                ),
                child: Text(paid ? 'Undo' : 'Mark paid',
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              ),
          ]),
          if (card['estimated'] == true) ...[
            const SizedBox(height: 6),
            Text('Bill date not added, worked out as 20 days before due.',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11)),
          ],
        ]),
      ),
    );
  }
}

/// 1-31 in a seven-column grid: a day of the month in one tap, the same
/// picker the web card form uses.
class DayGrid extends StatelessWidget {
  const DayGrid({super.key, required this.value, required this.onPick, required this.colour});
  final int? value;
  final ValueChanged<int> onPick;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GridView.count(
      crossAxisCount: 7,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 6,
      crossAxisSpacing: 6,
      childAspectRatio: 1.15,
      padding: EdgeInsets.zero,
      children: [
        for (var d = 1; d <= 31; d++)
          Semantics(
            button: true,
            selected: value == d,
            child: Material(
              color: value == d ? colour : scheme.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: value == d ? colour : scheme.outlineVariant),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => onPick(d),
                child: Center(
                  child: Text('$d',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: value == d ? FontWeight.w800 : FontWeight.w600,
                        color: value == d ? Colors.white : scheme.onSurface,
                      )),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
