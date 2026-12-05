/// The pieces of the Bold+ Photos page (screens/photos_home.dart): the round
/// header buttons, the Photos | Collections switch on the blue header, the
/// always-visible backup card and the Memories row.
library;

import 'package:flutter/material.dart';

import '../backup.dart';
import '../theme.dart';

/// The running backup, as the canvas's Uploading screen draws it: a big white
/// ring with the percentage, the count beside it, and three figures under.
/// Sits inside the backup screen's coloured panel, so it is white on colour.
class BoldBackupRing extends StatelessWidget {
  const BoldBackupRing({super.key, required this.p});

  final BackupProgress p;

  @override
  Widget build(BuildContext context) {
    final left = (p.total - p.handled).clamp(0, 1 << 30);
    Widget figure(String value, String label) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(13),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w800,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 11),
            ),
          ],
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            SizedBox(
              width: 112,
              height: 112,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  SizedBox.expand(
                    child: CircularProgressIndicator(
                      key: const ValueKey('bold-backup-ring'),
                      value: p.fraction,
                      strokeWidth: 11,
                      strokeCap: StrokeCap.round,
                      backgroundColor: Colors.white.withValues(alpha: 0.22),
                      valueColor: const AlwaysStoppedAnimation(Colors.white),
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${(p.fraction * 100).round()}%',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 26,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const Text(
                        'sent',
                        style: TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${p.handled} of ${p.total}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w900,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$left left',
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'Your computer is receiving them',
                    style: TextStyle(color: Colors.white, fontSize: 12.5),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            figure('${p.done}', 'Sent'),
            const SizedBox(width: 8),
            figure('${p.skipped}', 'Already there'),
            const SizedBox(width: 8),
            figure('${p.failed}', 'Could not send'),
          ],
        ),
      ],
    );
  }
}

/// A round, translucent button on the Bold+ photo header.
class PhotoHeaderButton extends StatelessWidget {
  const PhotoHeaderButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.badge = 0,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  /// A count in a white dot on the corner — how many filters are on, so a
  /// filtered grid never looks like a library that has lost photos.
  final int badge;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 6),
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        Material(
          color: Colors.white.withValues(alpha: 0.18),
          shape: const CircleBorder(),
          child: IconButton(
            tooltip: tooltip,
            color: Colors.white,
            icon: Icon(icon),
            onPressed: onTap,
          ),
        ),
        if (badge > 0)
          Positioned(
            right: -2,
            top: -2,
            child: IgnorePointer(
              child: Container(
                width: 18,
                height: 18,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '$badge',
                  style: TextStyle(
                    color: kModuleColours['gallery'],
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// Photos | Collections, white on the blue header: the selected segment is a
/// white pill with blue text, as on the canvas.
class PhotoHeaderSegments extends StatelessWidget {
  const PhotoHeaderSegments({
    super.key,
    required this.labels,
    required this.index,
    required this.colour,
    required this.onChanged,
  });

  final List<String> labels;
  final int index;
  final Color colour;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(15),
    ),
    child: Row(
      children: [
        for (var i = 0; i < labels.length; i++)
          Expanded(
            child: Semantics(
              selected: i == index,
              button: true,
              child: GestureDetector(
                onTap: () => onChanged(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: i == index ? Colors.white : Colors.transparent,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Text(
                    labels[i],
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: i == index
                          ? FontWeight.w800
                          : FontWeight.w600,
                      color: i == index ? colour : Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// What the backup card says, from the backup's progress. Pure, so the
/// wording has a test.
({String title, String sub}) backupCardText(
  BackupProgress p,
  DateTime? lastRun, {
  DateTime? now,
}) {
  final running =
      p.state == BackupState.running || p.state == BackupState.scanning;
  final seen = p.done + p.skipped;
  final left = (p.total - seen).clamp(0, 1 << 30);
  if (running) {
    return p.total > 0
        ? (title: 'Backing up · $left left', sub: '$seen of ${p.total} sent')
        : (title: 'Getting ready…', sub: 'Looking for new photos');
  }
  if (p.state == BackupState.failed) {
    return (title: 'Backup needs attention', sub: 'Tap to see why');
  }
  if (p.state == BackupState.paused) {
    return (title: 'Backup paused', sub: 'Tap to carry on');
  }
  if (lastRun == null) {
    return (
      title: 'Back up this phone',
      sub: 'Copy every photo to your own computer',
    );
  }
  return (
    title: 'Backed up',
    sub: 'This phone · last run ${_ago(lastRun, now ?? DateTime.now())}',
  );
}

String _ago(DateTime then, DateTime now) {
  final d = now.difference(then);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  if (d.inDays == 1) return 'yesterday';
  return '${d.inDays} days ago';
}

/// The backup card, always on the Photos page in Bold+. Backing up is what
/// SafeNest is for, so "is it done?" is answered without a tap.
class BoldBackupCard extends StatelessWidget {
  const BoldBackupCard({
    super.key,
    required this.progress,
    required this.lastRun,
    required this.colour,
    required this.onTap,
  });

  final BackupProgress progress;
  final DateTime? lastRun;
  final Color colour;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = progress;
    final running =
        p.state == BackupState.running || p.state == BackupState.scanning;
    final failed = p.state == BackupState.failed;
    final seen = p.done + p.skipped;
    final text = backupCardText(p, lastRun);
    final accent = failed ? kDanger : colour;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Material(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          key: const ValueKey('bold-backup-card'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        gradient: boldFill(accent),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        running
                            ? Icons.cloud_sync_outlined
                            : failed
                            ? Icons.cloud_off_outlined
                            : lastRun == null
                            ? Icons.cloud_upload_outlined
                            : Icons.cloud_done_outlined,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            text.title,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            text.sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        'Details',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                    ),
                  ],
                ),
                if (running && p.total > 0) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: SizedBox(
                      height: 8,
                      child: Stack(
                        children: [
                          Container(color: theme.colorScheme.outlineVariant),
                          FractionallySizedBox(
                            widthFactor: (seen / p.total).clamp(0.0, 1.0),
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [colour, const Color(0xFF7C3AED)],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Memories: the biggest albums as tall cards with their cover, name and
/// count, at the top of the photo grid.
class PhotoMemories extends StatelessWidget {
  const PhotoMemories({super.key, required this.albums, required this.onOpen});

  final List<({String name, int count, String? cover})> albums;
  final VoidCallback onOpen;

  static const _fallbacks = [
    [Color(0xFF7C3AED), Color(0xFFF43F5E)],
    [Color(0xFF0EA5E9), Color(0xFF22D3EE)],
    [Color(0xFF84CC16), Color(0xFF15803D)],
    [Color(0xFFF97316), Color(0xFFB91C1C)],
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Memories',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ),
                Text(
                  'From your albums',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 150,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: albums.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, i) {
                final a = albums[i];
                return GestureDetector(
                  onTap: onOpen,
                  child: Container(
                    width: 114,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: _fallbacks[i % _fallbacks.length],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.14),
                          blurRadius: 12,
                          offset: const Offset(0, 5),
                        ),
                      ],
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (a.cover != null)
                          Image.network(
                            a.cover!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          ),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.center,
                              end: Alignment.bottomCenter,
                              colors: [Color(0x000F172A), Color(0xB30F172A)],
                            ),
                          ),
                        ),
                        Positioned(
                          left: 10,
                          right: 8,
                          bottom: 9,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                a.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                '${a.count} photos',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// The one line under "Photos" in design A: how many, and whether they are
/// backed up. Pure, so the wording has a test.
String backupLineText(
  int? total,
  BackupProgress p,
  DateTime? lastRun, {
  DateTime? now,
}) {
  final count = total == null || total == 0
      ? ''
      : '${_thousands(total)} ${total == 1 ? 'photo' : 'photos'} · ';
  final running =
      p.state == BackupState.running || p.state == BackupState.scanning;
  if (running) {
    final left = (p.total - p.done - p.skipped).clamp(0, 1 << 30);
    return p.total > 0
        ? '${count}backing up · $left left'
        : '${count}getting ready to back up';
  }
  if (p.state == BackupState.failed) return '${count}backup needs attention';
  if (p.state == BackupState.paused) return '${count}backup paused';
  if (lastRun == null) return '${count}not backed up yet';
  return '${count}all backed up · ${_ago(lastRun, now ?? DateTime.now())}';
}

/// The Media banner's count line, as the web's band words it: "1,234 photos ·
/// 56 videos", "1 photo", "No photos yet" — null while nothing is known, so
/// the banner shows no line rather than a zero it has not measured.
String? mediaCountLine(int? total, int? videos) {
  if (total == null) return null;
  if (total <= 0) return 'No photos yet';
  final v = (videos ?? 0).clamp(0, total);
  final p = total - v;
  return [
    if (p > 0) '${_thousands(p)} ${p == 1 ? 'photo' : 'photos'}',
    if (v > 0) '${_thousands(v)} ${v == 1 ? 'video' : 'videos'}',
  ].join(' · ');
}

String _thousands(int n) {
  final s = '$n';
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// [backupLineText] on the blue header, with a tick, a sync or a warning in
/// front and — while a backup runs — a thin white bar underneath. Replaces
/// the backup card: the answer to "is it backed up?" is still always in view,
/// in one line instead of a card.
class BackupStatusLine extends StatelessWidget {
  const BackupStatusLine({
    super.key,
    required this.total,
    required this.progress,
    required this.lastRun,
    required this.onTap,
  });

  final int? total;
  final BackupProgress progress;
  final DateTime? lastRun;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = progress;
    final running =
        p.state == BackupState.running || p.state == BackupState.scanning;
    final icon = running
        ? Icons.sync
        : p.state == BackupState.failed
        ? Icons.error_outline
        : lastRun == null || p.state == BackupState.paused
        ? Icons.cloud_upload_outlined
        : Icons.check;
    final seen = p.done + p.skipped;
    return InkWell(
      key: const ValueKey('bold-backup-line'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 15, color: Colors.white),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    _capital(backupLineText(total, p, lastRun)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
              ],
            ),
            if (running && p.total > 0) ...[
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: SizedBox(
                  height: 4,
                  width: 180,
                  child: LinearProgressIndicator(
                    value: (seen / p.total).clamp(0.0, 1.0),
                    color: Colors.white,
                    backgroundColor: Colors.white.withValues(alpha: 0.25),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Without a count in front ("all backed up · 5 min ago") the line starts a
/// sentence, so it starts with a capital.
String _capital(String s) =>
    s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

/// The search box, shown IN PLACE OF the title once the search icon is tapped
/// — as Google Photos does it. A full-width bar sat on the header all the
/// time and cost a row of the screen on every visit to a page whose job is
/// photographs; most visits never search.
class PhotoSearchField extends StatelessWidget {
  const PhotoSearchField({
    super.key,
    required this.controller,
    required this.smart,
    required this.onClose,
  });

  final TextEditingController controller;
  final bool smart;

  /// Leave search: the caller clears the text and puts the title back.
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconButton(
        key: const ValueKey('photo-search-close'),
        tooltip: 'Close search',
        color: Colors.white,
        icon: const Icon(Icons.arrow_back),
        onPressed: onClose,
      ),
      Expanded(
        child: SizedBox(
          height: 46,
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, v, _) => TextField(
              controller: controller,
              autofocus: true,
              textInputAction: TextInputAction.search,
              style: const TextStyle(color: Color(0xFF0F172A), fontSize: 15),
              decoration: InputDecoration(
                filled: true,
                fillColor: Colors.white,
                contentPadding: EdgeInsets.zero,
                hintText: smart
                    ? 'Describe it — beach, cake, my dog'
                    : 'Search photos, people, places',
                hintStyle: const TextStyle(color: Color(0xFF64748B)),
                prefixIcon: Icon(
                  smart ? Icons.auto_awesome : Icons.search,
                  color: const Color(0xFF64748B),
                ),
                suffixIcon: v.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close, color: Color(0xFF64748B)),
                        onPressed: controller.clear,
                      ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}
