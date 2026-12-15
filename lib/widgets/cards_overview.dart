/// The top of the Credit Cards screen (design approved 15 Dec 2026, the same
/// as the web app): "Use today" — the card with the most interest-free days
/// for a purchase today, split into days till bill + days to pay — and
/// "Pay next", the unpaid bills soonest first, each with its bill and due
/// dates and Mark paid. Then the "Your cards" heading for the list below.
///
/// The per-card numbers are the rows of `/api/cards` (the server's
/// calendar-aware `money.card_cycle`); only which card wins today, and from
/// when another does, comes from `/api/cards/overview`'s `use_today`.
library;

import 'package:flutter/material.dart';

import 'card_face.dart';

typedef JsonLoader = Future<Map<String, dynamic>> Function();

const _brand = Color(0xFFBE185D);

/// ₹48,200 / ₹3,00,000 — Indian grouping, as the server's `money.inr`.
String inr(num v) => inrFull(v);

/// ₹8.5L / ₹1.2Cr for short labels.
String inrShort(num v) {
  if (v >= 10000000) return '₹${(v / 10000000).toStringAsFixed(1)}Cr';
  if (v >= 100000) return '₹${(v / 100000).toStringAsFixed(1).replaceAll('.0', '')}L';
  return inr(v);
}

int _i(dynamic v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

class CardsOverview extends StatefulWidget {
  const CardsOverview({
    super.key,
    required this.load,
    required this.rows,
    this.version,
    required this.onPay,
    required this.onOpen,
    this.debugData,
  });

  /// `/api/cards/overview`, for `use_today`.
  final JsonLoader load;

  /// The rows of `/api/cards`.
  final List<Map<String, dynamic>> rows;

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
      // Offline or an older server: Pay next and the cards still show,
      // only "Use today" waits for the server.
    }
  }

  Map<String, dynamic>? _row(dynamic id) {
    for (final r in widget.rows) {
      if ('${r['id']}' == '$id') return r;
    }
    return null;
  }

  Widget _heading(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 6, 2, 8),
        child: Text(t.toUpperCase(),
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.1,
                color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );

  BoxDecoration _box(BuildContext c) => BoxDecoration(
        color: Theme.of(c).colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Theme.of(c).colorScheme.outlineVariant.withValues(alpha: 0.6)),
      );

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    if (rows.isEmpty) return const SizedBox.shrink();
    final use = (_d?['use_today'] as Map?)?.cast<String, dynamic>();
    final win = use == null ? null : _row(use['id']);
    final then = use == null ? null : _row(use['then_id']);
    final due = rows.where((r) => r['paid'] != true && r['pay_by'] != null).toList()
      ..sort((a, b) => _i(a['days_left']).compareTo(_i(b['days_left'])));
    final paid = rows.where((r) => r['paid'] == true).length;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (win != null) ...[
        _heading('Use today'),
        InkWell(
          key: const ValueKey('cards-use-today'),
          borderRadius: BorderRadius.circular(14),
          onTap: () => widget.onOpen(_i(win['id'])),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: _box(context),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Container(
                  width: 54,
                  height: 36,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: gradientFor('${win['bank'] ?? ''}')),
                    borderRadius: BorderRadius.circular(7),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${win['bank'] ?? 'Card'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 3),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 4,
                      runSpacing: 3,
                      children: [
                        Text('Bill', style: TextStyle(fontSize: 12.5, color: muted)),
                        DateChip(dayMonth(win['today_bill']), ink: _brand, onCard: false),
                        Text('· Pay by', style: TextStyle(fontSize: 12.5, color: muted)),
                        DateChip(dayMonth(win['today_due']), ink: _brand, onCard: false),
                      ],
                    ),
                  ]),
                ),
              ]),
              const SizedBox(height: 10),
              FreeDaysSplit(card: win, ink: _brand, onCard: false),
            ]),
          ),
        ),
        if (then != null && use?['until'] != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 7, 2, 0),
            child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, runSpacing: 3, children: [
              Text('↻ From', style: TextStyle(fontSize: 12.5, color: muted)),
              DateChip(dayMonth(use!['until']), ink: _brand, onCard: false),
              Text('${then['bank']} gives more (${_i(use['then_days'])} days).',
                  style: TextStyle(fontSize: 12.5, color: muted)),
            ]),
          ),
        const SizedBox(height: 10),
      ],
      _heading('Pay next'),
      Container(
        key: const ValueKey('cards-pay-next'),
        decoration: _box(context),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          for (var k = 0; k < due.length; k++) _payRow(context, due[k], first: k == 0),
          if (due.isEmpty || paid > 0)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(13, 10, 13, 10),
              decoration: BoxDecoration(
                border: due.isEmpty
                    ? null
                    : Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.6))),
              ),
              child: Text(
                due.isEmpty ? '✓ Every bill is paid' : '✓ $paid other card${paid == 1 ? '' : 's'} already paid',
                style: const TextStyle(color: Color(0xFF15803D), fontWeight: FontWeight.w700, fontSize: 13),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 10),
      _heading('Your cards'),
    ]);
  }

  Widget _payRow(BuildContext context, Map<String, dynamic> r, {required bool first}) {
    final left = _i(r['days_left']);
    final col = dueColour(left);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final p = '${r['pay_by']}'.split('-');
    final mon = p.length > 1 ? (int.tryParse(p[1]) ?? 1) : 1;
    const months = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
    return InkWell(
      onTap: () => widget.onOpen(_i(r['id'])),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        decoration: BoxDecoration(
          border: first
              ? null
              : Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.6))),
        ),
        child: Row(children: [
          Container(
            width: 44,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              Container(
                width: double.infinity,
                color: col,
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(months[(mon - 1).clamp(0, 11)],
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.8)),
              ),
              Text(p.length > 2 ? '${int.tryParse(p[2]) ?? ''}' : '',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, height: 1.3)),
            ]),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${r['bank'] ?? 'Card'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
              const SizedBox(height: 3),
              Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, runSpacing: 3, children: [
                Text('Bill', style: TextStyle(fontSize: 12, color: muted)),
                DateChip(dayMonth(r['last_bill']), ink: _brand, onCard: false, small: true),
                Text('· Due', style: TextStyle(fontSize: 12, color: muted)),
                DateChip(dayMonth(r['pay_by']), ink: _brand, onCard: false, small: true),
              ]),
            ]),
          ),
          const SizedBox(width: 6),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: col.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
              child: Text(inDays(left), style: TextStyle(color: col, fontSize: 12, fontWeight: FontWeight.w800)),
            ),
            const SizedBox(height: 6),
            OutlinedButton(
              key: ValueKey('cards-pay-${r['id']}'),
              onPressed: () => widget.onPay(_i(r['id'])),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                minimumSize: const Size(0, 36),
                foregroundColor: _brand,
              ),
              child: const Text('Mark paid', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
            ),
          ]),
        ]),
      ),
    );
  }
}
