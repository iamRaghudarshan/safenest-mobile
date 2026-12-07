/// The colour bento under the aurora header on Home (canvas option K/K2,
/// picked 7 Dec 2026): Photos tall with the newest thumbnails, Drive, money
/// this month, the next thing due with Pay, and a card of module shortcuts.
///
/// Everything here is drawn from what HomeDash already fetched; it asks the
/// server for nothing of its own.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../session.dart';
import '../thumb_cache.dart';
import 'photo_tile.dart' show absoluteMedia;

num? _num(Object? v) => v is num ? v : num.tryParse('${v ?? ''}');

String _count(int? v) {
  if (v == null) return '—';
  final s = v.toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// ₹ in the Indian way, compact: ₹850, ₹38.4K, ₹1.20L, ₹2.5Cr.
String auroraMoney(Object? raw) {
  final n = (_num(raw) ?? 0).toDouble();
  final a = n.abs();
  final sign = n < 0 ? '−' : '';
  if (a >= 1e7) return '$sign₹${(a / 1e7).toStringAsFixed(2)}Cr';
  if (a >= 1e5) return '$sign₹${(a / 1e5).toStringAsFixed(2)}L';
  if (a >= 1e3) return '$sign₹${(a / 1e3).toStringAsFixed(1)}K';
  return '$sign₹${a.round()}';
}

/// "Today", "Tomorrow", "In 3 days", "2 days late".
String dueWhen(int days) {
  if (days < 0) return days == -1 ? '1 day late' : '${-days} days late';
  if (days == 0) return 'Today';
  if (days == 1) return 'Tomorrow';
  return 'In $days days';
}

class AuroraBento extends StatelessWidget {
  const AuroraBento({
    super.key,
    required this.photos,
    required this.photoTotal,
    required this.docs,
    required this.docTotal,
    required this.stats,
    required this.dues,
    required this.loaded,
    required this.may,
    required this.onPay,
    this.onOpen,
    this.onOpenPhotos,
    this.onOpenFiles,
  });

  final List<Map<String, dynamic>> photos;
  final int? photoTotal;
  final List<Map<String, dynamic>> docs;
  final int? docTotal;
  final Map<String, dynamic>? stats;
  final List<Map<String, dynamic>> dues;
  final bool loaded;
  final bool Function(String key) may;
  final Future<void> Function(Map<String, dynamic> due) onPay;
  final void Function(String key)? onOpen;
  final VoidCallback? onOpenPhotos;
  final VoidCallback? onOpenFiles;

  @override
  Widget build(BuildContext context) {
    final s = stats ?? const <String, dynamic>{};
    final spend = _num(s['monthSpend']) ?? 0;
    final income = _num(s['monthIncome']) ?? 0;
    final newest = docs.isEmpty ? null : '${docs.first['title'] ?? ''}'.trim();

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: 232,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: _PhotosTile(
              key: const ValueKey('bold-photos'),
              photos: photos,
              total: photoTotal,
              onTap: onOpenPhotos,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                height: 74,
                child: _GradTile(
                  key: const ValueKey('bold-files'),
                  colours: const [Color(0xFF059669), Color(0xFF84CC16)],
                  onTap: onOpenFiles,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(children: [
                        const Icon(Icons.folder_rounded, color: Colors.white, size: 17),
                        const SizedBox(width: 6),
                        const Expanded(child: Text('Drive', maxLines: 1, overflow: TextOverflow.clip, style: _tTitle)),
                        Text(_count(docTotal), maxLines: 1, style: _tTitle),
                      ]),
                      const SizedBox(height: 3),
                      Text(
                        newest == null || newest.isEmpty ? 'Documents and IDs' : 'New: $newest',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _tSub,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: _GradTile(
                  colours: const [Color(0xFF8B5CF6), Color(0xFFC026D3)],
                  onTap: () => onOpen?.call('expenses'),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Spent this month', maxLines: 1, overflow: TextOverflow.ellipsis, style: _tSub),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(stats == null ? '—' : auroraMoney(spend),
                          style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800, height: 1.1)),
                    ),
                    const Spacer(),
                    if (stats != null && income > 0) ...[
                      Text('Income ${auroraMoney(income)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: _tSub),
                      const SizedBox(height: 5),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: (spend / income).clamp(0, 1).toDouble(),
                          minHeight: 7,
                          backgroundColor: Colors.white.withValues(alpha: .25),
                          color: const Color(0xFFFDE68A),
                        ),
                      ),
                    ] else
                      const Text('Tap to add an expense', maxLines: 2, overflow: TextOverflow.ellipsis, style: _tSub),
                  ]),
                ),
              ),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 10),
      _DueStrip(dues: dues, loaded: loaded, onPay: onPay, onOpen: onOpen),
      const SizedBox(height: 12),
      _Shortcuts(may: may, onOpen: onOpen, dueCount: dues.length),
    ]);
  }
}

const _tTitle = TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w800);
final _tSubColour = Colors.white.withValues(alpha: .93);
const _tSub = TextStyle(color: Color(0xEEFFFFFF), fontSize: 11.5, fontWeight: FontWeight.w600);

class _GradTile extends StatelessWidget {
  const _GradTile({super.key, required this.colours, required this.child, this.onTap});
  final List<Color> colours;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(22);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colours),
        boxShadow: [BoxShadow(color: colours.first.withValues(alpha: .28), blurRadius: 16, offset: const Offset(0, 7))],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: r,
          child: Padding(padding: const EdgeInsets.fromLTRB(13, 11, 13, 12), child: child),
        ),
      ),
    );
  }
}

class _PhotosTile extends StatelessWidget {
  const _PhotosTile({super.key, required this.photos, required this.total, this.onTap});
  final List<Map<String, dynamic>> photos;
  final int? total;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    String base = '';
    try {
      base = context.read<Session>().baseUrl ?? '';
    } catch (_) {}
    Widget thumb(int i, int decode) {
      if (i >= photos.length) return ColoredBox(color: Colors.white.withValues(alpha: .18));
      final p = photos[i];
      final raw = '${p['thumb_url'] ?? p['url'] ?? ''}';
      final edit = p['edit'] is Map ? Map<String, dynamic>.from(p['edit'] as Map) : null;
      return Image(
        image: ResizeImage(ThumbImage(thumbCacheKey(raw, edit: edit), absoluteMedia(raw, base)), width: decode),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => ColoredBox(color: Colors.white.withValues(alpha: .18)),
      );
    }

    return _GradTile(
      colours: const [Color(0xFF3B5BFD), Color(0xFF06B6D4)],
      onTap: onTap,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Row(children: [
          Icon(Icons.photo_library_rounded, color: Colors.white, size: 17),
          SizedBox(width: 6),
          Text('Photos', style: _tTitle),
        ]),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(_count(total),
              maxLines: 1,
              style: const TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w800, height: 1.15)),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: photos.isEmpty
                ? Container(
                    color: Colors.white.withValues(alpha: .16),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(8),
                    child: const Text('Back up your phone and your photos appear here',
                        textAlign: TextAlign.center,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: _tSub),
                  )
                : Stack(fit: StackFit.expand, children: [
                    Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Expanded(flex: 3, child: thumb(0, 360)),
                      const SizedBox(width: 3),
                      Expanded(
                        flex: 2,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Expanded(child: thumb(1, 200)),
                          const SizedBox(height: 3),
                          Expanded(child: thumb(2, 200)),
                        ]),
                      ),
                    ]),
                    Positioned(
                      left: 6,
                      bottom: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0x8C0F172A),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: const Text('Latest',
                            style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
                      ),
                    ),
                  ]),
          ),
        ),
      ]),
    );
  }
}

class _DueStrip extends StatelessWidget {
  const _DueStrip({required this.dues, required this.loaded, required this.onPay, this.onOpen});
  final List<Map<String, dynamic>> dues;
  final bool loaded;
  final Future<void> Function(Map<String, dynamic>) onPay;
  final void Function(String key)? onOpen;

  @override
  Widget build(BuildContext context) {
    if (!loaded) {
      return Container(
        height: 68,
        decoration: BoxDecoration(color: const Color(0xFFEDE9FE), borderRadius: BorderRadius.circular(22)),
      );
    }
    if (dues.isEmpty) {
      return SizedBox(
        height: 64,
        child: _GradTile(
          colours: const [Color(0xFF10B981), Color(0xFF14B8A6)],
          onTap: () => onOpen?.call('reminders'),
          child: const Row(children: [
            Icon(Icons.check_circle_rounded, color: Colors.white, size: 26),
            SizedBox(width: 10),
            Expanded(
              child: Text('All clear — nothing due this week',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: _tTitle),
            ),
          ]),
        ),
      );
    }
    final d = dues.first;
    final days = (_num(d['days']) ?? 0).toInt();
    final amount = _num(d['amount']);
    final late = days < 0;
    return _GradTile(
      key: const ValueKey('aurora-due'),
      colours: late
          ? const [Color(0xFFDC2626), Color(0xFFF43F5E)]
          : const [Color(0xFFF43F5E), Color(0xFFFB923C)],
      onTap: () => onOpen?.call('${d['module'] ?? 'reminders'}'),
      child: Row(children: [
        Container(
          width: 46,
          height: 46,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(15)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(late ? '!' : (days == 0 ? 'NOW' : '$days'),
                style: TextStyle(
                    color: const Color(0xFFE11D48),
                    fontSize: days == 0 && !late ? 12 : 17,
                    fontWeight: FontWeight.w800,
                    height: 1)),
            if (!late && days > 0)
              const Text('DAYS', style: TextStyle(color: Color(0xFFE11D48), fontSize: 8.5, fontWeight: FontWeight.w800)),
          ]),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              '${d['title'] ?? ''}${amount != null && amount > 0 ? ' · ${auroraMoney(amount)}' : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 3),
            Text(
              dues.length > 1 ? '${dueWhen(days)} · 1 of ${dues.length} coming up' : dueWhen(days),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _tSubColour, fontSize: 11.5, fontWeight: FontWeight.w600),
            ),
          ]),
        ),
        if (d['payable'] == true)
          FilledButton(
            onPressed: () => onPay(d),
            style: FilledButton.styleFrom(
              minimumSize: const Size(60, 38),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              backgroundColor: Colors.white,
              foregroundColor: const Color(0xFFE11D48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('Pay', style: TextStyle(fontWeight: FontWeight.w800)),
          )
        else
          const Icon(Icons.chevron_right_rounded, color: Colors.white),
      ]),
    );
  }
}

class _Shortcuts extends StatelessWidget {
  const _Shortcuts({required this.may, required this.dueCount, this.onOpen});
  final bool Function(String) may;
  final int dueCount;
  final void Function(String key)? onOpen;

  static const _all = <(String, String, IconData, Color, Color)>[
    ('expenses', 'Expenses', Icons.currency_rupee_rounded, Color(0xFFFFEDD5), Color(0xFFEA580C)),
    ('reminders', 'Reminders', Icons.notifications_none_rounded, Color(0xFFFCE7F3), Color(0xFFDB2777)),
    ('notes', 'Notes', Icons.sticky_note_2_outlined, Color(0xFFFEF9C3), Color(0xFFCA8A04)),
    ('vault', 'Vault', Icons.lock_outline_rounded, Color(0xFFEDE9FE), Color(0xFF7C3AED)),
    ('habits', 'Habits', Icons.check_rounded, Color(0xFFDCFCE7), Color(0xFF16A34A)),
  ];

  @override
  Widget build(BuildContext context) {
    final items = [for (final m in _all) if (may(m.$1)) m];
    if (items.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Container(
      key: const ValueKey('aurora-shortcuts'),
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [BoxShadow(color: Color(0x0F4C1D95), blurRadius: 14, offset: Offset(0, 4))],
      ),
      child: Row(children: [
        for (final m in items)
          Expanded(
            child: InkWell(
              onTap: () => onOpen?.call(m.$1),
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Stack(clipBehavior: Clip.none, children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(color: m.$4, borderRadius: BorderRadius.circular(14)),
                      child: Icon(m.$3, color: m.$5, size: 21),
                    ),
                    if (m.$1 == 'reminders' && dueCount > 0)
                      Positioned(
                        top: -4,
                        right: -4,
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 18),
                          height: 18,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: const Color(0xFFDB2777),
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: theme.colorScheme.surface, width: 2),
                          ),
                          child: Text(dueCount > 9 ? '9+' : '$dueCount',
                              style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w800)),
                        ),
                      ),
                  ]),
                  const SizedBox(height: 5),
                  Text(m.$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}
