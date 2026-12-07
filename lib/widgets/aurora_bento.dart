/// Everything under the aurora header on Home — canvas option L, picked
/// 7 Dec 2026 ("only the new dashboard, same information, nothing twice").
///
///   Photos       count + the five newest thumbnails
///   Coming up    the next thing due with Pay, then the two after it
///   Money        spent vs income, portfolio, what is owed
///   Drive        count + the three newest files
///   shortcuts    Expenses, Reminders, Notes, Vault, Habits
///   Your SafeNest  licence ticket + this computer (aurora_system.dart)
///
/// Everything above "Your SafeNest" is drawn from what HomeDash fetched; it
/// asks the server for nothing of its own.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../session.dart';
import '../thumb_cache.dart';
import 'aurora_system.dart';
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

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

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
    this.systemKey,
    this.showSystem = true,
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

  /// Lets Home's pull-to-refresh reload the licence and computer cards.
  final GlobalKey<AuroraSystemState>? systemKey;

  /// False in a preview or test with no server.
  final bool showSystem;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (may('gallery')) ...[
        _Head('Photos', action: 'Open', onAction: onOpenPhotos, accent: const Color(0xFF3B5BFD)),
        _PhotosCard(key: const ValueKey('bold-photos'), photos: photos, total: photoTotal, onTap: onOpenPhotos),
        const SizedBox(height: 20),
      ],
      _Head('Coming up',
          count: dues.isEmpty ? null : dues.length,
          action: 'All',
          onAction: () => onOpen?.call('reminders'),
          accent: const Color(0xFF0D9488)),
      _DueCard(dues: dues, loaded: loaded, onPay: onPay, onOpen: onOpen),
      const SizedBox(height: 20),
      _Head('Money · ${_months[DateTime.now().month - 1]}',
          action: 'Expenses', onAction: () => onOpen?.call('expenses'), accent: const Color(0xFF9333EA)),
      _MoneyCard(stats: stats, onOpen: onOpen),
      const SizedBox(height: 20),
      if (may('documents')) ...[
        _Head('Drive', action: 'Open', onAction: onOpenFiles, accent: const Color(0xFF059669)),
        _DriveCard(key: const ValueKey('bold-files'), docs: docs, total: docTotal, loaded: loaded, onTap: onOpenFiles),
        const SizedBox(height: 20),
      ],
      _Shortcuts(may: may, onOpen: onOpen, dueCount: dues.length),
      if (showSystem) ...[
        const SizedBox(height: 24),
        _Head('Your SafeNest', action: 'Settings', onAction: () => onOpen?.call('profile'), accent: const Color(0xFF4F46E5)),
        AuroraSystem(key: systemKey, onOpenSettings: () => onOpen?.call('profile')),
      ],
    ]);
  }
}

// ------------------------------------------------------------------ pieces

const _tTitle = TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w800);
const _tSub = TextStyle(color: Color(0xEEFFFFFF), fontSize: 11.5, fontWeight: FontWeight.w600);

/// A section heading: bold name, optional count badge, "Open ›" on the right.
class _Head extends StatelessWidget {
  const _Head(this.title, {this.count, this.action, this.onAction, this.accent = const Color(0xFF7C3AED)});
  final String title;
  final int? count;
  final String? action;
  final VoidCallback? onAction;

  /// The section's own colour: the bar beside the title and the action pill.
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 0, 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Container(
          width: 4,
          height: 18,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(2),
            gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [accent, Color.lerp(accent, Colors.white, .35)!]),
          ),
        ),
        const SizedBox(width: 8),
        // Expanded, not Flexible beside a Spacer: those two split the spare
        // width in half, which left the action floating mid-screen.
        Expanded(
          child: Row(children: [
            Flexible(
              child: Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 17.5,
                      height: 1.2,
                      letterSpacing: -.2,
                      fontWeight: FontWeight.w800,
                      color: dark ? Colors.white : const Color(0xFF1E1B4B))),
            ),
            if (count != null) ...[
              const SizedBox(width: 7),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                decoration: BoxDecoration(color: const Color(0xFFDB2777), borderRadius: BorderRadius.circular(99)),
                child: Text('$count', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
              ),
            ],
          ]),
        ),
        if (action != null)
          Material(
            color: accent.withValues(alpha: dark ? .28 : .1),
            borderRadius: BorderRadius.circular(99),
            child: InkWell(
              onTap: onAction,
              borderRadius: BorderRadius.circular(99),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                child: Text('$action ›',
                    maxLines: 1,
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: dark ? Colors.white : Color.lerp(accent, Colors.black, .15))),
              ),
            ),
          ),
      ]),
    );
  }
}

class _GradTile extends StatelessWidget {
  const _GradTile({super.key, required this.colours, required this.child, this.onTap, this.padding});
  final List<Color> colours;
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(24);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colours),
        boxShadow: [BoxShadow(color: colours.first.withValues(alpha: .26), blurRadius: 18, offset: const Offset(0, 8))],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: r,
          child: Padding(padding: padding ?? const EdgeInsets.all(13), child: child),
        ),
      ),
    );
  }
}

/// A white card inside a coloured one (the Coming-up list) or on the page.
BoxDecoration _paper(BuildContext context, {double radius = 18}) => BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(radius),
    );

// ------------------------------------------------------------------ photos

class _PhotosCard extends StatelessWidget {
  const _PhotosCard({super.key, required this.photos, required this.total, this.onTap});
  final List<Map<String, dynamic>> photos;
  final int? total;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    String base = '';
    try {
      base = context.read<Session>().baseUrl ?? '';
    } catch (_) {}
    final empty = ColoredBox(color: Colors.white.withValues(alpha: .18));
    Widget thumb(int i, int decode) {
      if (i >= photos.length) return empty;
      final p = photos[i];
      final raw = '${p['thumb_url'] ?? p['url'] ?? ''}';
      final edit = p['edit'] is Map ? Map<String, dynamic>.from(p['edit'] as Map) : null;
      return Image(
        image: ResizeImage(ThumbImage(thumbCacheKey(raw, edit: edit), absoluteMedia(raw, base)), width: decode),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => empty,
      );
    }

    final more = (total ?? 0) - 5;
    return _GradTile(
      colours: const [Color(0xFF3B5BFD), Color(0xFF06B6D4)],
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          // Count and label as ONE line that shrinks together, so a larger
          // phone text size cannot push them apart or off the card.
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text.rich(TextSpan(children: [
                TextSpan(
                    text: _count(total),
                    style: const TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.w800, height: 1.1)),
                const TextSpan(text: '  photos & videos', style: _tSub),
              ])),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: .22), borderRadius: BorderRadius.circular(99)),
            child: const Text('Latest', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
          ),
        ]),
        const SizedBox(height: 10),
        SizedBox(
          height: 150,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: photos.isEmpty
                ? Container(
                    color: Colors.white.withValues(alpha: .16),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(12),
                    child: const Text('Back up your phone and your photos appear here',
                        textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis, style: _tSub),
                  )
                : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(flex: 2, child: thumb(0, 420)),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Expanded(child: thumb(1, 220)),
                        const SizedBox(height: 4),
                        Expanded(child: thumb(3, 220)),
                      ]),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Expanded(child: thumb(2, 220)),
                        const SizedBox(height: 4),
                        Expanded(
                          child: Stack(fit: StackFit.expand, children: [
                            thumb(4, 220),
                            if (more > 0)
                              ColoredBox(
                                color: const Color(0x660F172A),
                                child: Center(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Padding(
                                      padding: const EdgeInsets.all(4),
                                      child: Text('+${_count(more)}',
                                          style: const TextStyle(
                                              color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800)),
                                    ),
                                  ),
                                ),
                              ),
                          ]),
                        ),
                      ]),
                    ),
                  ]),
          ),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ coming up

class _DueCard extends StatelessWidget {
  const _DueCard({required this.dues, required this.loaded, required this.onPay, this.onOpen});
  final List<Map<String, dynamic>> dues;
  final bool loaded;
  final Future<void> Function(Map<String, dynamic>) onPay;
  final void Function(String key)? onOpen;

  @override
  Widget build(BuildContext context) {
    if (!loaded) {
      return Container(
        height: 72,
        decoration: BoxDecoration(color: const Color(0x1A7C3AED), borderRadius: BorderRadius.circular(24)),
      );
    }
    if (dues.isEmpty) {
      return _GradTile(
        colours: const [Color(0xFF10B981), Color(0xFF14B8A6)],
        onTap: () => onOpen?.call('reminders'),
        child: const Row(children: [
          Icon(Icons.check_circle_rounded, color: Colors.white, size: 28),
          SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('All clear', style: _tTitle),
              Text('Bills paid, tasks done. Nothing due.', maxLines: 1, overflow: TextOverflow.ellipsis, style: _tSub),
            ]),
          ),
        ]),
      );
    }
    final d = dues.first;
    final days = (_num(d['days']) ?? 0).toInt();
    final amount = _num(d['amount']);
    final late = days < 0;
    final rest = dues.skip(1).take(2).toList();
    return _GradTile(
      key: const ValueKey('aurora-due'),
      colours: late ? const [Color(0xFFDC2626), Color(0xFFF43F5E)] : const [Color(0xFFF43F5E), Color(0xFFFB923C)],
      padding: const EdgeInsets.all(6),
      onTap: () => onOpen?.call('${d['module'] ?? 'reminders'}'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
          child: Row(children: [
            Container(
              width: 48,
              height: 48,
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
                  Text(days == 1 ? 'DAY' : 'DAYS',
                      style: const TextStyle(color: Color(0xFFE11D48), fontSize: 8.5, fontWeight: FontWeight.w800)),
              ]),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  '${d['title'] ?? ''}${amount != null && amount > 0 ? ' · ${auroraMoney(amount)}' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 2),
                Text(dueWhen(days), maxLines: 1, style: _tSub),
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
        ),
        if (rest.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            decoration: _paper(context),
            child: Column(children: [
              for (var i = 0; i < rest.length; i++)
                _DueRow(
                  d: rest[i],
                  last: i == rest.length - 1,
                  dot: i == 0 ? const Color(0xFFFB923C) : const Color(0xFFA78BFA),
                  onPay: () => onPay(rest[i]),
                  onOpen: () => onOpen?.call('${rest[i]['module'] ?? 'reminders'}'),
                ),
            ]),
          ),
      ]),
    );
  }
}

class _DueRow extends StatelessWidget {
  const _DueRow({required this.d, required this.last, required this.dot, required this.onPay, required this.onOpen});
  final Map<String, dynamic> d;
  final bool last;
  final Color dot;
  final VoidCallback onPay;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final days = (_num(d['days']) ?? 0).toInt();
    final amount = _num(d['amount']);
    return InkWell(
      onTap: onOpen,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: last ? null : Border(bottom: BorderSide(color: theme.dividerColor.withValues(alpha: .25))),
        ),
        child: Row(children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          const SizedBox(width: 10),
          Expanded(
            child: Text('${d['title'] ?? ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(width: 8),
          Text(
            '${dueWhen(days)}${amount != null && amount > 0 ? ' · ${auroraMoney(amount)}' : ''}',
            style: TextStyle(
                fontSize: 12,
                color: days < 0 ? const Color(0xFFDC2626) : theme.hintColor,
                fontWeight: days < 0 ? FontWeight.w700 : FontWeight.w500),
          ),
          if (d['payable'] == true) ...[
            const SizedBox(width: 6),
            InkWell(
              onTap: onPay,
              borderRadius: BorderRadius.circular(8),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text('Pay',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFFE11D48))),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

// ------------------------------------------------------------------ money

class _MoneyCard extends StatelessWidget {
  const _MoneyCard({required this.stats, this.onOpen});
  final Map<String, dynamic>? stats;
  final void Function(String key)? onOpen;

  @override
  Widget build(BuildContext context) {
    final s = stats ?? const <String, dynamic>{};
    String v(String k) => stats == null ? '—' : auroraMoney(s[k]);
    final spend = _num(s['monthSpend']) ?? 0;
    final income = _num(s['monthIncome']) ?? 0;
    final delta = _num(s['investDelta']) ?? 0;
    final share = income > 0 ? (spend / income).clamp(0, 1).toDouble() : null;

    Widget big(String label, String value, double size, CrossAxisAlignment a) => Column(
          crossAxisAlignment: a,
          children: [
            Text(label, style: _tSub),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(value,
                  style: TextStyle(color: Colors.white, fontSize: size, fontWeight: FontWeight.w800, height: 1.15)),
            ),
          ],
        );

    Widget mini(String label, String value, String key, {String? note}) => Expanded(
          child: Material(
            color: Colors.white.withValues(alpha: .16),
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              onTap: () => onOpen?.call(key),
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label, style: _tSub),
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text.rich(TextSpan(children: [
                      TextSpan(
                          text: value,
                          style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
                      if (note != null)
                        TextSpan(
                            text: '  $note',
                            style: TextStyle(
                                color: delta >= 0 ? const Color(0xFFBBF7D0) : const Color(0xFFFECACA),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800)),
                    ])),
                  ),
                ]),
              ),
            ),
          ),
        );

    return _GradTile(
      key: const ValueKey('aurora-money'),
      colours: const [Color(0xFF7C3AED), Color(0xFFC026D3)],
      onTap: () => onOpen?.call('expenses'),
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: big('Spent', v('monthSpend'), 27, CrossAxisAlignment.start)),
          const SizedBox(width: 12),
          Expanded(
              child: Align(
                  alignment: Alignment.centerRight,
                  child: big('Income', v('monthIncome'), 18, CrossAxisAlignment.end))),
        ]),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: share ?? 0,
            minHeight: 8,
            backgroundColor: Colors.white.withValues(alpha: .25),
            color: const Color(0xFFFDE68A),
          ),
        ),
        const SizedBox(height: 5),
        Text(
          stats == null
              ? 'Loading this month…'
              : share == null
                  ? 'Add income to see how much of it is spent'
                  : '${(share * 100).round()}% of income spent',
          style: _tSub,
        ),
        const SizedBox(height: 12),
        Row(children: [
          mini('Portfolio', v('investValue'), 'investments',
              note: stats == null || delta == 0 ? null : '${delta > 0 ? '▲' : '▼'} ${delta.abs().toStringAsFixed(1)}%'),
          const SizedBox(width: 8),
          mini('You owe', v('outstanding'), 'loans'),
        ]),
      ]),
    );
  }
}

// ------------------------------------------------------------------ drive

class _DriveCard extends StatelessWidget {
  const _DriveCard({super.key, required this.docs, required this.total, required this.loaded, this.onTap});
  final List<Map<String, dynamic>> docs;
  final int? total;
  final bool loaded;
  final VoidCallback? onTap;

  static (String, Color, Color) _badge(Map<String, dynamic> d) {
    var ext = '${d['ext'] ?? ''}'.replaceAll('.', '').toUpperCase();
    if (ext.isEmpty) ext = 'FILE';
    if (ext.length > 4) ext = ext.substring(0, 4);
    if (d['is_pdf'] == true) return (ext, const Color(0xFFFEE2E2), const Color(0xFFDC2626));
    if (d['is_sheet'] == true) return (ext, const Color(0xFFDCFCE7), const Color(0xFF16A34A));
    if (d['is_image'] == true) return (ext, const Color(0xFFEDE9FE), const Color(0xFF7C3AED));
    if (ext == 'DOC' || ext == 'DOCX') return (ext, const Color(0xFFDBEAFE), const Color(0xFF2563EB));
    return (ext, const Color(0xFFF1F5F9), const Color(0xFF475569));
  }

  static String _when(Object? raw) {
    final t = DateTime.tryParse('${raw ?? ''}');
    if (t == null) return '';
    final now = DateTime.now();
    final day = DateTime(t.year, t.month, t.day);
    final diff = DateTime(now.year, now.month, now.day).difference(day).inDays;
    if (diff <= 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return '${t.day} ${_months[t.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shown = docs.take(3).toList();
    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      child: InkWell(
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: const BoxDecoration(
              gradient: LinearGradient(colors: [Color(0xFF059669), Color(0xFF84CC16)]),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text.rich(TextSpan(children: [
                    TextSpan(
                        text: _count(total),
                        style: const TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w800)),
                    const TextSpan(text: '  documents & IDs', style: _tSub),
                  ])),
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.folder_rounded, color: Colors.white, size: 20),
            ]),
          ),
          if (!loaded)
            const SizedBox(height: 60)
          else if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text('Scan or upload IDs, policies and statements.',
                  style: TextStyle(fontSize: 13, color: theme.hintColor)),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              child: Column(children: [
                for (var i = 0; i < shown.length; i++)
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    decoration: BoxDecoration(
                      border: i == shown.length - 1
                          ? null
                          : Border(bottom: BorderSide(color: theme.dividerColor.withValues(alpha: .25))),
                    ),
                    child: Builder(builder: (_) {
                      final d = shown[i];
                      final (label, bg, fg) = _badge(d);
                      final when = _when(d['updated_at'] ?? d['created_at'] ?? d['uploaded_at']);
                      return Row(children: [
                        Container(
                          width: 34,
                          height: 34,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
                          child: Text(label, style: TextStyle(color: fg, fontSize: 9.5, fontWeight: FontWeight.w800)),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text('${d['title'] ?? d['filename'] ?? ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                        ),
                        if (when.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Text(when, style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                        ],
                      ]);
                    }),
                  ),
              ]),
            ),
        ]),
      ),
    );
  }
}

// ------------------------------------------------------------------ shortcuts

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
      decoration: _paper(context, radius: 22).copyWith(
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
                  // Shrinks to fit rather than cutting "Reminders" to "Remind…"
                  // when the phone's text size is turned up.
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(m.$2, maxLines: 1, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}
