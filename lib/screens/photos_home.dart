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

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../api.dart';
import '../temp_files.dart';
import '../widgets/disk_paths.dart';

import '../backup.dart';
import '../offline/store.dart';
import '../modules.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/brand_button.dart';
import '../widgets/photo_tile.dart' show absoluteMedia;
import '../widgets/photos_bold.dart';
import '../widgets/sn_banner.dart';
import 'backup_screen.dart';
import 'collections_home.dart';
import 'gallery_screen.dart';
import 'phone_photos_screen.dart';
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

  static const _labels = ['All', 'Collections'];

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
      _backup!.addListener(_afterRun);
      _loadBold();
      _countPending();
    }
  }

  // ── Waiting to back up (17 Dec 2026: "show media files which are pending
  // to upload as some indication in Media") ──────────────────────────────

  BackupState? _lastState;

  /// A run that just ended changes what is waiting: count again.
  void _afterRun() {
    final st = _backup?.progress.state;
    final was = _lastState;
    _lastState = st;
    if ((was == BackupState.running || was == BackupState.scanning) &&
        st != BackupState.running &&
        st != BackupState.scanning) {
      _countPending();
    }
  }

  /// Counts what is only on this phone, but never asks for photo access just
  /// to draw a strip: without it the strip simply does not show.
  Future<void> _countPending() async {
    final b = _backup;
    if (b == null) return;
    try {
      final ps = await PhotoManager.getPermissionState(
          requestOption: const PermissionRequestOption());
      if (!ps.hasAccess) return;
      await b.refreshTally();
      if (mounted) setState(() {});
    } catch (_) {
      /* no strip; the Backup screen still has the full picture */
    }
  }

  /// "12 waiting to back up", with the newest few as thumbnails, each
  /// marked like the phone-photos grid. Tapping opens that list.
  Widget _pendingStrip(BuildContext context, BackupTally t) {
    final theme = Theme.of(context);
    final n = t.notBackedUp;
    final problems = t.problem.length + t.deleted.length;
    final ids = t.notBackedUpIds.take(4).toList();
    const ink = Color(0xFFC2410C);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      child: Material(
        color: const Color(0xFFFFF7ED),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          key: const ValueKey('media-pending'),
          borderRadius: BorderRadius.circular(14),
          onTap: () async {
            await PhonePhotosScreen.open(context, _backup!, notBackedUpOnly: true);
            _countPending();
          },
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: ink.withValues(alpha: 0.35)),
            ),
            child: Row(children: [
              const Icon(Icons.cloud_upload_outlined, color: ink),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('$n waiting to back up',
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800, color: const Color(0xFF7C2D12))),
                  Text(problems > 0 ? '$problems need a look · tap to see them' : 'Only on this phone · tap to see them',
                      style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF9A3412))),
                ]),
              ),
              for (final id in ids)
                _PendingThumb(
                    id: id,
                    state: t.problem.contains(id)
                        ? AssetBackupState.problem
                        : t.deleted.contains(id)
                            ? AssetBackupState.deletedOnComputer
                            : AssetBackupState.waiting),
              const Icon(Icons.chevron_right, color: ink),
            ]),
          ),
        ),
      ),
    );
  }

  // ── Bold+ ──────────────────────────────────────────────────────────────

  /// The library's size for the header, the albums for Memories, and when
  /// the phone last backed up. Each on its own: one failing blanks nothing.
  int? _total;
  int? _videos;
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
      // The banner says "N photos · M videos", as the web's Media band does.
      final v = await api.get('/api/gallery', {'limit': '1', 'kind': 'videos'});
      if (v is Map && mounted) {
        setState(() => _videos = (v['total'] as num?)?.toInt());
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
    _backup?.removeListener(_afterRun);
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

  /// Every photo and video as one zip, streamed by the computer into a file
  /// here (never held in memory), then the share sheet so it can be saved to
  /// Files / Downloads or sent on. One progress line that counts up; Cancel
  /// stops it and deletes the partial file.
  Future<void> _downloadAll() async {
    final api = context.read<Session>().api;
    final bar = ScaffoldMessenger.of(context);
    final text = ValueNotifier<String>('Packing your photos…');
    var cancelled = false;
    File? out;
    bar
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(hours: 6),
        content: ValueListenableBuilder<String>(valueListenable: text, builder: (_, v, _) => Text(v)),
        action: SnackBarAction(label: 'Cancel', onPressed: () => cancelled = true),
      ));
    try {
      final dir = await privateTempDir('share');
      final now = DateTime.now();
      final day = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      out = File('${dir.path}/All photos $day.zip');
      var shown = -1;
      await api.downloadPhotosZip(const {}, out, onProgress: (got, total) {
        if (cancelled) throw const _Stop();
        final mb = got ~/ (1024 * 1024);
        if (mb == shown) return;
        shown = mb;
        text.value = 'Downloading your photos… $mb MB';
      });
      bar.hideCurrentSnackBar();
      if (!mounted) return;
      await SharePlus.instance.share(ShareParams(files: [XFile(out.path)]));
    } on _Stop {
      bar
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Download stopped')));
    } on ApiError catch (e) {
      bar
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      bar
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('The photos could not be downloaded ($e)')));
    } finally {
      // A stopped or failed download leaves nothing behind on the phone.
      if (cancelled || !(out?.existsSync() ?? false)) {
        try {
          File('${out?.path}.part').deleteSync();
        } catch (_) {}
      }
    }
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
        tooltip: 'Bin',
        icon: const Icon(Icons.delete_outline),
        onPressed: _openBin,
      ),
    ],
  );

  /// The bin, and the grid reloaded on the way back — something restored from
  /// it belongs in the timeline straight away, not after a restart.
  Future<void> _openBin() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const TrashScreen()));
    if (!mounted) return;
    _options.reload?.call();
  }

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
      'Bin',
      const Color(0xFF64748B),
      _openBin,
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

  /// THE MEDIA BANNER — the web's `.files-band.media-band` (Gallery.tsx),
  /// ported 5 Dec 2026 over Bold+ design A.
  ///
  /// One colourful card, the same shape as every module's banner: the photo
  /// icon on a frosted tile, the name and its count ("1,234 photos · 56
  /// videos"), and three frosted buttons — search, the bin, options. Under it,
  /// whether the library is backed up (tap it to back up) and the All |
  /// Collections switch. Search opens IN PLACE of the backup line, so the
  /// banner is the same height either way and the photos do not jump.
  ///
  /// A selection no longer swaps this banner for a "3 selected" bar: the grid
  /// floats its own labelled selection bar at the bottom, where the thumb is,
  /// as the web's `.selbar` does.
  Widget _buildBold(BuildContext context) {
    const colours = SnBannerColours.media;
    final c = context.skin.module('gallery');
    final onGrid = _tab == 0;
    return Scaffold(
      body: Column(
        children: [
          SnBandSafeArea(
            colours: colours,
            bottom: false,
            child: ListenableBuilder(
              listenable: _options,
              builder: (context, _) => SnModuleBanner(
                key: const ValueKey('media-banner'),
                bleed: true,
                title: moduleName('gallery'),
                icon: Icons.photo_library_rounded,
                colours: colours,
                subtitle: mediaCountLine(_total, _videos),
                margin: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                actions: [
                  if (onGrid && !_searching)
                    SnBannerButton(
                      key: const ValueKey('photo-search'),
                      label: 'Search',
                      icon: Icons.search_rounded,
                      showLabel: false,
                      onTap: () => setState(() => _searching = true),
                    ),
                  SnBannerButton(
                    key: const ValueKey('media-download-all'),
                    label: 'Download all',
                    icon: Icons.download_rounded,
                    showLabel: false,
                    onTap: () => showDiskPaths(context, context.read<Session>().api,
                        what: 'photo and video', onDownloadAll: _downloadAll),
                  ),
                  SnBannerButton(
                    key: const ValueKey('media-bin'),
                    label: 'Bin',
                    icon: Icons.delete_outline_rounded,
                    showLabel: false,
                    onTap: _openBin,
                  ),
                  _Badged(
                    count: onGrid ? _options.active : 0,
                    ink: colours.ink,
                    child: SnBannerButton(
                      key: ValueKey(onGrid ? 'photo-options' : 'photo-more'),
                      label: onGrid ? 'Options' : 'More',
                      icon: onGrid ? Icons.tune_rounded : Icons.more_horiz_rounded,
                      showLabel: false,
                      onTap: onGrid ? () => _options.open?.call() : _toolsSheet,
                    ),
                  ),
                ],
                bottom: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_searching && onGrid)
                      PhotoSearchField(
                        controller: _search,
                        smart: _options.smart,
                        onClose: _closeSearch,
                      )
                    else if (_backup != null)
                      ListenableBuilder(
                        listenable: _backup!,
                        builder: (context, _) => BackupStatusLine(
                          // The count is the line above; this one is only
                          // whether it is all safely copied.
                          total: null,
                          progress: _backup!.progress,
                          lastRun: _lastRun,
                          onTap: _openBackup,
                        ),
                      ),
                    const SizedBox(height: 8),
                    PhotoHeaderSegments(
                      labels: _labels,
                      index: _tab,
                      colour: c,
                      onChanged: (i) {
                        setState(() => _tab = i);
                        if (i == 1) _collections.currentState?.load();
                      },
                    ),
                  ],
                ),
              ),
            ),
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
                  final t = _backup!.tally;
                  return t != null && t.notBackedUp > 0 ? _pendingStrip(context, t) : const SizedBox.shrink();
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

/// A count in a white dot on a banner button's corner — how many filters are
/// on, so a filtered grid never looks like a library that has lost photos.
class _Badged extends StatelessWidget {
  const _Badged({required this.count, required this.ink, required this.child});
  final int count;
  final Color ink;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return child;
    return Stack(clipBehavior: Clip.none, children: [
      child,
      Positioned(
        right: -3,
        top: -3,
        child: IgnorePointer(
          child: Container(
            width: 18,
            height: 18,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
            child: Text('$count', style: TextStyle(color: ink, fontSize: 11, fontWeight: FontWeight.w800)),
          ),
        ),
      ),
    ]);
  }
}

/// Thrown from the progress callback when Cancel is pressed.
class _Stop implements Exception {
  const _Stop();
}


/// One phone photo in the "waiting to back up" strip, with its mark in the
/// corner as the phone-photos grid draws it.
class _PendingThumb extends StatelessWidget {
  const _PendingThumb({required this.id, required this.state});
  final String id;
  final AssetBackupState state;

  // Kept, so the strip redrawing does not read the same thumbnails again.
  static final _cache = <String, Future<Uint8List?>>{};
  static Future<Uint8List?> _load(String id) => _cache.putIfAbsent(id, () async {
        final a = await AssetEntity.fromId(id);
        return a?.thumbnailDataWithSize(const ThumbnailSize.square(120));
      });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: SizedBox(
        width: 34,
        height: 34,
        child: Stack(fit: StackFit.expand, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(7),
            child: FutureBuilder<Uint8List?>(
              future: _load(id),
              builder: (_, snap) => snap.data == null
                  ? const ColoredBox(color: Color(0xFFFED7AA))
                  : Image.memory(snap.data!, fit: BoxFit.cover, gaplessPlayback: true),
            ),
          ),
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              padding: const EdgeInsets.all(1.5),
              decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
              child: Icon(stateIcon(state), size: 11, color: stateColour(state)),
            ),
          ),
        ]),
      ),
    );
  }
}
