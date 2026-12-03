/// The Photos section — the one big grid, and everything that is not a grid.
///
/// TWO SEGMENTS, NOT FOUR. It was Photos | Albums | People | Memories, and that
/// shape had two faults. Three of the four were tabs you had to open to find
/// out whether they held anything, and — worse — it was full: favourites, the
/// bin, places and recently-added had nowhere left to go and so could not be
/// reached from this screen at all. Collections holds all of them and says how
/// much is in each before you tap. It is the shape Google Photos settled on and
/// it is settled on for this reason.
///
/// A SEGMENTED CONTROL, not a Material TabBar. The web app uses `.seg4`: a pill
/// of segments on a card, the selected one filled with the brand colour and
/// carrying its glow. An underlined tab bar is a different control from a
/// different design language, and using it here was a large part of why the two
/// halves did not look like one product.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../backup.dart';
import '../offline/store.dart';
import '../modules.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/brand_button.dart';
import '../widgets/photo_tile.dart' show absoluteMedia;
import '../widgets/photos_bold.dart';
import 'backup_screen.dart';
import 'collections_home.dart';
import 'gallery_screen.dart';
import 'library_tabs.dart';
import 'cleanup_screen.dart';
import 'trash_screen.dart';

class PhotosHome extends StatefulWidget {
  const PhotosHome({super.key});
  @override
  State<PhotosHome> createState() => _PhotosHomeState();
}

class _PhotosHomeState extends State<PhotosHome> {
  int _tab = 0;

  static const _labels = ['Photos', 'Collections'];

  /// The backup service is OWNED here, not by the backup screen, so the status
  /// strip below the tabs and the full screen show one and the same run. Created
  /// once dependencies are available (it needs the signed-in server).
  BackupService? _backup;

  /// So switching to Collections re-reads its counts. It is kept alive in an
  /// IndexedStack, so without this it would show whatever was true when the
  /// screen first opened — and the most common reason to look at it is having
  /// just backed up new photos.
  final _collections = GlobalKey<CollectionsHomeState>();

  /// What the photo grid has selected. The grid owns the selection; this bar
  /// owns the title — so the count has to travel up for the bar to become
  /// "3 selected", which is the half of Google Photos' selection that was
  /// missing.
  final _selection = GallerySelection();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_backup == null) {
      _backup = BackupService(
        context.read<Session>().api,
        ledger: context.read<OfflineStore>(),
      )..load();
      _loadBold();
    }
  }

  // ── Bold+ ──────────────────────────────────────────────────────────────

  /// The library's size for the header, the albums for Memories, and when
  /// the phone last backed up. Each on its own: one failing blanks nothing.
  int? _total;
  List<({String name, int count, String? cover})> _albums = const [];
  DateTime? _lastRun;

  Future<void> _loadBold() async {
    final session = context.read<Session>();
    final api = session.api;
    final base = session.baseUrl ?? '';
    try {
      final g = await api.get('/api/gallery', {'limit': '1'});
      if (g is Map && mounted) {
        setState(() => _total = (g['total'] as num?)?.toInt());
      }
    } catch (_) {
      /* the header simply shows no count */
    }
    try {
      final a = await api.get('/api/gallery/albums');
      final list = (a is Map ? a['albums'] : null) as List? ?? const [];
      final albums = [
        for (final e in list)
          if (e is Map)
            (
              name: '${e['name'] ?? ''}',
              count: (e['count'] as num?)?.toInt() ?? 0,
              cover: '${e['cover_url'] ?? ''}'.isEmpty
                  ? null
                  : absoluteMedia('${e['cover_url']}', base),
            ),
      ]..sort((x, y) => y.count.compareTo(x.count));
      if (mounted) setState(() => _albums = albums.take(12).toList());
    } catch (_) {
      /* no Memories row */
    }
    final when = await BackupService.lastRunAt();
    if (mounted) setState(() => _lastRun = when);
  }

  @override
  void dispose() {
    _selection.dispose();
    _search.dispose();
    _options.dispose();
    _backup?.stop();
    _backup?.dispose();
    super.dispose();
  }

  Future<void> _openBackup() async {
    final s = _backup;
    if (s == null) return;
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => BackupScreen(service: s)));
    // What was just backed up belongs in the grid now, not after a restart.
    if (!mounted) return;
    setState(() {});
    _options.reload?.call();
  }

  /// The Gallery's usual bar, shown whenever nothing is selected.
  ///
  /// Built once and passed to ListenableBuilder as its `child`, so picking a
  /// fourth photo rebuilds the count and not these four buttons.
  AppBar _ordinaryBar(BuildContext context) => AppBar(
    title: Text(moduleName('gallery')),
    actions: [
      // Search by people, up front — a person is the thing people most often
      // look for in a gallery, and it used to be buried under Collections.
      IconButton(
        tooltip: 'People',
        icon: const Icon(Icons.people_alt_outlined),
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => Scaffold(
              appBar: AppBar(title: const Text('People')),
              body: const PeopleTab(),
            ),
          ),
        ),
      ),
      IconButton(
        tooltip: 'Back up this phone',
        icon: const Icon(Icons.backup_outlined),
        onPressed: _openBackup,
      ),
      IconButton(
        tooltip: 'Free up space',
        icon: const Icon(Icons.auto_delete_outlined),
        onPressed: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const CleanupScreen())),
      ),
      // Delete is soft on the server, so without a way in the phone could
      // put photos somewhere it could not then look. Also a tile in
      // Collections; kept here because this is where you are standing when
      // you have just deleted something.
      IconButton(
        tooltip: 'Recently deleted',
        icon: const Icon(Icons.delete_outline),
        onPressed: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const TrashScreen())),
      ),
    ],
  );

  void _openPeople() => Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('People')),
        body: const PeopleTab(),
      ),
    ),
  );

  /// The header's search box, read by the grid below (design A).
  final _search = TextEditingController();

  /// The grid's options sheet, opened from the header.
  final _options = GalleryOptions();

  /// The header is showing the search box instead of the title.
  bool _searching = false;

  void _closeSearch() {
    _search.clear();
    FocusScope.of(context).unfocus();
    setState(() => _searching = false);
  }

  List<GalleryTool> get _tools => [
    GalleryTool(
      Icons.cloud_upload_outlined,
      'Back up',
      kModuleColours['gallery']!,
      _openBackup,
    ),
    GalleryTool(
      Icons.people_alt_outlined,
      'People',
      const Color(0xFFDB2777),
      _openPeople,
    ),
    GalleryTool(
      Icons.auto_delete_outlined,
      'Free up space',
      kOk,
      () => Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const CleanupScreen())),
    ),
    GalleryTool(
      Icons.delete_outline,
      'Recently deleted',
      const Color(0xFF64748B),
      () => Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const TrashScreen())),
    ),
  ];

  /// ⋮ on the Collections tab: there is no grid there to filter, so only the
  /// tools.
  Future<void> _toolsSheet() => showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: GalleryToolRow(
          tools: _tools,
          onBefore: () => Navigator.of(ctx).pop(),
        ),
      ),
    ),
  );

  /// PHOTOS IN BOLD+, DESIGN A (chosen 2 Dec 2026): a calm header and the
  /// photos straight after it.
  ///
  /// It was seven layers before the first photo — three header buttons and a
  /// ⋮ menu, the switch, a backup card, Memories, a search box and a row of
  /// four small round buttons. Now: the title with ONE line saying how many
  /// and whether they are backed up (a thin bar while a backup runs), one
  /// search bar with one options button, the switch, and the photos. Every
  /// option is still there, in the one sheet the options button opens.
  Widget _buildBold(BuildContext context) {
    final c = context.skin.module('gallery');
    final top = MediaQuery.of(context).padding.top;
    return Scaffold(
      body: Column(
        children: [
          ListenableBuilder(
            listenable: _selection,
            builder: (context, _) {
              if (_selection.active && _tab == 0) {
                return Material(
                  color: c,
                  child: SafeArea(
                    bottom: false,
                    child: SizedBox(
                      height: kToolbarHeight,
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: 'Leave selection',
                            color: Colors.white,
                            icon: const Icon(Icons.close),
                            onPressed: _selection.clear,
                          ),
                          Expanded(
                            child: Text(
                              _selection.count < 0
                                  ? 'Select photos'
                                  : '${_selection.count} selected',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                            ),
                            onPressed: _selection.selectAll,
                            child: const Text('All'),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }
              return Container(
                padding: EdgeInsets.fromLTRB(20, top + 12, 12, 14),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color.lerp(c, Colors.white, 0.12)!,
                      c,
                      const Color(0xFF4338CA),
                    ],
                    stops: const [0, 0.6, 1],
                  ),
                  borderRadius: const BorderRadius.vertical(
                    bottom: Radius.circular(28),
                  ),
                ),
                child: Column(
                  children: [
                    if (_searching && _tab == 0)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ListenableBuilder(
                          listenable: _options,
                          builder: (context, _) => PhotoSearchField(
                            controller: _search,
                            smart: _options.smart,
                            onClose: _closeSearch,
                          ),
                        ),
                      )
                    else
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                moduleName('gallery'),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 27,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -0.5,
                                ),
                              ),
                              if (_backup != null)
                                ListenableBuilder(
                                  listenable: _backup!,
                                  builder: (context, _) => BackupStatusLine(
                                    total: _total,
                                    progress: _backup!.progress,
                                    lastRun: _lastRun,
                                    onTap: _openBackup,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        // Two round buttons, as Google Photos has them: search
                        // opens a box in place of the title; options opens the
                        // one sheet with every choice and tool. On Collections
                        // there is nothing to search or filter, so only ⋮.
                        if (_tab == 0) ...[
                          PhotoHeaderButton(
                            key: const ValueKey('photo-search'),
                            tooltip: 'Search',
                            icon: Icons.search,
                            onTap: () => setState(() => _searching = true),
                          ),
                          ListenableBuilder(
                            listenable: _options,
                            builder: (context, _) => PhotoHeaderButton(
                              key: const ValueKey('photo-options'),
                              tooltip: 'Options',
                              icon: Icons.tune,
                              badge: _options.active,
                              onTap: () => _options.open?.call(),
                            ),
                          ),
                        ] else
                          PhotoHeaderButton(
                            tooltip: 'More',
                            icon: Icons.more_vert,
                            onTap: _toolsSheet,
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: PhotoHeaderSegments(
                        labels: _labels,
                        index: _tab,
                        colour: c,
                        onChanged: (i) {
                          setState(() => _tab = i);
                          if (i == 1) _collections.currentState?.load();
                        },
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          Expanded(
            child: IndexedStack(
              index: _tab,
              children: [
                GalleryScreen(
                  embedded: true,
                  selection: _selection,
                  searchController: _search,
                  options: _options,
                  tools: _tools,
                  header: _albums.isEmpty
                      ? null
                      : PhotoMemories(
                          albums: _albums,
                          onOpen: () {
                            setState(() => _tab = 1);
                            _collections.currentState?.load();
                          },
                        ),
                ),
                CollectionsHome(key: _collections),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (context.skin.isBold) return _buildBold(context);
    return Scaffold(
      // PreferredSize, because an AppBar slot needs a height before its child
      // is built and ListenableBuilder cannot promise one. Both bars are
      // toolbars, so the standard height is the honest answer.
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight),
        child: ListenableBuilder(
          listenable: _selection,
          builder: (context, ordinary) {
            // ONLY ON THE PHOTOS TAB. The selection belongs to the grid, and the
            // grid is kept alive in the IndexedStack — so without this check,
            // switching to Collections mid-selection leaves a "3 selected" bar
            // over a screen with nothing selected on it.
            if (!_selection.active || _tab != 0) return ordinary!;
            return AppBar(
              leading: IconButton(
                tooltip: 'Leave selection',
                icon: const Icon(Icons.close),
                onPressed: _selection.clear,
              ),
              // -1 is "selecting, nothing picked yet". "0 selected" reads as a
              // failure — as though a tap had missed — where naming the mode
              // says what to do next.
              title: Text(
                _selection.count < 0
                    ? 'Select photos'
                    : '${_selection.count} selected',
              ),
              actions: [
                TextButton(
                  onPressed: _selection.selectAll,
                  child: const Text('All'),
                ),
              ],
            );
          },
          child: _ordinaryBar(context),
        ),
      ),
      body: Column(
        children: [
          // Where the photos are, which is where somebody notices that new
          // ones have stopped arriving. Renders nothing unless automatic
          // backup is on AND the phone is refusing to run it.
          Padding(
            // Room above and below, so the switcher is not jammed against the app
            // bar (it read as "no padding") and sits as a clear band of its own.
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
            child: Segmented(
              labels: _labels,
              index: _tab,
              onChanged: (i) {
                setState(() => _tab = i);
                if (i == 1) _collections.currentState?.load();
              },
            ),
          ),
          // A live backup status, but ONLY when it has something to report — a run
          // in progress or one that needs attention. "Back up this phone" and
          // "everything is backed up" are the idle common case, and a full-width
          // banner for them just pushes every photo down the screen; the cloud icon
          // in the bar (and the empty-gallery prompt) already start a backup.
          //
          // Shown on BOTH tabs, not just Photos: the whole point is that the backup
          // keeps running while you browse anywhere, so its progress has to follow
          // you off the grid too.
          if (_backup != null)
            ListenableBuilder(
              listenable: _backup!,
              builder: (context, _) {
                final st = _backup!.progress.state;
                if (st != BackupState.running &&
                    st != BackupState.scanning &&
                    st != BackupState.failed) {
                  return const SizedBox.shrink();
                }
                return _backupStrip(context, _backup!.progress);
              },
            ),
          Expanded(
            // IndexedStack, so the grid keeps its scroll position and its paging
            // while the other views are looked at. Rebuilding it would mean
            // scrolling back through several thousand photos to get where you were.
            child: IndexedStack(
              index: _tab,
              children: [
                GalleryScreen(embedded: true, selection: _selection),
                CollectionsHome(key: _collections),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _backupStrip(BuildContext context, BackupProgress p) {
    final theme = Theme.of(context);
    final accent = kModuleColours['gallery']!;
    final running =
        p.state == BackupState.running || p.state == BackupState.scanning;
    final failed = p.state == BackupState.failed;
    final done = p.state == BackupState.done;
    final seen = p.done + p.skipped;

    final String text;
    if (running) {
      final pct = p.total > 0 ? ((seen / p.total) * 100).round() : 0;
      text = p.total > 0
          ? 'Backing up… $seen of ${p.total} ($pct%)'
          : 'Backing up…';
    } else if (failed) {
      text = 'Backup needs attention';
    } else if (done) {
      text = p.done > 0
          ? 'Backed up · ${p.done} new'
          : 'Everything is backed up';
    } else {
      text = 'Back up this phone';
    }
    final icon = running
        ? Icons.cloud_sync_outlined
        : failed
        ? Icons.cloud_off_outlined
        : done
        ? Icons.cloud_done_outlined
        : Icons.backup_outlined;

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      child: Material(
        color: (failed ? kDanger : accent).withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: _openBackup,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(icon, color: failed ? kDanger : accent, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        text,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (running && p.total > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: (seen / p.total).clamp(0.0, 1.0),
                              minHeight: 4,
                              color: accent,
                              backgroundColor: accent.withValues(alpha: 0.20),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
