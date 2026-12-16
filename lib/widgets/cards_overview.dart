/// The top of the Credit Cards screen (option A, approved 16 Dec 2026, the
/// same as the web app): two tiles, "Use today" (the card with the most
/// interest-free days for a purchase today) and "Pay next" (the unpaid bill
/// due soonest), then the "Your cards" heading for the cards below.
///
/// The per-card numbers are the rows of `/api/cards` (the server's
/// calendar-aware `money.card_cycle`); only which card wins today, and from
/// when another does, comes from `/api/cards/overview`'s `use_today`.
library;

import 'package:flutter/material.dart';

import 'card_face.dart';

typedef JsonLoader = Future<Map<String, dynamic>> Function();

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
    this.onBest,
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

  /// Told which card is best to spend on today, so the list can tag it.
  final ValueChanged<int?>? onBest;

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
      if (!mounted) return;
      setState(() => _d = d);
      widget.onBest?.call(bestId);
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
        padding: const EdgeInsets.fromLTRB(2, 12, 2, 8),
        child: Text(t.toUpperCase(),
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.1,
                color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );

  /// The id of the card to spend on today, for the BEST TODAY tag.
  int? get bestId => (_d?['use_today'] as Map?)?['id'] is num ? _i((_d!['use_today'] as Map)['id']) : null;

  Widget _tile({
    required Key key,
    required Color tint,
    required String label,
    required String title,
    required String line,
    VoidCallback? onTap,
  }) {
    final surface = Theme.of(context).colorScheme.surface;
    return Expanded(
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: Color.alphaBlend(tint.withValues(alpha: 0.09), surface),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: tint.withValues(alpha: 0.3)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(label.toUpperCase(),
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: tint)),
            const SizedBox(height: 2),
            Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
            const SizedBox(height: 1),
            Text(line,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: tint)),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    if (rows.isEmpty) return const SizedBox.shrink();
    final use = (_d?['use_today'] as Map?)?.cast<String, dynamic>();
    final win = use == null ? null : _row(use['id']);
    final then = use == null ? null : _row(use['then_id']);
    final due = rows.where((r) => r['paid'] != true && r['pay_by'] != null).toList()
      ..sort((a, b) => _i(a['days_left']).compareTo(_i(b['days_left'])));
    final next = due.isEmpty ? null : due.first;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 4),
      IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _tile(
            key: const ValueKey('cards-use-today'),
            tint: const Color(0xFF1D4ED8),
            label: 'Use today',
            title: win == null ? '—' : '${win['bank'] ?? 'Card'}',
            line: win == null ? 'Add a bill date' : '${_i(win['free_days'])} free days',
            onTap: win == null ? null : () => widget.onOpen(_i(win['id'])),
          ),
          const SizedBox(width: 10),
          _tile(
            key: const ValueKey('cards-pay-next'),
            tint: const Color(0xFFC2410C),
            label: 'Pay next',
            title: next == null ? 'Nothing due' : '${next['bank'] ?? 'Card'}',
            line: next == null
                ? 'Every bill is paid'
                : '${dayMonth(next['pay_by'])} · ${inDays(_i(next['days_left'])).toLowerCase()}',
            onTap: next == null ? null : () => widget.onOpen(_i(next['id'])),
          ),
        ]),
      ),
      if (win != null && then != null && use?['until'] != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 7, 2, 0),
          child: Text(
              '↻ From ${dayMonth(use!['until'])}, ${then['bank']} gives more (${_i(use['then_days'])} days).',
              style: TextStyle(fontSize: 12, color: muted)),
        ),
      _heading('Your cards'),
    ]);
  }
}
