/// Collections — everything in the library that is not the one big grid.
///
/// It replaces three separate tabs (Albums, People, Memories) with the shape
/// Google Photos uses, and the reason is not imitation. Three tabs meant three
/// places to look and no way to see that any of them had anything in them; the
/// Places grouping, favourites and the bin had no tab left to be in at all and
/// so were simply unreachable. One screen that STATES what it holds — "24
/// people", "2 albums", "100 photos with a location" — is the difference
/// between a feature existing and a feature being found.
///
/// EVERY COUNT IS REAL. A tile that says nothing about how much is behind it
/// invites a tap that lands on an empty screen, and the tile for something
/// this library genuinely has none of is hidden rather than shown empty.
///
/// Nothing here is a new kind of screen: a collection opens the same
/// `CollectionScreen` grid an album opens, because to the person looking they
/// are the same thing.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../modules.dart';
import '../widgets/owned_controllers.dart';
import '../widgets/storage_hero.dart';
import '../widgets/backed_up_grid.dart';
import 'storage_screen.dart';
import '../session.dart';
import '../widgets/face_circle.dart';
import 'suggestions_strip.dart';
import '../theme.dart';
import 'documents_screen.dart';
import 'library_tabs.dart';
import 'people_photos_screen.dart';
import 'labels_screen.dart';
import 'places_screen.dart';
import 'trash_screen.dart';
import 'cleanup_screen.dart';

class CollectionsHome extends StatefulWidget {
  const CollectionsHome({super.key});
  @override
  State<CollectionsHome> createState() => CollectionsHomeState();
}

class CollectionsHomeState extends State<CollectionsHome> {
  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _people = [];
  List<Map<String, dynamic>> _albums = [];

  int _favourites = 0;
  int _screenshots = 0;
  int _trash = 0;
  int _memories = 0;
  int _total = 0;
  int _archived = 0;

  // ── WHAT IS ON THE COMPUTER ──────────────────────────────────────────
  //
  // Moved here from the Photos tab on 19 October. That tab is the page the
  // app opens on, and Google Photos opens on photographs — not on a figure
  // about a disk. A library's counts belong with the library, which is this
  // screen, and it is one tap away.
  /// Asked for once per visit: the figure is a header, not a live reading,
  /// and re-fetching it on every rebuild would be a request per frame.
  bool _storageAsked = false;

  int _usedBytes = 0;
  int _freeBytes = 0;
  bool _storageLoading = true;

  /// True when the figures on screen are the last ones we were told rather than
  /// current. Said out loud in the panel: a storage number that is quietly
  /// three days old is worse than one that admits it.
  bool _storageStale = false;

  Map<String, dynamic> _counts = const {};

  String get _heroCaption {
    if (_counts.isEmpty) return '';
    final bits = <String>[];
    for (final (key, one, many) in const [
      ('photos', 'photo', 'photos'),
      ('videos', 'video', 'videos'),
      ('documents', 'document', 'documents'),
    ]) {
      final n = (_counts[key] as num?)?.toInt() ?? 0;
      if (n > 0) bits.add('$n ${n == 1 ? one : many}');
    }
    return bits.join(' · ');
  }

  /// Everything SafeNest is holding, as tiles.
  ///
  /// Every one of them goes somewhere. A tile that is decoration on a screen
  /// full of tappable things is a tile people tap twice and then stop trusting.
  List<BackedUp> _backedUp(BuildContext context) {
    int? n(String key) =>
        _storageLoading ? null : ((_counts[key] as num?)?.toInt() ?? 0);
    void open(Widget page) => Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => page));

    return [
      BackedUp(
        key: 'photos',
        label: 'Photos',
        icon: Icons.photo_library_outlined,
        colour: kModuleColours['gallery']!,
        count: n('photos'),
        // Opens the filtered grid rather than flipping a filter on a screen
        // that is no longer this one: these tiles used to live ON the photo
        // grid, where setting _mediaKind was the whole job.
        onTap: () => open(const CollectionScreen(
            title: 'Photos', path: '/api/gallery?kind=photos')),
      ),
      BackedUp(
        key: 'videos',
        label: 'Videos',
        icon: Icons.videocam_outlined,
        colour: const Color(0xFFEF4444),
        count: n('videos'),
        onTap: () => open(const CollectionScreen(
            title: 'Videos', path: '/api/gallery?kind=videos')),
      ),
      BackedUp(
        key: 'documents',
        label: moduleName('documents'),
        icon: Icons.folder_outlined,
        colour: kModuleColours['documents']!,
        count: n('documents'),
        onTap: () => open(const DocumentsScreen()),
      ),
      BackedUp(
        key: 'people',
        label: 'People',
        icon: Icons.people_alt_outlined,
        colour: const Color(0xFFD97706),
        count: n('people'),
        onTap: () => open(Scaffold(
          appBar: AppBar(title: const Text('People')),
          body: const PeopleTab(),
        )),
      ),
      BackedUp(
        key: 'places',
        label: 'Places',
        icon: Icons.place_outlined,
        colour: const Color(0xFF0D9488),
        count: n('places'),
        onTap: () => open(const PlacesScreen()),
      ),
      BackedUp(
        key: 'albums',
        label: 'Albums',
        icon: Icons.photo_album_outlined,
        colour: const Color(0xFF7C3AED),
        count: n('albums'),
        onTap: () => open(Scaffold(
          appBar: AppBar(title: const Text('Albums')),
          body: const AlbumsTab(),
        )),
      ),
    ];
  }
  Future<void> _loadStorage() async {
    if (_storageAsked) return;
    _storageAsked = true;
    try {
      final api = context.read<Session>().api;
      final r = await Future.wait([
        api.get('/api/system/storage'),
        api.get('/api/gallery/summary').catchError((_) => <String, dynamic>{}),
      ]);
      if (!mounted) return;
      final storage = (r[0] as Map).cast<String, dynamic>();
      final mine = (storage['mine'] as Map?)?.cast<String, dynamic>() ?? const {};
      setState(() {
        _usedBytes = ((mine['bytes'] ?? storage['bytes'] ?? 0) as num).toInt();
        // What is left on the drive comes to everyone now (older servers sent
        // it to admins only); without it the panel shows the used figure alone
        // rather than a bar against a total it has invented.
        final disk = (storage['disk'] as Map?)?.cast<String, dynamic>();
        _freeBytes = ((disk?['free'] ?? 0) as num).toInt();
        _counts = (r[1] as Map?)?.cast<String, dynamic>() ?? const {};
        _storageLoading = false;
        _storageStale = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _storageLoading = false;
          // Whatever was last read stays on screen, marked as last seen.
          _storageStale = _usedBytes > 0;
        });
      }
    }
  }
            // THE STORAGE PANEL AND WHAT IS BACKED UP, at the head of the grid.
            // The owner asked for a storage-led gallery and approved a mock
            // where the number leads and the photographs are below it. Putting
            // them in the SCROLL rather than above it is what makes that

  @override
  void initState() {
    super.initState();
    load();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadStorage());
  }

  /// Public so the tab above can refresh this after a backup adds photos —
  /// otherwise the counts are whatever they were when the app started, which
  /// is exactly the sort of quietly-stale number nobody thinks to distrust.
  Future<void> load() async {
    if (mounted) setState(() => _loading = _people.isEmpty && _albums.isEmpty);
    final api = context.read<Session>().api;

    // One round of concurrent reads rather than eight in sequence. They are
    // all counts, none depends on another, and on a phone connection the
    // difference is the screen appearing at once instead of filling in.
    Future<dynamic> safe(String path) async {
      try {
        return await api.get(path);
      } on ApiError {
        // One missing count must not blank the whole screen. An older server
        // has no /places at all, and the rest of Collections is still useful
        // on it.
        return null;
      }
    }

    try {
      final r = await Future.wait([
        // Repeat faces with a usable portrait, same as the People screen
        // itself opens on.
        safe('/api/people?min_photos=2&quality=1'),
        safe('/api/gallery/albums'),
        safe('/api/gallery?fav=1&limit=1'),
        safe('/api/gallery?kind=screenshots&limit=1'),
        safe('/api/gallery/places'),
        safe('/api/gallery/trash'),
        safe('/api/documents'),
        safe('/api/gallery/memories'),
        safe('/api/gallery?limit=1'),
        safe('/api/gallery?kind=videos&limit=1'),
        // Archived photos are OUT of the timeline and still in the library —
        // receipts, screenshots of a wifi password, the twelve shots of a
        // whiteboard. There was no way to reach them from the phone at all.
        safe('/api/gallery?archived=1&limit=1'),
      ]);
      if (!mounted) return;

      List<Map<String, dynamic>> listOf(dynamic d, String key) => [
            for (final x in (((d as Map?)?[key]) as List? ?? const []))
              Map<String, dynamic>.from(x as Map)
          ];
      int intOf(dynamic d, String key) => ((d as Map?)?[key] ?? 0) as int;

      setState(() {
        _people = listOf(r[0], 'people');
        _albums = listOf(r[1], 'albums');
        _favourites = intOf(r[2], 'total');
        _screenshots = intOf(r[3], 'total');
        _trash = ((r[5] as Map?)?['items'] as List? ?? const []).length;
        _memories = intOf(r[7], 'total');
        _total = intOf(r[8], 'total');
        _archived = intOf(r[10], 'total');
        _loading = false;
        _error = null;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  String _abs(String u) {
    if (u.isEmpty || u.startsWith('http')) return u;
    return '${context.read<Session>().baseUrl ?? ''}$u';
  }

  bool _isUnnamed(Map<String, dynamic> p) {
    final n = '${p['name'] ?? ''}'.trim();
    return n.isEmpty || RegExp(r'^Person\s*\d+$', caseSensitive: false).hasMatch(n);
  }

  void _open(Widget screen) {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => screen))
        .then((_) => load());
  }

  Future<void> _createAlbum() async {
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => OwnedControllers(builder: (ctx, cs) {
        final c = cs.first;
        return AlertDialog(
        title: const Text('New album'),
        content: TextField(
          controller: c,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Album name'),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: const Text('Create')),
        ],
      );
      }),
    );
    if (name == null || name.isEmpty || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      final d = await context
          .read<Session>()
          .api
          .post('/api/gallery/albums', {'name': name});
      final id = ((d as Map?)?['id']) as int?;
      await load();
      if (id == null || !mounted) return;
      // Straight into the new album. It is empty, and the screen says how to
      // fill it — creating one and being left on the list gives no clue that
      // anything happened at all.
      navigator
          .push(MaterialPageRoute(
            builder: (_) => CollectionScreen(
                title: name, path: '/api/gallery?album=$id', albumId: id),
          ))
          .then((_) => load());
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(onPressed: load, child: const Text('Try again')),
          ]),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: load,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          // What is on the computer, and what is backed up. These led the
          // Photos tab until the app started opening on it; they belong with
          // the library rather than in front of the photographs.
          StorageHero(
            usedBytes: _usedBytes,
            freeBytes: _freeBytes,
            caption: _heroCaption,
            loading: _storageLoading,
            unreachable: _storageStale,
            onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const StorageScreen())),
          ),
          _CountRail(items: _backedUp(context)),

          // Above the albums, because a suggestion is a thing to decide and
          // the sections below are things to browse. It draws nothing when
          // there is nothing to offer.
          SuggestionsStrip(
            api: context.read<Session>().api,
            onMade: load,
          ),
          if (_people.isNotEmpty) _peopleSection(),
          _albumsSection(),
          _collectionsSection(),
        ],
      ),
    );
  }

  // ------------------------------------------------------------- people ---

  Widget _peopleSection() {
    // Unnamed first, same order as the People screen. A face nobody has named
    // is the one piece of work this feature is actually asking for, and
    // burying it behind the ones already done is how it never gets done.
    final unnamed = _people.where(_isUnnamed).toList();
    final named = _people.where((p) => !_isUnnamed(p)).toList();
    final ordered = [...unnamed, ...named];
    final shown = ordered.take(12).toList();

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Header(
        title: 'People',
        note: unnamed.isEmpty
            ? '${_people.length} found'
            : '${unnamed.length} still to name',
        accent: unnamed.isNotEmpty,
        onSeeAll: () => _open(Scaffold(
            appBar: AppBar(title: const Text('People')),
            body: const PeopleTab())),
      ),
      SizedBox(
        height: 108,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          itemCount: shown.length,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (ctx, i) {
            final p = shown[i];
            final isUnnamed = _isUnnamed(p);
            return SizedBox(
              width: 72,
              child: GestureDetector(
                // A DEAD END BEFORE THIS. Tapping a face opened
                // /api/people/{id}/photos, which takes ONE id: no way to add a
                // second face, and nothing to suggest adding one was possible.
                // "Photos of Amma AND Appa" is the question people actually
                // ask, the server has always answered it, and nothing led
                // there. See people_photos_screen.dart.
                onTap: () => isUnnamed
                    ? _open(Scaffold(
                        appBar: AppBar(title: const Text('People')),
                        body: const PeopleTab()))
                    : _open(PeoplePhotosScreen(
                        people: _people,
                        startWith: (p['id'] as num).toInt())),
                child: Column(children: [
                  Stack(children: [
                    Container(
                      width: 66,
                      height: 66,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                        border: Border.all(
                            color: isUnnamed
                                ? kBrand.withValues(alpha: 0.55)
                                : Colors.transparent,
                            width: 2),
                      ),
                      clipBehavior: Clip.antiAlias,
                      // The face, not the middle of the photo it came from.
                      child: FaceCircle(
                        imageUrl: p['cover_url'] == null
                            ? null
                            : _abs('${p['cover_url']}'),
                        box: p['box'] is Map
                            ? (p['box'] as Map).cast<String, dynamic>()
                            : null,
                        size: 60,
                      ),
                    ),
                    if (isUnnamed)
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: const BoxDecoration(
                              color: kBrand, shape: BoxShape.circle),
                          child: const Icon(Icons.add,
                              size: 12, color: Colors.white),
                        ),
                      ),
                  ]),
                  const SizedBox(height: 6),
                  Text(isUnnamed ? 'Add a name' : '${p['name']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: isUnnamed ? kBrand : null)),
                ]),
              ),
            );
          },
        ),
      ),
      const SizedBox(height: 6),
    ]);
  }

  // ------------------------------------------------------------- albums ---

  Widget _albumsSection() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Header(
        title: 'Albums',
        note: _albums.isEmpty ? 'none yet' : '${_albums.length}',
        onSeeAll: _albums.isEmpty
            ? null
            : () => _open(Scaffold(
                appBar: AppBar(title: const Text('Albums')),
                body: const AlbumsTab())),
      ),
      SizedBox(
        height: 150,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          // The create tile is kept ONLY while there are no albums, where it
          // is the whole row and explains what the section is for. Once there
          // are albums it would be a cover-sized button sitting in front of
          // them, so the small "+" in the heading does that job instead.
          // Design B (18 Dec 2026): the New album tile always leads the row.
          itemCount: _albums.length + 1,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (ctx, i) {
            if (i == 0) {
              return InkWell(
                key: const ValueKey('album-new'),
                borderRadius: BorderRadius.circular(kRadius),
                onTap: _createAlbum,
                child: Container(
                  width: 118,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(kRadius),
                    border: Border.all(
                        color: kBrand.withValues(alpha: 0.45), width: 1.5),
                    color: kBrand.withValues(alpha: 0.06),
                  ),
                  child: const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.add_photo_alternate_outlined,
                            color: kBrand, size: 26),
                        SizedBox(height: 8),
                        Text('New album',
                            style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
                                color: kBrand)),
                      ]),
                ),
              );
            }
            final a = _albums[i - 1];
            final name = '${a['name'] ?? 'Album'}';
            return SizedBox(
              width: 118,
              child: InkWell(
                borderRadius: BorderRadius.circular(kRadius),
                onTap: () => _open(CollectionScreen(
                    title: name,
                    path: '/api/gallery?album=${a['id']}',
                    albumId: a['id'] as int?)),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(kRadius),
                          child: a['cover_url'] == null
                              ? Container(
                                  width: double.infinity,
                                  color: Theme.of(ctx)
                                      .colorScheme
                                      .surfaceContainerHighest,
                                  child: const Icon(Icons.photo_album_outlined))
                              : Image.network(_abs('${a['cover_url']}'),
                                  width: double.infinity,
                                  fit: BoxFit.cover,
                                  cacheWidth: 300,
                                  errorBuilder: (_, _, _) => Container(
                                      color: Theme.of(ctx)
                                          .colorScheme
                                          .surfaceContainerHighest,
                                      child: const Icon(
                                          Icons.photo_album_outlined))),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontWeight: FontWeight.w800, fontSize: 12.5)),
                      Text('${a['count'] ?? 0}',
                          style: Theme.of(ctx).textTheme.labelSmall),
                    ]),
              ),
            );
          },
        ),
      ),
      const SizedBox(height: 6),
    ]);
  }

  // -------------------------------------------------------- collections ---

  Widget _collectionsSection() {
    // Design B (18 Dec 2026): coloured lists. Videos, Places and Documents
    // are in the count rail above, so they are not repeated here.
    final collections = <_Item>[
      _Item(
        icon: Icons.favorite,
        colour: const Color(0xFFE5484D),
        title: 'Favourites',
        // Stays when empty: it is the one collection filled by hand, so it
        // has to be visible before anything is in it.
        sub: _favourites == 0 ? 'Tap the heart on a photo' : _items(_favourites, 'photo'),
        onTap: () => _open(const CollectionScreen(title: 'Favourites', path: '/api/gallery?fav=1')),
      ),
      _Item(
        icon: Icons.label_outline,
        colour: const Color(0xFF7C3AED),
        title: 'What is in them',
        sub: 'beach, chart, dog…',
        onTap: () => _open(const LabelsScreen()),
      ),
      if (_total > 0)
        _Item(
          icon: Icons.schedule,
          colour: kBrand,
          title: 'Recently added',
          // Newest BACKED UP, not newest taken: finding what just arrived.
          sub: _items(_total, 'photo'),
          onTap: () => _open(const CollectionScreen(title: 'Recently added', path: '/api/gallery?sort=added')),
        ),
      if (_archived > 0)
        _Item(
          icon: Icons.archive_outlined,
          colour: const Color(0xFF64748B),
          title: 'Archive',
          // Not a bin: archived photos keep albums, faces and search text;
          // they only leave the main grid.
          sub: _items(_archived, 'photo'),
          onTap: () => _open(const CollectionScreen(title: 'Archive', path: '/api/gallery?archived=1')),
        ),
      if (_screenshots > 0)
        _Item(
          icon: Icons.phone_iphone,
          colour: const Color(0xFF8B5CF6),
          title: 'Screenshots',
          sub: _items(_screenshots, 'screenshot'),
          onTap: () => _open(const CollectionScreen(title: 'Screenshots', path: '/api/gallery?kind=screenshots')),
        ),
      if (_memories > 0)
        _Item(
          icon: Icons.auto_awesome,
          colour: const Color(0xFFF59E0B),
          title: 'On this day',
          sub: _items(_memories, 'memory', 'memories'),
          onTap: () => _open(Scaffold(appBar: AppBar(title: const Text('On this day')), body: const MemoriesTab())),
        ),
    ];
    final tools = <_Item>[
      _Item(
        icon: Icons.cleaning_services_outlined,
        colour: const Color(0xFFF97316),
        title: 'Free up space',
        sub: 'Duplicate & look-alike photos',
        onTap: () => _open(const CleanupScreen()),
      ),
      _Item(
        icon: Icons.delete_outline,
        colour: const Color(0xFF64748B),
        title: 'Recently deleted',
        sub: _trash == 0 ? 'Nothing waiting' : '$_trash waiting',
        onTap: () => _open(const TrashScreen()),
      ),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const _Header(title: 'Collections'),
      _ItemList(items: collections),
      const _Header(title: 'Tools'),
      _ItemList(items: tools),
    ]);
  }

  static String _items(int n, String one, [String? many]) =>
      '$n ${n == 1 ? one : (many ?? '${one}s')}';
}

class _Header extends StatelessWidget {
  const _Header({required this.title, this.note, this.onSeeAll, this.accent = false});
  final String title;
  final String? note;
  final VoidCallback? onSeeAll;

  final bool accent;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 8, 10),
      child: Row(children: [
        Text(title,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        if (note != null) ...[
          const SizedBox(width: 8),
          // Flexible, because a long note beside a long title is how a Row
          // overflows — and an overflow is a runtime stripe, not a build error.
          Flexible(
            child: Text(note!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: accent ? FontWeight.w700 : FontWeight.w500,
                    color: accent
                        ? kBrand
                        : Theme.of(context).textTheme.labelSmall?.color)),
          ),
        ],
        const Spacer(),
        if (onSeeAll != null)
          TextButton(onPressed: onSeeAll, child: const Text('See all')),
      ]),
    );
  }
}

/// One row in a coloured list: a solid colour icon, title, note, chevron.
class _Item {
  const _Item({required this.icon, required this.colour, required this.title, required this.sub, required this.onTap});
  final IconData icon;
  final Color colour;
  final String title;
  final String sub;
  final VoidCallback onTap;
}

class _ItemList extends StatelessWidget {
  const _ItemList({required this.items});
  final List<_Item> items;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Material(
        color: cs.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 60, color: cs.outlineVariant.withValues(alpha: 0.5)),
            InkWell(
              key: ValueKey('coll-${items[i].title}'),
              onTap: items[i].onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                child: Row(children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: items[i].colour,
                      borderRadius: BorderRadius.circular(11),
                      boxShadow: [
                        BoxShadow(color: items[i].colour.withValues(alpha: 0.35), blurRadius: 8, offset: const Offset(0, 3)),
                      ],
                    ),
                    child: Icon(items[i].icon, size: 19, color: Colors.white),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(items[i].title,
                          maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                      const SizedBox(height: 1),
                      Text(items[i].sub,
                          maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall),
                    ]),
                  ),
                  Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
                ]),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

/// What is backed up, as a sideways row of colourful cards (design B).
class _CountRail extends StatelessWidget {
  const _CountRail({required this.items});
  final List<BackedUp> items;

  static Color _darker(Color c) {
    final h = HSLColor.fromColor(c);
    return h.withLightness((h.lightness - 0.16).clamp(0.0, 1.0)).toColor();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 112,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final it = items[i];
          return Material(
            key: ValueKey('rail-${it.key}'),
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: Ink(
              width: 100,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [it.colour, _darker(it.colour)],
                ),
              ),
              child: InkWell(
                onTap: it.onTap,
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(it.icon, color: Colors.white, size: 22),
                    const Spacer(),
                    Text(it.label,
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
                    Text(it.count == null ? '…' : _fmt(it.count!),
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 11.5)),
                  ]),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  static String _fmt(int n) {
    final s = '$n';
    final out = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) out.write(',');
      out.write(s[i]);
    }
    return out.toString();
  }
}
