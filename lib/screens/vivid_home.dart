/// Home, in the Colourful skin: a photograph first.
///
/// WHAT THREE EARLIER VERSIONS GOT WRONG. The first led with money. The second
/// led with two counts. The third led with a progress ring. All three were
/// dashboards for a library rather than the library itself — and in a photos
/// app the pictures ARE the design. Every mockup that put a grey rectangle
/// where a photograph goes looked empty for exactly that reason.
///
/// So the page opens on a memory: a place, a date, and the faces of who is in
/// it. Then the people, then the albums, then documents, then everything else.
/// The counts are still here; they are just no longer the point.
///
/// A SEPARATE SCREEN from the classic dashboard, not the same one recoloured —
/// classic opens on money and dues. Both are chosen in one place
/// (`home_screen.dart`) and neither knows the other exists.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../backup.dart';
import '../customize.dart';
import '../session.dart';
import '../modules.dart';
import '../theme.dart';
import '../widgets/home_shortcuts_sheet.dart';
import '../widgets/library_growth.dart';
import '../widgets/memory_hero.dart';
import '../widgets/photo_tile.dart' show absoluteMedia;
import '../widgets/your_safenest.dart';
import 'backup_screen.dart';
import 'scan_screen.dart';

class VividHome extends StatefulWidget {
  const VividHome({
    super.key,
    required this.brand,
    this.onOpenPhotos,
    this.onOpenFiles,
    this.onOpen,
    this.allowed,
    this.debugData,
  });

  /// The modules this account may open; null while unknown (show everything —
  /// the server still refuses what it should).
  final Set<String>? allowed;

  final Brand brand;
  final VoidCallback? onOpenPhotos;
  final VoidCallback? onOpenFiles;

  /// Opens any module by key, so the tiles reach Money, Notes and the rest
  /// through the one place that already knows how.
  final void Function(String key)? onOpen;

  /// For tests and for judging the design: render a state without a server.
  final VividHomeData? debugData;

  @override
  State<VividHome> createState() => _VividHomeState();
}

/// One memory, one album, one face — the same shape whichever it came from.
class VividCard {
  const VividCard({
    required this.title,
    this.sub = '',
    this.imageUrl,
    this.count = 0,
  });

  final String title;
  final String sub;
  final String? imageUrl;
  final int count;
}

class VividHomeData {
  const VividHomeData({
    this.name = '',
    this.photos,
    this.videos,
    this.documents,
    this.addedThisMonth,
    this.memory,
    this.memoryFaces = const [],
    this.people = const [],
    this.albums = const [],
    this.kinds = const {},
    this.months = const [],
    this.lastRun,
  });

  final String name;

  /// Null is "not known yet", which is not zero. A zero drawn mid-flight
  /// reads as "you have no photographs" and then corrects itself.
  final int? photos;
  final int? videos;
  final int? documents;
  final int? addedThisMonth;

  final VividCard? memory;
  final List<String> memoryFaces;
  final List<VividCard> people;
  final List<VividCard> albums;
  final Map<String, int> kinds;

  /// The last twelve months of the phone's own library, oldest first.
  ///
  /// Counted from the PHONE rather than asked of the server, and that is the
  /// honest source: the server has no photos-per-month endpoint, and the
  /// question people mean by "added this month" is what they took, which is
  /// exactly what the phone knows.
  final List<int> months;

  /// When the backup last finished, for the pill in the header.
  final DateTime? lastRun;

  VividHomeData copyWith({
    String? name,
    int? photos,
    int? videos,
    int? documents,
    int? addedThisMonth,
    VividCard? memory,
    List<String>? memoryFaces,
    List<VividCard>? people,
    List<VividCard>? albums,
    Map<String, int>? kinds,
    List<int>? months,
    DateTime? lastRun,
  }) =>
      VividHomeData(
        name: name ?? this.name,
        photos: photos ?? this.photos,
        videos: videos ?? this.videos,
        documents: documents ?? this.documents,
        addedThisMonth: addedThisMonth ?? this.addedThisMonth,
        memory: memory ?? this.memory,
        memoryFaces: memoryFaces ?? this.memoryFaces,
        people: people ?? this.people,
        albums: albums ?? this.albums,
        kinds: kinds ?? this.kinds,
        months: months ?? this.months,
        lastRun: lastRun ?? this.lastRun,
      );
}

/// A count with its thousands grouped, or an em dash when it is not known.
String vividCount(int? v) {
  if (v == null) return '—';
  final s = v.abs().toString();
  final b = StringBuffer(v < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// "Tuesday, 27 September" — written out, because a date is read rather than
/// parsed and 27/09 is a format not a sentence.
String vividDate(DateTime d) {
  const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday',
      'Saturday', 'Sunday'];
  const months = ['January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'];
  return '${days[d.weekday - 1]}, ${d.day} ${months[d.month - 1]}';
}

/// "14 min ago", "3 hours ago", "Yesterday". For the header pill, where the
/// only thing that matters is whether it was recent.
String vividAgo(DateTime then, DateTime now) {
  final d = now.difference(then);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) {
    return '${d.inHours} hour${d.inHours == 1 ? '' : 's'} ago';
  }
  if (d.inDays == 1) return 'yesterday';
  if (d.inDays < 7) return '${d.inDays} days ago';
  return '${(d.inDays / 7).round()} weeks ago';
}

String vividGreeting(DateTime now) {
  final h = now.hour;
  if (h < 12) return 'Good morning';
  if (h < 17) return 'Good afternoon';
  return 'Good evening';
}

/// "2 years ago", "8 months ago", "Last week". Null when there is no date.
///
/// Rounded the way somebody would say it rather than precisely: "1 year, 3
/// months ago" is an accurate answer to a question nobody asked.
String? vividWhen(DateTime? taken, DateTime now) {
  if (taken == null) return null;
  final days = now.difference(taken).inDays;
  if (days < 2) return null;              // today and yesterday say nothing
  if (days < 14) return 'Last week';
  if (days < 60) return '${(days / 7).round()} weeks ago';
  if (days < 365) return '${(days / 30).round()} months ago';
  final years = (days / 365).round();
  return years <= 1 ? 'A year ago' : '$years years ago';
}

class _VividHomeState extends State<VividHome> {
  VividHomeData _d = const VividHomeData();
  final _ysn = GlobalKey<YourSafeNestState>();

  @override
  void initState() {
    super.initState();
    if (widget.debugData != null) {
      _d = widget.debugData!;
      return;
    }
    _load();
  }

  Future<void> _load() async {
    final session = context.read<Session>();
    final api = session.api;
    final base = session.baseUrl ?? '';
    String? url(Object? raw) {
      final s = '${raw ?? ''}';
      return s.isEmpty ? null : absoluteMedia(s, base);
    }

    var next = _d.copyWith(
        name: '${session.user?['name'] ?? ''}'.split(' ').first);

    // Each in its own try. These answer different questions and one endpoint
    // being down must not blank the others — a home screen that goes empty
    // because the album service is asleep is worse than one missing a row.
    try {
      final g = await api.get('/api/gallery', {'limit': '1'});
      if (g is Map) next = next.copyWith(photos: (g['total'] as num?)?.toInt());
    } catch (_) {}

    try {
      final v = await api.get('/api/gallery', {'limit': '1', 'kind': 'videos'});
      if (v is Map) next = next.copyWith(videos: (v['total'] as num?)?.toInt());
    } catch (_) {}

    try {
      final d = await api.get('/api/documents', {'limit': '1'});
      if (d is Map) {
        next = next.copyWith(documents: (d['total'] as num?)?.toInt());
      }
    } catch (_) {}

    // ALBUMS ARE THE MEMORIES. An album is a thing somebody already decided
    // was worth keeping together, which is a better memory than any rule this
    // app could invent — and it comes with a name, a count and a cover.
    try {
      final a = await api.get('/api/gallery/albums');
      final list = (a is Map ? a['albums'] : null) as List? ?? const [];
      final albums = [
        for (final e in list)
          if (e is Map)
            VividCard(
              title: '${e['name'] ?? ''}',
              sub: '${(e['count'] as num?)?.toInt() ?? 0} photos',
              imageUrl: url(e['cover_url']),
              count: (e['count'] as num?)?.toInt() ?? 0,
            ),
      ]..sort((x, y) => y.count.compareTo(x.count));
      if (albums.isNotEmpty) {
        next = next.copyWith(
          albums: albums,
          // The biggest album leads, because the one with the most photographs
          // in it is the one somebody spent the most of a day on.
          memory: albums.first,
        );
      }
    } catch (_) {}

    // Nothing worth leading with? Fall back to the newest photograph, which
    // is never wrong and is always something of theirs.
    if (next.memory == null) {
      try {
        final g = await api.get('/api/gallery', {'limit': '1'});
        final items = (g is Map ? g['items'] : null) as List? ?? const [];
        if (items.isNotEmpty && items.first is Map) {
          final p = items.first as Map;
          next = next.copyWith(
            memory: VividCard(
              title: 'Your newest',
              sub: '${p['caption'] ?? p['orig_name'] ?? 'Just added'}',
              imageUrl: url(p['thumb_url']),
            ),
          );
        }
      } catch (_) {}
    }

    try {
      final r = await api.get('/api/people',
          {'limit': '12', 'min_photos': '2', 'quality': '1'});
      final list = (r is Map ? r['people'] : null) as List? ?? const [];
      final unnamed = RegExp(r'^person\s*\d+$', caseSensitive: false);
      next = next.copyWith(people: [
        for (final e in list)
          if (e is Map && '${e['name'] ?? ''}'.trim().isNotEmpty &&
              !unnamed.hasMatch('${e['name']}'.trim()))
            VividCard(
              title: '${e['name']}',
              imageUrl: url(e['cover_url']),
              count: (e['count'] as num?)?.toInt() ??
                  (e['photo_count'] as num?)?.toInt() ??
                  0,
            ),
      ]);
    } catch (_) {}

    // The document kinds, for the four counts inside the Files card. Asked of
    // the server rather than tallied from a page, which would change as you
    // scrolled.
    final kinds = <String, int>{};
    for (final k in const ['pdf', 'image', 'sheet', 'other']) {
      try {
        final r = await api.get('/api/documents', {'ftype': k, 'limit': '1'});
        final total = (r is Map ? r['total'] : null) as num?;
        if (total != null) kinds[k] = total.toInt();
      } catch (_) {}
    }
    if (kinds.isNotEmpty) next = next.copyWith(kinds: kinds);

    if (mounted) setState(() => _d = next);

    // THE PHONE'S OWN LIBRARY, LAST. Twelve platform counts are cheap but not
    // free, and none of the screen above waits on them — the card appears
    // when it has an answer rather than holding the page for one.
    final when = await BackupService.lastRunAt();
    if (when != null && mounted) {
      setState(() => _d = _d.copyWith(lastRun: when));
    }

    final months = await countByMonth();
    if (months.isNotEmpty && mounted) {
      setState(() => _d = _d.copyWith(months: months));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.skin;
    if (t.isBold) return _buildBold(context);

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: EdgeInsets.zero, children: [
          _Header(
            brand: widget.brand,
            name: _d.name,
            colour: t.brand,
            ok: t.ok,
            safe: _d.photos == null && _d.documents == null
                ? null
                : (_d.photos ?? 0) + (_d.documents ?? 0),
            lastRun: _d.lastRun,
          ),

          // ── THE PHOTOGRAPH ────────────────────────────────────────────
          if (_d.memory != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
              child: MemoryHero(
                title: _d.memory!.title,
                subtitle: _d.memory!.sub,
                imageUrl: _d.memory!.imageUrl,
                faceUrls: _d.memoryFaces,
                pips: _d.memory!.count > 1 ? 4 : 0,
                onTap: widget.onOpenPhotos,
              ),
            ),

          // ── the figures, now underneath the picture ───────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
            child: _Counts(
              photos: _d.photos,
              videos: _d.videos,
              documents: _d.documents,
              onPhotos: widget.onOpenPhotos,
              onFiles: widget.onOpenFiles,
            ),
          ),

          if (_d.months.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
              child: LibraryGrowth(months: _d.months),
            ),

          if (_d.people.isNotEmpty) ...[
            _SectionHead(
                title: 'People',
                sub: 'Faces found in your photos',
                icon: Icons.people_alt_outlined,
                colour: const Color(0xFFDB2777),
                trailing: 'See all ${_d.people.length}',
                onTap: widget.onOpenPhotos),
            SizedBox(
              height: 96,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                itemCount: _d.people.length,
                separatorBuilder: (_, _) => const SizedBox(width: 13),
                itemBuilder: (_, i) => _Face(card: _d.people[i]),
              ),
            ),
          ],

          if (_d.albums.isNotEmpty) ...[
            _SectionHead(
                title: 'Places & days',
                sub: 'Your albums and trips',
                icon: Icons.place_outlined,
                colour: const Color(0xFF0D9488),
                trailing: 'See all',
                onTap: widget.onOpenPhotos),
            SizedBox(
              height: 158,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                itemCount: _d.albums.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (_, i) => _Album(card: _d.albums[i]),
              ),
            ),
          ],

          // ── files, as one wide card rather than a second grid ─────────
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 22, 18, 0),
            child: _FilesCard(
              total: _d.documents,
              kinds: _d.kinds,
              colour: t.module('documents'),
              onTap: widget.onOpenFiles,
            ),
          ),

          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 0),
            child: _Tiles(onOpen: widget.onOpen),
          ),

          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
            child: _BackupRow(ok: t.ok, radius: t.radius),
          ),
        ]),
      ),
    );
  }
}

extension on _VividHomeState {
  /// HOME IN BOLD+, as designed on the "SafeNest Bold" canvas (2 Dec 2026).
  ///
  /// The same data as Colourful — nothing here asks the server anything new —
  /// drawn louder: a gradient header carrying the search box, Photos and
  /// Drive as two big tiles in their own colours, one-tap quick actions, then
  /// the photograph, the people, the albums, and every other module as a
  /// coloured card.
  Widget _buildBold(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.skin;
    final allowed = widget.allowed;
    bool may(String key) => allowed == null || allowed.contains(key);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: RefreshIndicator(
        onRefresh: () async { await Future.wait([_load(), _ysn.currentState?.reload() ?? Future<void>.value()]); },
        child: ListView(padding: EdgeInsets.zero, children: [
          _Header(
            brand: widget.brand,
            name: _d.name,
            colour: t.brand,
            ok: t.ok,
            bold: true,
            onSearch: () => widget.onOpen?.call('search'),
            safe: _d.photos == null && _d.documents == null
                ? null
                : (_d.photos ?? 0) + (_d.documents ?? 0),
            lastRun: _d.lastRun,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
            child: Row(children: [
              Expanded(
                child: _BigTile(
                  key: const ValueKey('bold-photos'),
                  colour: t.module('gallery'),
                  icon: Icons.photo_library_outlined,
                  title: moduleShortName('gallery'),
                  sub: _d.photos == null
                      ? 'Your photos'
                      : '${vividCount(_d.photos)} photos'
                          '${(_d.videos ?? 0) > 0 ? ' · ${vividCount(_d.videos)} videos' : ''}',
                  onTap: widget.onOpenPhotos,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _BigTile(
                  key: const ValueKey('bold-files'),
                  colour: t.module('documents'),
                  icon: Icons.folder_outlined,
                  title: moduleName('documents'),
                  sub: _d.documents == null
                      ? 'Your files'
                      : '${vividCount(_d.documents)} files'
                          '${(_d.kinds['sheet'] ?? 0) > 0 ? ' · ${_d.kinds['sheet']} sheets' : ''}',
                  onTap: widget.onOpenFiles,
                ),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
            child: Row(children: [
              Expanded(
                child: _QuickAction(
                  label: 'Back up',
                  icon: Icons.cloud_upload_outlined,
                  colour: t.module('gallery'),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => const ModuleColours(
                          module: 'gallery', child: BackupScreen()))),
                ),
              ),
              if (may('documents')) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: _QuickAction(
                    label: 'Scan',
                    icon: Icons.document_scanner_outlined,
                    colour: t.module('documents'),
                    onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                            builder: (_) => const ModuleColours(
                                module: 'documents', child: ScanScreen()))),
                  ),
                ),
              ],
              if (may('expenses')) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: _QuickAction(
                    label: 'Expense',
                    icon: Icons.account_balance_wallet_outlined,
                    colour: t.module('expenses'),
                    onTap: () => widget.onOpen?.call('expenses'),
                  ),
                ),
              ],
              if (may('notes')) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: _QuickAction(
                    label: 'Note',
                    icon: Icons.edit_note,
                    colour: t.module('notes'),
                    onTap: () => widget.onOpen?.call('notes'),
                  ),
                ),
              ],
            ]),
          ),
          if (_d.memory != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 0),
              child: MemoryHero(
                title: _d.memory!.title,
                subtitle: _d.memory!.sub,
                imageUrl: _d.memory!.imageUrl,
                faceUrls: _d.memoryFaces,
                pips: _d.memory!.count > 1 ? 4 : 0,
                onTap: widget.onOpenPhotos,
              ),
            ),
          if (_d.months.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
              child: LibraryGrowth(months: _d.months),
            ),
          if (_d.people.isNotEmpty) ...[
            _SectionHead(
                title: 'People',
                sub: 'Faces found in your photos',
                icon: Icons.people_alt_outlined,
                colour: const Color(0xFFDB2777),
                trailing: 'See all ${_d.people.length}',
                onTap: widget.onOpenPhotos),
            SizedBox(
              height: 96,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                itemCount: _d.people.length,
                separatorBuilder: (_, _) => const SizedBox(width: 13),
                itemBuilder: (_, i) => _Face(card: _d.people[i]),
              ),
            ),
          ],
          if (_d.albums.isNotEmpty) ...[
            _SectionHead(
                title: 'Places & days',
                sub: 'Your albums and trips',
                icon: Icons.place_outlined,
                colour: const Color(0xFF0D9488),
                trailing: 'See all',
                onTap: widget.onOpenPhotos),
            SizedBox(
              height: 158,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                itemCount: _d.albums.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (_, i) => _Album(card: _d.albums[i]),
              ),
            ),
          ],
          _SectionHead(
              title: 'Everything else',
              sub: 'Money, reminders, notes and more',
              icon: Icons.apps_rounded,
              colour: const Color(0xFF4F46E5),
              trailing: 'All modules',
              onTap: () => widget.onOpen?.call('modules')),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 0),
            child: _BoldShortcuts(allowed: allowed, onOpen: widget.onOpen),
          ),
          // Licence, storage and the computer it runs on — the same section the
          // web dashboard ends with.
          const _SectionHead(
              title: 'Your SafeNest',
              sub: 'Licence, storage and this computer',
              icon: Icons.shield_outlined,
              colour: Color(0xFF059669)),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 0),
            child: YourSafeNest(
                key: _ysn, onOpenSettings: () => widget.onOpen?.call('profile')),
          ),
          // Clear of the floating bar, which sits over the bottom of the page.
          const SizedBox(height: 110),
        ]),
      ),
    );
  }
}

/// Photos or Drive, as a big gradient tile.
class _BigTile extends StatelessWidget {
  const _BigTile({
    super.key,
    required this.colour,
    required this.icon,
    required this.title,
    required this.sub,
    this.onTap,
  });

  final Color colour;
  final IconData icon;
  final String title;
  final String sub;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: boldFill(colour),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
              color: colour.withValues(alpha: 0.30),
              blurRadius: 18,
              offset: const Offset(0, 8)),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(22),
          child: SizedBox(
            height: 128,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: Icon(icon, color: Colors.white, size: 22),
                      ),
                      const Spacer(),
                      const Icon(Icons.chevron_right,
                          color: Colors.white70, size: 20),
                    ]),
                    const Spacer(),
                    Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w900,
                            color: Colors.white)),
                    Text(sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: Colors.white)),
                  ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// One of the four one-tap actions under the Photos and Drive tiles.
class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.label,
    required this.icon,
    required this.colour,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color colour;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                gradient: boldFill(colour),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: Colors.white, size: 21),
            ),
            const SizedBox(height: 7),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }
}

/// The person's Home shortcuts (Profile → Shortcuts on Home), as coloured
/// cards, three across. Anything already on Home is left out — Photos and
/// Drive are the two big tiles, Expenses and Notes are quick actions — because
/// the same place twice on one screen reads as clutter (a test caught
/// "Expense" appearing twice).
class _BoldShortcuts extends StatelessWidget {
  const _BoldShortcuts({this.allowed, this.onOpen});

  static const _onHomeAlready = {'gallery', 'documents', 'expenses', 'notes'};

  final Set<String>? allowed;
  final void Function(String key)? onOpen;

  @override
  Widget build(BuildContext context) {
    final t = context.skin;
    final byKey = {for (final c in shortcutChoices(allowed: allowed)) c.key: c};
    final items = [
      for (final k in Customize.homeShortcuts)
        if (!_onHomeAlready.contains(k) && byKey[k] != null) byKey[k]!,
    ];
    if (items.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, c) {
      final w = (c.maxWidth - 20) / 3;
      return Wrap(spacing: 10, runSpacing: 10, children: [
        for (final s in items)
          SizedBox(
            width: w,
            child: Container(
              decoration: BoxDecoration(
                gradient: boldFill(t.module(s.key)),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: () => onOpen?.call(s.key),
                  borderRadius: BorderRadius.circular(20),
                  child: SizedBox(
                    height: 84,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(s.icon, color: Colors.white, size: 22),
                            const Spacer(),
                            Text(s.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white)),
                          ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]);
    });
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.brand,
    required this.name,
    required this.colour,
    required this.ok,
    this.safe,
    this.lastRun,
    this.bold = false,
    this.onSearch,
  });

  final Brand brand;
  final String name;
  final Color colour;
  final Color ok;

  /// Bold+: a blue-into-violet gradient, and the search box lives here.
  final bool bold;
  final VoidCallback? onSearch;

  /// How many items the computer holds, and when it last checked.
  final int? safe;
  final DateTime? lastRun;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final now = DateTime.now();
    return Container(
      padding: EdgeInsets.fromLTRB(18, media.padding.top + 14, 18, 18),
      decoration: BoxDecoration(
        color: colour,
        gradient: bold
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF1D4ED8), Color(0xFF4F46E5), Color(0xFF7C3AED)],
                stops: [0, 0.55, 1],
              )
            : null,
        borderRadius: BorderRadius.vertical(
            bottom: Radius.circular(bold ? 32 : 26)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // THE DATE, not the greeting alone. "Good morning" says
                  // nothing a person does not already know; the date is the
                  // one line that places the photographs below it in time.
                  Text(vividDate(now),
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Colors.white70)),
                  const SizedBox(height: 1),
                  Text(
                      name.isEmpty
                          ? brand.shortName
                          : '${vividGreeting(now).split(' ').last.replaceFirstMapped(RegExp('^.'), (m) => m[0]!.toUpperCase())}, $name',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                          color: Colors.white)),
                ]),
          ),
          const SizedBox(width: 10),
          // DRAWN HERE rather than reusing the shared Avatar, and the reason
          // is the contract this screen rests on: `debugData` exists so Home
          // renders with no server behind it, and the shared Avatar reads a
          // Session. One widget needing a provider is enough to make the
          // whole page untestable — and it took the layout down with it when
          // the provider was missing, which is how it was found.
          _Initial(name: name.isEmpty ? brand.shortName : name),
        ]),
        if (bold && onSearch != null) ...[
          const SizedBox(height: 14),
          // A field that LOOKS like a field but opens the real search screen,
          // which has the filters, recent searches and results.
          Semantics(
            button: true,
            label: 'Search photos, files and everything',
            child: Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                key: const ValueKey('bold-search'),
                onTap: onSearch,
                borderRadius: BorderRadius.circular(16),
                child: const SizedBox(
                  height: 48,
                  child: Row(children: [
                    SizedBox(width: 14),
                    Icon(Icons.search, color: Color(0xFF475569)),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text('Search photos, files and everything',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 15, color: Color(0xFF475569))),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ],
        if (safe != null) ...[
          const SizedBox(height: 14),
          // THE REASSURANCE, AS A PILL. It was a whole row of its own before;
          // as a pill it reads in one glance and takes the width it needs
          // rather than the width it is given, which is what stops it looking
          // like another item of content.
          Container(
            padding: const EdgeInsets.fromLTRB(9, 7, 13, 7),
            decoration: BoxDecoration(
              color: ok.withValues(alpha: 0.22),
              borderRadius: BorderRadius.circular(99),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(color: ok, shape: BoxShape.circle),
                child: const Icon(Icons.check, size: 11, color: Colors.white),
              ),
              const SizedBox(width: 8),
              Text('${vividCount(safe)} safe',
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Colors.white)),
              if (lastRun != null) ...[
                const SizedBox(width: 7),
                Container(
                    width: 3,
                    height: 3,
                    decoration: const BoxDecoration(
                        color: Colors.white38, shape: BoxShape.circle)),
                const SizedBox(width: 7),
                Text(vividAgo(lastRun!, now),
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.white70)),
              ],
            ]),
          ),
        ],
      ]),
    );
  }
}

/// The person, as one letter on a disc.
///
/// A photograph of them would be better and the app does not have one: this
/// is their own account, not a contact.
class _Initial extends StatelessWidget {
  const _Initial({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final letter = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: 0.2),
        border: Border.all(color: Colors.white.withValues(alpha: 0.38), width: 2),
      ),
      child: Text(letter,
          style: const TextStyle(
              fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white)),
    );
  }
}

class _Counts extends StatelessWidget {
  const _Counts({
    required this.photos,
    required this.videos,
    required this.documents,
    this.onPhotos,
    this.onFiles,
  });

  final int? photos;
  final int? videos;
  final int? documents;
  final VoidCallback? onPhotos;
  final VoidCallback? onFiles;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.skin;
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(t.radius),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(children: [
        _One(
            value: photos,
            label: 'Media',
            colour: t.module('gallery'),
            icon: Icons.photo_outlined,
            onTap: onPhotos),
        _Rule(colour: theme.colorScheme.outlineVariant),
        _One(
            value: videos,
            label: 'Videos',
            colour: t.module('notes'),
            icon: Icons.videocam_outlined,
            onTap: onPhotos),
        _Rule(colour: theme.colorScheme.outlineVariant),
        _One(
            value: documents,
            label: 'Files',
            colour: t.module('documents'),
            icon: Icons.folder_outlined,
            onTap: onFiles),
      ]),
    );
  }
}

class _Rule extends StatelessWidget {
  const _Rule({required this.colour});
  final Color colour;
  @override
  Widget build(BuildContext context) =>
      Container(width: 1, height: 44, color: colour);
}

class _One extends StatelessWidget {
  const _One({
    required this.value,
    required this.label,
    required this.colour,
    required this.icon,
    this.onTap,
  });

  final int? value;
  final String label;
  final Color colour;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Expanded(
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: colour.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 18, color: colour),
              ),
              const SizedBox(height: 7),
              Text(vividCount(value),
                  style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      fontFeatures: [FontFeature.tabularFigures()])),
              Text(label,
                  style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ]),
          ),
        ),
      );
}

class _SectionHead extends StatelessWidget {
  const _SectionHead(
      {required this.title, this.sub, this.icon, this.colour, this.trailing, this.onTap});

  final String title;
  final String? sub;
  final IconData? icon;
  final Color? colour;
  final String? trailing;
  final VoidCallback? onTap;

  /// A coloured icon, the title with a short line under it, and the "see all"
  /// link as a pill in the same colour — the shape the web Home cards use.
  @override
  Widget build(BuildContext context) {
    final c = colour ?? Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 22, 14, 10),
      child: Row(children: [
        if (icon != null) ...[
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color.lerp(c, Colors.white, .25)!, c]),
              boxShadow: [
                BoxShadow(
                    color: c.withValues(alpha: .35),
                    blurRadius: 10,
                    offset: const Offset(0, 4))
              ],
            ),
            child: Icon(icon, color: Colors.white, size: 18),
          ),
          const SizedBox(width: 11),
        ],
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                style: const TextStyle(
                    fontSize: 17, fontWeight: FontWeight.w800, letterSpacing: -0.3)),
            if (sub != null)
              Text(sub!,
                  style: TextStyle(
                      fontSize: 12, color: Theme.of(context).hintColor)),
          ]),
        ),
        if (trailing != null)
          InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(99),
            child: Container(
              padding: const EdgeInsets.fromLTRB(11, 6, 8, 6),
              decoration: BoxDecoration(
                color: c.withValues(alpha: .1),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: c.withValues(alpha: .25)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(trailing!,
                    style: TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700, color: c)),
                Icon(Icons.chevron_right, size: 16, color: c),
              ]),
            ),
          ),
      ]),
    );
  }
}

/// A face with its count under the name.
///
/// The count is not decoration: it is what tells somebody whether tapping is
/// worth it, and it is the difference between a row of portraits and a row of
/// ways in.
class _Face extends StatelessWidget {
  const _Face({required this.card});
  final VividCard card;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 62,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 58,
          height: 58,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: theme.colorScheme.surfaceContainerHighest,
          ),
          child: ClipOval(
            child: card.imageUrl == null
                ? Icon(Icons.person,
                    size: 26, color: theme.colorScheme.outline)
                : Image.network(card.imageUrl!,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Icon(Icons.person,
                        size: 26, color: theme.colorScheme.outline)),
          ),
        ),
        const SizedBox(height: 6),
        Text(card.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
        if (card.count > 0)
          Text('${card.count}',
              style: TextStyle(
                  fontSize: 10, color: theme.colorScheme.onSurfaceVariant)),
      ]),
    );
  }
}

class _Album extends StatelessWidget {
  const _Album({required this.card});
  final VividCard card;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.skin;
    return SizedBox(
      width: 150,
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(t.radius),
              child: SizedBox(
                height: 110,
                width: 150,
                child: card.imageUrl == null
                    ? ColoredBox(
                        color: theme.colorScheme.surfaceContainerHighest)
                    : Image.network(card.imageUrl!,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => ColoredBox(
                            color: theme.colorScheme.surfaceContainerHighest)),
              ),
            ),
            const SizedBox(height: 8),
            Text(card.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            Text(card.sub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 11, color: theme.colorScheme.onSurfaceVariant)),
          ]),
    );
  }
}

/// Documents, as ONE card carrying its own breakdown.
///
/// Four separate tiles would put files on equal footing with the four smaller
/// modules below, and they are not equal: this is the second of the two things
/// the product is for.
class _FilesCard extends StatelessWidget {
  const _FilesCard({
    required this.total,
    required this.kinds,
    required this.colour,
    this.onTap,
  });

  final int? total;
  final Map<String, int> kinds;
  final Color colour;
  final VoidCallback? onTap;

  static const _labels = <String, String>{
    'pdf': 'PDFs',
    'image': 'Scans',
    'sheet': 'Sheets',
    'other': 'Other',
  };

  @override
  Widget build(BuildContext context) {
    final t = context.skin;
    return Material(
      color: colour,
      borderRadius: BorderRadius.circular(t.radius),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(t.radius),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(children: [
            Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(Icons.folder_outlined,
                    size: 20, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(moduleName('documents'),
                          style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Colors.white)),
                      Text('${vividCount(total)} files',
                          style: const TextStyle(
                              fontSize: 11.5, color: Colors.white70)),
                    ]),
              ),
              const Icon(Icons.chevron_right, size: 20, color: Colors.white70),
            ]),
            if (kinds.isNotEmpty) ...[
              const SizedBox(height: 13),
              Row(children: [
                for (final entry in _labels.entries) ...[
                  if (entry.key != 'pdf') const SizedBox(width: 7),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.13),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Column(children: [
                        Text('${kinds[entry.key] ?? 0}',
                            style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: Colors.white)),
                        Text(entry.value,
                            style: const TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white70)),
                      ]),
                    ),
                  ),
                ],
              ]),
            ],
          ]),
        ),
      ),
    );
  }
}

class _Tiles extends StatelessWidget {
  const _Tiles({this.onOpen});
  final void Function(String key)? onOpen;

  static const _items = <({String key, String label, IconData icon})>[
    (key: 'expenses', label: 'Money', icon: Icons.account_balance_wallet_outlined),
    (key: 'notes', label: 'Notes', icon: Icons.lightbulb_outline),
    (key: 'vault', label: 'Vault', icon: Icons.lock_outline),
    (key: 'reminders', label: 'Reminders', icon: Icons.notifications_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    final t = context.skin;
    return Row(children: [
      for (var i = 0; i < _items.length; i++) ...[
        if (i > 0) const SizedBox(width: 11),
        Expanded(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              // STRETCH, or the tile is only as wide as the icon inside it.
              // A Column centres by default, so the Material took its child's
              // width and four rounded squares rendered as four narrow pills —
              // visible in a render, invisible to every assertion.
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
            Material(
              color: t.module(_items[i].key),
              borderRadius: BorderRadius.circular(t.radius),
              child: InkWell(
                onTap: () => onOpen?.call(_items[i].key),
                borderRadius: BorderRadius.circular(t.radius),
                child: SizedBox(
                  height: 58,
                  child: Icon(_items[i].icon, size: 22, color: Colors.white),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(_items[i].label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 10.5, fontWeight: FontWeight.w600)),
          ]),
        ),
      ],
    ]);
  }
}

class _BackupRow extends StatelessWidget {
  const _BackupRow({required this.ok, required this.radius});

  final Color ok;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(radius),
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const BackupScreen())),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          padding: const EdgeInsets.all(15),
          child: Row(children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: ok.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(Icons.cloud_done_outlined, size: 20, color: ok),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Back up this phone',
                        style: TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w700)),
                    SizedBox(height: 1),
                    Text('Copy every photo to your own computer',
                        style: TextStyle(fontSize: 11.5)),
                  ]),
            ),
            Icon(Icons.chevron_right,
                size: 20, color: theme.colorScheme.onSurfaceVariant),
          ]),
        ),
      ),
    );
  }
}
