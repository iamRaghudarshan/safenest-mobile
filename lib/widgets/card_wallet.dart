/// Credit cards as a wallet (design C, picked 17 Dec 2026): the OPEN card in
/// full with its bill facts and Mark paid under it, and every other card
/// stacked below showing only its top strip — name, card type, last four,
/// pay-by and a status pill. Tapping a strip opens that card; tapping the
/// open card edits it. The first card (most urgent in the chosen order) is
/// open to begin with.
library;

import 'package:flutter/material.dart';

import '../card_filters.dart';
import 'card_face.dart';

int? _int(dynamic v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');
String _s(dynamic v) => '${v ?? ''}'.trim();

/// 'Paid', '10 days late · 7 Dec', 'Due today · 17 Dec', 'Due tomorrow ·
/// 18 Dec', 'Due in 5 days · 22 Dec': how long AND the date itself, so
/// nobody has to count forward from today.
String cardStatus(Map<String, dynamic> c) {
  if (cardPaid(c)) return 'Paid';
  final n = _int(c['days_left']);
  if (n == null) return 'No due date';
  final d = dayMonth(c['pay_by']);
  final on = d == '—' ? '' : ' · $d';
  if (n < 0) return '${-n} day${n == -1 ? '' : 's'} late$on';
  if (n == 0) return 'Due today$on';
  if (n == 1) return 'Due tomorrow$on';
  return 'Due in $n days$on';
}

/// Late red, this week orange, later indigo, paid green.
Color cardStatusInk(Map<String, dynamic> c) {
  if (cardPaid(c)) return const Color(0xFF15803D);
  final n = _int(c['days_left']) ?? 99;
  if (n < 0) return const Color(0xFFB91C1C);
  if (n <= 7) return const Color(0xFFC2410C);
  return const Color(0xFF3730A3);
}

class CardWallet extends StatefulWidget {
  const CardWallet({
    super.key,
    required this.rows,
    required this.colourIndex,
    this.groups,
    this.bestId,
    required this.onEdit,
    required this.onPay,
  });

  /// Cards in the chosen order, already filtered.
  final List<Map<String, dynamic>> rows;

  /// Grouped by bank: the stack is drawn per bank under its heading.
  final List<CardGroup>? groups;

  /// The card's place in the WHOLE list, which picks its colour, so a filter
  /// never recolours a card.
  final int Function(Map<String, dynamic>) colourIndex;
  final dynamic bestId;
  final void Function(Map<String, dynamic>) onEdit;
  final void Function(Map<String, dynamic>, {required bool paid}) onPay;

  @override
  State<CardWallet> createState() => _CardWalletState();
}

class _CardWalletState extends State<CardWallet> {
  String? _openId;
  final _top = GlobalKey();

  Map<String, dynamic> get _open {
    for (final r in widget.rows) {
      if ('${r['id']}' == _openId) return r;
    }
    return widget.rows.first;
  }

  void _select(Map<String, dynamic> c) {
    setState(() => _openId = '${c['id']}');
    final ctx = _top.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final open = _open;
    final openId = '${open['id']}';
    final label = t.textTheme.labelSmall?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: 0.8,
      color: t.colorScheme.onSurfaceVariant,
    );
    final rest = widget.rows.where((r) => '${r['id']}' != openId).toList();
    final restGroups = widget.groups
        ?.map((g) => CardGroup(g.bank, g.rows.where((r) => '${r['id']}' != openId).toList()))
        .where((g) => g.rows.isNotEmpty)
        .toList();

    return Column(
      key: _top,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 4, 2, 8),
          child: Row(children: [
            Expanded(child: Text('OPEN CARD', style: label)),
            TextButton.icon(
              key: const ValueKey('wallet-edit'),
              onPressed: () => widget.onEdit(open),
              icon: const Icon(Icons.edit_outlined, size: 16),
              label: const Text('Edit'),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            ),
          ]),
        ),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          child: KeyedSubtree(
            key: ValueKey('open-$openId'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _OpenFace(
                  card: open,
                  index: widget.colourIndex(open),
                  best: widget.bestId != null && '${widget.bestId}' == openId,
                  onTap: () => widget.onEdit(open),
                ),
                const SizedBox(height: 10),
                _Facts(card: open, onPay: widget.onPay),
              ],
            ),
          ),
        ),
        if (rest.isNotEmpty) ...[
          const SizedBox(height: 18),
          Padding(padding: const EdgeInsets.fromLTRB(2, 0, 2, 8), child: Text('TAP A CARD TO OPEN IT', style: label)),
          if (restGroups == null)
            _Stack(rows: rest, colourIndex: widget.colourIndex, onTap: _select)
          else
            for (final g in restGroups) ...[
              Padding(
                key: ValueKey('cards-group-${g.bank}'),
                padding: const EdgeInsets.fromLTRB(2, 8, 2, 8),
                child: Text(
                  '${g.bank} · ${g.rows.length} card${g.rows.length == 1 ? '' : 's'}',
                  style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
              _Stack(rows: g.rows, colourIndex: widget.colourIndex, onTap: _select),
            ],
        ],
      ],
    );
  }
}

/// The open card: name and status, chip, masked number, bank and validity,
/// card type. White on the card's gradient.
class _OpenFace extends StatelessWidget {
  const _OpenFace({required this.card, required this.index, required this.best, required this.onTap});
  final Map<String, dynamic> card;
  final int index;
  final bool best;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final g = gradientAt(index);
    final name = _s(card['bank']).isEmpty ? 'Card' : _s(card['bank']);
    final issuer = _s(card['issuer_bank']);
    final exp = _s(card['expiry']);
    final expired = card['expired'] == true, soon = card['expires_soon'] == true;
    final last4 = _s(card['last4']);
    final net = _s(card['network']);
    return Semantics(
      button: true,
      label: '$name, ${cardStatus(card)}. Tap to edit.',
      child: Material(
        key: ValueKey('wallet-open-${card['id']}'),
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        elevation: 6,
        shadowColor: g.first.withValues(alpha: 0.45),
        child: InkWell(
          onTap: onTap,
          child: Ink(
            height: 196,
            decoration: BoxDecoration(gradient: LinearGradient(colors: g, begin: Alignment.topLeft, end: Alignment.bottomRight)),
            child: Stack(children: [
              Positioned(
                right: -50,
                top: -60,
                child: Container(
                  width: 180,
                  height: 180,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: 0.10)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Expanded(
                        child: Text(name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w800)),
                      ),
                      const SizedBox(width: 8),
                      _Pill(text: cardStatus(card), ink: cardStatusInk(card)),
                    ]),
                    if (best)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(999)),
                          child: const Text('BEST TO USE TODAY',
                              style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.5)),
                        ),
                      ),
                    const Spacer(),
                    Container(
                      width: 40,
                      height: 29,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        gradient: const LinearGradient(colors: [Color(0xFFFDE68A), Color(0xFFD4A017)]),
                      ),
                    ),
                    const Spacer(),
                    Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('••••  ${last4.isEmpty ? '····' : last4}',
                              style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600, letterSpacing: 2)),
                          const SizedBox(height: 4),
                          Text(
                            [
                              if (issuer.isNotEmpty) issuer,
                              if (exp.isNotEmpty) '${expired ? 'Expired' : 'Thru'} $exp',
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: expired || soon ? const Color(0xFFFDE68A) : Colors.white.withValues(alpha: 0.88),
                              fontSize: 12,
                              fontWeight: expired || soon ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ]),
                      ),
                      if (net.isNotEmpty)
                        Text(net,
                            style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic)),
                    ]),
                  ],
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Under the open card: Statement, Period, Pay by; Limit, Free days, and
/// Mark paid (or Undo).
class _Facts extends StatelessWidget {
  const _Facts({required this.card, required this.onPay});
  final Map<String, dynamic> card;
  final void Function(Map<String, dynamic>, {required bool paid}) onPay;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final paid = cardPaid(card);
    final left = _int(card['days_left']);
    final limit = num.tryParse('${card['credit_limit'] ?? ''}') ?? 0;
    final from = card['period_from'], to = card['period_to'];
    Widget fact(String k, String v, {Color? ink, String? key}) => Column(
          key: key == null ? null : ValueKey(key),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(k, style: t.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700, color: cs.onSurfaceVariant, letterSpacing: 0.4)),
            const SizedBox(height: 2),
            Text(v,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w800, color: ink)),
          ],
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Column(children: [
        Row(children: [
          Expanded(child: fact('STATEMENT', dayMonth(card['last_bill']))),
          Expanded(
            flex: 2,
            child: fact('BILL PERIOD', from == null ? '—' : '${dayMonth(from)} – ${dayMonth(to)}'),
          ),
          Expanded(
            child: fact(paid ? 'NEXT BILL' : 'PAY BY', paid ? dayMonth(card['next_bill']) : dayMonth(card['pay_by']),
                ink: paid ? null : cardStatusInk(card), key: 'wallet-payby'),
          ),
        ]),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(child: fact('LIMIT', limit > 0 ? inrFull(limit) : 'Not set')),
          Expanded(
            child: fact('FREE DAYS', '${_int(card['free_days']) ?? '—'}', ink: const Color(0xFF1D4ED8)),
          ),
          Expanded(
            child: paid
                ? OutlinedButton(
                    key: const ValueKey('wallet-pay'),
                    onPressed: () => onPay(card, paid: false),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 38), visualDensity: VisualDensity.compact),
                    child: const Text('Undo paid'),
                  )
                : FilledButton(
                    key: const ValueKey('wallet-pay'),
                    onPressed: () => onPay(card, paid: true),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 38),
                      backgroundColor: left != null && left < 0 ? const Color(0xFFB91C1C) : const Color(0xFFDB2777),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('Mark paid'),
                  ),
          ),
        ]),
      ]),
    );
  }
}

/// The other cards, each showing its top strip; the last one shows whole.
class _Stack extends StatelessWidget {
  const _Stack({required this.rows, required this.colourIndex, required this.onTap});
  final List<Map<String, dynamic>> rows;
  final int Function(Map<String, dynamic>) colourIndex;
  final void Function(Map<String, dynamic>) onTap;

  static const _peek = 62.0;
  static const _height = 112.0;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _peek * (rows.length - 1) + _height,
      child: Stack(children: [
        for (var i = 0; i < rows.length; i++)
          Positioned(
            left: 0,
            right: 0,
            top: _peek * i,
            height: _height,
            child: _Strip(card: rows[i], index: colourIndex(rows[i]), onTap: () => onTap(rows[i])),
          ),
      ]),
    );
  }
}

class _Strip extends StatelessWidget {
  const _Strip({required this.card, required this.index, required this.onTap});
  final Map<String, dynamic> card;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final g = gradientAt(index);
    final name = _s(card['bank']).isEmpty ? 'Card' : _s(card['bank']);
    final net = _s(card['network']);
    final last4 = _s(card['last4']);
    final paid = cardPaid(card);
    final sub = [
      [if (net.isNotEmpty) net, if (last4.isNotEmpty) '•• $last4'].join(' '),
      // The pay-by date is in the status pill now; a paid card shows its next bill.
      if (paid) 'next bill ${dayMonth(card['next_bill'])}',
    ].where((s) => s.isNotEmpty).join(' · ');
    return Material(
      key: ValueKey('wallet-strip-${card['id']}'),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      elevation: 3,
      shadowColor: Colors.black38,
      child: InkWell(
        onTap: onTap,
        child: Ink(
          decoration: BoxDecoration(gradient: LinearGradient(colors: g, begin: Alignment.topLeft, end: Alignment.bottomRight)),
          padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
          child: Align(
            alignment: Alignment.topCenter,
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text(sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.88), fontSize: 12)),
                ]),
              ),
              const SizedBox(width: 8),
              _Pill(text: cardStatus(card), ink: cardStatusInk(card)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.ink});
  final String text;
  final Color ink;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(999)),
        child: Text(text, style: TextStyle(color: ink, fontSize: 11, fontWeight: FontWeight.w800)),
      );
}
