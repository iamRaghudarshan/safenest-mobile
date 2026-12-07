/// The one line a list shows when it came from this phone instead of the
/// computer -- with the reason, and something to tap.
///
/// It used to read "From this phone · last checked (a date)" and nothing else.
/// On one iPhone that date was two months old: the list had not reached the
/// computer since October, and the notice gave no reason (a switch left on?
/// the computer refusing?) and no way to try again. So it now says which of
/// the three it is, how old the copy is in words, and offers the fix.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../dates.dart';
import '../theme.dart';
import 'mode.dart';
import 'records.dart';

/// "just now", "12 min ago", "3 h ago", "2 days ago", else the date.
String cacheAge(DateTime asOf, DateTime now) {
  final d = now.difference(asOf);
  if (d.isNegative || d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  if (d.inDays < 7) return d.inDays == 1 ? 'yesterday' : '${d.inDays} days ago';
  return 'on ${fmtDate(asOf)}';
}

/// What the notice says, kept pure so a test can pin each case.
String offlineNoticeText(CacheReason? why, DateTime? asOf, DateTime now, {String? detail}) {
  final age = asOf == null ? 'never fetched from your computer' : 'last updated ${cacheAge(asOf, now)}';
  switch (why) {
    case CacheReason.offlineMode:
      return 'Working offline is on · $age';
    case CacheReason.serverError:
      final d = (detail ?? '').trim();
      return 'Your computer answered with an error${d.isEmpty ? '' : ' ($d)'} · $age';
    case CacheReason.unreachable:
    case null:
      return 'Can\'t reach your computer · $age';
  }
}

class OfflineNotice extends StatelessWidget {
  const OfflineNotice({
    super.key,
    required this.why,
    required this.asOf,
    required this.onRetry,
    this.detail,
    this.padding = const EdgeInsets.fromLTRB(14, 0, 14, 8),
  });

  final CacheReason? why;
  final DateTime? asOf;
  final String? detail;
  final Future<void> Function() onRetry;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final offline = why == CacheReason.offlineMode;
    return Padding(
      padding: padding,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
        decoration: BoxDecoration(
          color: kWarn.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: kWarn.withValues(alpha: 0.25)),
        ),
        child: Row(children: [
          Icon(offline ? Icons.airplanemode_active_rounded : Icons.cloud_off_rounded, size: 16, color: kWarn),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              offlineNoticeText(why, asOf, DateTime.now(), detail: detail),
              key: const ValueKey('offline-notice'),
              style: TextStyle(fontSize: 12, height: 1.25, color: theme.colorScheme.onSurface),
            ),
          ),
          TextButton(
            key: const ValueKey('offline-notice-action'),
            style: TextButton.styleFrom(
              foregroundColor: kWarn,
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
            onPressed: () async {
              final mode = context.read<OfflineMode>();
              // Retry must really try: forget the 45-second "away" memory, or
              // the tap is answered from the phone again without a request.
              mode.markReachable();
              if (offline) await mode.set(false);
              await onRetry();
            },
            child: Text(offline ? 'Go online' : 'Retry'),
          ),
        ]),
      ),
    );
  }
}
