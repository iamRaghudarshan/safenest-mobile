/// The credit card, everything about it on its face (design approved
/// 15 Dec 2026, the same as the web app's `.cd-card`).
///
/// Four short rows: bank and last four with the limit; the bill and due days
/// with their next real dates in white chips; "till bill + to pay = free days"
/// for a purchase today; and the pay-by status with Mark paid. Every number
/// comes from the server's calendar-aware `money.card_cycle`, so the phone
/// never does date arithmetic of its own and cannot disagree with the web.
///
/// THE COLOUR IS DERIVED, NOT STORED. `gradientFor()` hashes the bank name
/// into one of seven, so HDFC is the same colour on the laptop and on the phone
/// for ever without a column to hold it. The hash has to match the web app's
/// exactly — same multiplier, same unsigned 32-bit wrap — and so does the
/// order of the seven (web `SKINS` in screens/Cards.tsx).
library;

import 'package:flutter/material.dart';

/// The seven, in the web app's order: [from, to, ink]. Ink is the deep colour
/// used for text on the white chips. All deep enough for white text.
const _skins = <List<Color>>[
  [Color(0xFF5B21B6), Color(0xFFA21CAF), Color(0xFF6D28D9)],
  [Color(0xFF1E3A8A), Color(0xFF0369A1), Color(0xFF1E40AF)],
  [Color(0xFF9F1239), Color(0xFFEA580C), Color(0xFFBE123C)],
  [Color(0xFF115E59), Color(0xFF15803D), Color(0xFF0F766E)],
  [Color(0xFF78350F), Color(0xFFB45309), Color(0xFF92400E)],
  [Color(0xFF334155), Color(0xFF0F172A), Color(0xFF334155)],
  [Color(0xFF4338CA), Color(0xFF7C3AED), Color(0xFF4338CA)],
];

int _skinIndex(String bank) {
  final src = bank.isEmpty ? 'card' : bank;
  var h = 0;
  for (final unit in src.codeUnits) {
    // `>>> 0` in the web app: an unsigned 32-bit wrap. Dart ints are 64-bit,
    // so without the mask the modulo lands elsewhere.
    h = (h * 31 + unit) & 0xFFFFFFFF;
  }
  return h % _skins.length;
}

/// The card's two gradient colours.
List<Color> gradientFor(String bank) => _skins[_skinIndex(bank)].sublist(0, 2);

/// The card's ink: its dates and free days are written in it on white.
Color inkFor(String bank) => _skins[_skinIndex(bank)][2];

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
    this.compact = false,
    this.onTap,
    this.onPay,
  });

  /// A row of `/api/cards`, cycle fields included.
  final Map<String, dynamic> card;

  /// Kept for callers; the card is already compact.
  final bool compact;
  final VoidCallback? onTap;

  /// Present in the list; without it there is nothing to press, so the
  /// Mark paid button is left off.
  final VoidCallback? onPay;

  @override
  Widget build(BuildContext context) {
    final bank = '${card['bank'] ?? ''}';
    final g = gradientFor(bank);
    final ink = inkFor(bank);
    final paid = card['paid'] == true || (card['paid'] == null && card['paid_this_month'] == true);
    final last4 = '${card['last4'] ?? ''}';
    final limit = card['credit_limit'] is num
        ? card['credit_limit'] as num
        : num.tryParse('${card['credit_limit'] ?? ''}');
    final billDay = _int(card['bill_day']);
    final dueDay = _int(card['due_day']);
    final left = _int(card['days_left']) ?? _int(card['days_until']) ?? 0;
    final hasCycle = card['free_days'] != null;
    const white = TextStyle(color: Colors.white);

    Widget dayPill(String label, int? day, dynamic next) => Container(
          padding: const EdgeInsets.fromLTRB(8, 3, 4, 3),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text('$label ', style: white.copyWith(fontSize: 12, fontWeight: FontWeight.w600)),
            Text(day == null ? '—' : ordinal(day),
                style: white.copyWith(fontSize: 12, fontWeight: FontWeight.w800)),
            if (next != null) ...[
              const SizedBox(width: 6),
              DateChip(dayMonth(next), ink: ink),
            ],
          ]),
        );

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(13, 12, 13, 12),
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: g),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(color: g.first.withValues(alpha: 0.35), blurRadius: 18, offset: const Offset(0, 8)),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(children: [
          Positioned(
            top: -72,
            right: -62,
            child: Container(
              width: 160,
              height: 160,
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), shape: BoxShape.circle),
            ),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: bank.isEmpty ? 'Card' : bank),
                    if (last4.isNotEmpty)
                      TextSpan(
                          text: '  •• $last4',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 1.2,
                              color: Colors.white.withValues(alpha: 0.8))),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: white.copyWith(fontSize: 15, fontWeight: FontWeight.w800),
                ),
              ),
              if (limit != null && limit > 0) ...[
                const SizedBox(width: 8),
                Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                  Text('Limit',
                      style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.8), fontSize: 10, fontWeight: FontWeight.w600)),
                  Text(inrFull(limit),
                      style: white.copyWith(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          height: 1.1,
                          fontFeatures: const [FontFeature.tabularFigures()])),
                ]),
              ],
            ]),
            const SizedBox(height: 9),
            Wrap(spacing: 6, runSpacing: 6, children: [
              dayPill('Bill', billDay, card['next_bill']),
              dayPill('Due', dueDay, card['next_due_date']),
            ]),
            if (hasCycle) ...[
              const SizedBox(height: 9),
              FreeDaysSplit(card: card, ink: ink),
            ],
            const SizedBox(height: 9),
            Row(children: [
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(99)),
                  child: Text(
                    paid
                        ? '✓ Paid · Next bill ${dayMonth(card['next_bill'])}'
                        : 'Pay by ${dayMonth(card['pay_by'] ?? card['next_due'])} · ${inDays(left)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: paid ? const Color(0xFF15803D) : dueColour(left),
                        fontSize: 12,
                        fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              const Spacer(),
              // Paid shows Undo: the phone has no payment-history sheet, so
              // this is the only way back from a mis-tap.
              if (onPay != null)
                Material(
                  color: Colors.white.withValues(alpha: 0.16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.5)),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: onPay,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Text(paid ? 'Undo' : 'Mark paid',
                          style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ),
            ]),
            if (card['estimated'] == true) ...[
              const SizedBox(height: 6),
              Text('Bill date not added, worked out as 20 days before due.',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 11)),
            ],
          ]),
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
