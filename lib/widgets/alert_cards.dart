/// Bills and reminders that need doing, as action cards (design "2A",
/// 22 Dec 2026) — the same list the web's Notifications page and bell show,
/// from /api/alerts, which works it out fresh from the cards and reminders
/// themselves. So a bill paid a minute ago is simply gone, rather than
/// lingering as an old notification that says it is due.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../session.dart';
import 'cards_overview.dart' show inr;

/// How each state is drawn; the same four colours as the web and the email
/// (backend app/alerts.py TONES).
const _tones = <String, Color>{
  'late': Color(0xFFDC2626),
  'today': Color(0xFFD97706),
  'soon': Color(0xFF2563EB),
  'remind': Color(0xFF7C3AED),
};

Color alertTone(String tone) => _tones[tone] ?? _tones['soon']!;

class AlertsSection extends StatefulWidget {
  const AlertsSection({super.key, this.initial});

  /// For tests: lay the section out without a server.
  final Map<String, dynamic>? initial;

  @override
  State<AlertsSection> createState() => AlertsSectionState();
}

class AlertsSectionState extends State<AlertsSection> {
  Map<String, dynamic>? _d;
  String _busy = '';

  @override
  void initState() {
    super.initState();
    if (widget.initial != null) {
      _d = widget.initial;
    } else {
      reload();
    }
  }

  /// Called by the screen's pull-to-refresh as well.
  Future<void> reload() async {
    try {
      final d = await context.read<Session>().api.get('/api/alerts');
      if (mounted && d is Map) {
        setState(() => _d = Map<String, dynamic>.from(d));
      }
    } on ApiError {
      // An older server has no /api/alerts: show nothing rather than an error
      // above an inbox that loaded fine.
      if (mounted) setState(() => _d = null);
    }
  }

  Future<void> _act(Map a, String what) async {
    final key = '${a['type']}${a['id']}';
    final messenger = ScaffoldMessenger.of(context);
    final api = context.read<Session>().api;
    setState(() => _busy = key);
    try {
      if (what == 'paid') {
        await api.post('/api/cards/${a['id']}/pay', <String, dynamic>{});
      } else if (what == 'done') {
        await api.post('/api/reminders/${a['id']}/toggle');
      } else {
        await api.post('/api/reminders/${a['id']}/snooze', {'minutes': 60});
      }
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            what == 'paid'
                ? '${a['title']} marked paid'
                : what == 'done'
                ? 'Marked done'
                : 'Snoozed for an hour',
          ),
        ),
      );
      await reload();
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = '');
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    if (d == null) return const SizedBox.shrink();
    final needs = [for (final e in (d['needs'] as List? ?? const [])) e as Map];
    final upcoming = [
      for (final e in (d['upcoming'] as List? ?? const [])) e as Map,
    ];
    if (needs.isEmpty && upcoming.isEmpty) return const SizedBox.shrink();
    final week = (d['week_total'] as num?) ?? 0;
    final late = (d['late'] as num?)?.toInt() ?? 0;
    final due = (d['due'] as num?)?.toInt() ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (week > 0 || late > 0 || due > 0) ...[
          _Summary(week: week, late: late, due: due),
          const SizedBox(height: 12),
        ],
        if (needs.isNotEmpty) ...[
          const _Heading('Needs action'),
          for (final a in needs)
            AlertCard(
              a: a,
              busy: _busy == '${a['type']}${a['id']}',
              onAct: _act,
            ),
        ],
        if (upcoming.isNotEmpty) ...[
          const _Heading('Coming up'),
          for (final a in upcoming)
            AlertCard(
              a: a,
              busy: _busy == '${a['type']}${a['id']}',
              onAct: _act,
            ),
        ],
        const _Heading('Earlier'),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 6, 4, 8),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class _Summary extends StatelessWidget {
  const _Summary({required this.week, required this.late, required this.due});
  final num week;
  final int late, due;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget pill(String s, Color c) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        s,
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c),
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'To pay this week',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  week > 0 ? inr(week) : '—',
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          if (late > 0) pill('$late late', alertTone('late')),
          if (late > 0 && due > 0) const SizedBox(width: 6),
          if (due > 0) pill('$due due', alertTone('today')),
        ],
      ),
    );
  }
}

/// One alert: tinted icon tile, title and detail, a status chip, and the
/// buttons that settle it. A bill weeks away gets no buttons — nothing to do
/// about it yet.
class AlertCard extends StatelessWidget {
  const AlertCard({
    super.key,
    required this.a,
    required this.busy,
    required this.onAct,
  });
  final Map a;
  final bool busy;
  final void Function(Map a, String what) onAct;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tone = '${a['tone'] ?? 'soon'}';
    final c = alertTone(tone);
    final isCard = a['type'] == 'card';
    final urgent = tone != 'soon';

    Widget btn(String label, String what, {bool main = false}) => SizedBox(
      height: 36,
      child: main
          ? FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: c,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                textStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: busy ? null : () => onAct(a, what),
              child: Text(busy ? 'Saving…' : label),
            )
          : OutlinedButton(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                textStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: busy ? null : () => onAct(a, what),
              child: Text(label),
            ),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: c.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    isCard
                        ? Icons.credit_card_outlined
                        : Icons.notifications_active_outlined,
                    size: 19,
                    color: c,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${a['title'] ?? ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${a['body'] ?? ''}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: c.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '${a['status'] ?? ''}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: c,
                    ),
                  ),
                ),
              ],
            ),
            if (urgent) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(left: 49),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (isCard)
                      btn('Mark paid', 'paid', main: true)
                    else ...[
                      btn('Done', 'done', main: true),
                      if (a['can_snooze'] == true) btn('Snooze 1 h', 'snooze'),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
