/// Credit cards as a wallet (design C, picked 17 Dec 2026): one stack of
/// cards, each showing its top strip — name, card type, last four and a
/// status pill with the date. Tapping a card opens it IN PLACE, in full with
/// its bill facts and Mark paid under it; tapping the open card edits it.
/// The first card (most urgent in the chosen order) is open to begin with.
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
  /// The card opened by a tap. Null: the first card (most urgent) is open.
  String? _openId;
  final _keys = <String, GlobalKey>{};

  GlobalKey _keyOf(String id) => _keys.putIfAbsent(id, GlobalKey.new);

  String get _openNow {
    for (final r in widget.rows) {
      if ('${r['id']}' == _openId) return _openId!;
    }
    return '${widget.rows.first['id']}';
  }

  /// Opens a card WHERE IT IS (17 Dec 2026: "it should expand in the same
  /// place"). The page only scrolls if the opened card would end up partly
  /// off screen, and then only as far as needed.
  void _open(Map<String, dynamic> c) {
    final id = '${c['id']}';
    setState(() => _openId = id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(milliseconds: 240), () {
        final ctx = _keys[id]?.currentContext;
        if (ctx == null || !ctx.mounted) return;
        Scrollable.ensureVisible(ctx,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      });
    });
  }

  /// One card in the stack: the open one in full with its facts; a closed
  /// one shows its top strip and lets the next card overlap the rest of it,
  /// unless it is the last of its stack.
  Widget _item(Map<String, dynamic> c, {required bool last}) {
    final id = '${c['id']}';
    final open = id == _openNow;
    return AnimatedSize(
      key: _keyOf(id),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: open
          ? Padding(
              padding: EdgeInsets.only(top: 6, bottom: last ? 0 : 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _OpenFace(
                    card: c,
                    index: widget.colourIndex(c),
                    best: widget.bestId != null && '${widget.bestId}' == id,
                    onTap: () => widget.onEdit(c),
                    onEdit: () => widget.onEdit(c),
                  ),
                  const SizedBox(height: 10),
                  _Facts(card: c, onPay: widget.onPay),
                ],
              ),
            )
          : Align(
              alignment: Alignment.topCenter,
              heightFactor: last ? 1 : _peek / _strip,
              child: SizedBox(
                height: _strip,
                child: _Strip(card: c, index: widget.colourIndex(c), onTap: () => _open(c)),
              ),
            ),
    );
  }

  static const _peek = 62.0;
  static const _strip = 112.0;

  List<Widget> _stack(List<Map<String, dynamic>> rows) => [
        for (var i = 0; i < rows.length; i++) _item(rows[i], last: i == rows.length - 1),
      ];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 4, 2, 6),
          child: Text('Tap a card to open it · tap an open card to edit it',
              style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
        ),
        if (widget.groups == null)
          ..._stack(widget.rows)
        else
          for (final g in widget.groups!) ...[
            Padding(
              key: ValueKey('cards-group-${g.bank}'),
              padding: const EdgeInsets.fromLTRB(2, 12, 2, 6),
              child: Text(
                '${g.bank} · ${g.rows.length} card${g.rows.length == 1 ? '' : 's'}',
                style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
            ),
            ..._stack(g.rows),
          ],
      ],
    );
  }
}

/// The open card: name and status, chip, masked number, bank and validity,
/// card type. White on the card's gradient.
class _OpenFace extends StatelessWidget {
  const _OpenFace({required this.card, required this.index, required this.best, required this.onTap, required this.onEdit});
  final Map<String, dynamic> card;
  final int index;
  final bool best;
  final VoidCallback onTap;
  final VoidCallback onEdit;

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
                      const SizedBox(width: 6),
                      Material(
                        color: Colors.white.withValues(alpha: 0.22),
                        shape: const CircleBorder(),
                        child: IconButton(
                          key: const ValueKey('wallet-edit'),
                          tooltip: 'Edit card',
                          onPressed: onEdit,
                          icon: const Icon(Icons.edit_outlined, size: 18, color: Colors.white),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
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
