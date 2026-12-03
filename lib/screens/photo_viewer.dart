/// The full-screen photo, the way Google Photos does it.
///
/// This was the most-felt absence in the grid: tapping a photo did nothing at
/// all, which reads as the app being broken rather than unfinished.
///
/// WHAT MAKES IT FEEL RIGHT, mechanically
///   * Swipe between photos without leaving the screen, because a viewer you
///     have to back out of to see the next one is not a viewer.
///   * Pinch and double-tap to zoom, with the pan bounded to the image.
///   * Tap once to hide the controls. A photo with a toolbar across it is a
///     screenshot of an app; a photo alone is a photo.
///   * Full size here, thumbnails in the grid. The opposite of both is what
///     runs a phone out of memory.
///   * Details are fetched for the ONE photo on screen, never for the page —
///     _detail on the server exists for exactly this reason.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart'; // SystemUiOverlayStyle for the viewer
import 'package:photo_view/photo_view.dart';
import 'package:photo_view/photo_view_gallery.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../sharing.dart';
import '../widgets/pill.dart';
import '../widgets/video_page.dart';
import '../theme.dart';
import '../thumb_cache.dart';
import '../widgets/progressive_photo.dart';
import '../dates.dart';
import '../session.dart';
import 'gallery_screen.dart' show Photo;
import 'photo_editor.dart';
import 'video_trim.dart';
import 'gallery_screen.dart';

class PhotoViewer extends StatefulWidget {
  const PhotoViewer({
    super.key,
    required this.photos,
    required this.initialIndex,
    this.onChanged,
  });

  final List<Photo> photos;
  final int initialIndex;

  /// Called when a photo is favourited or trashed, so the grid behind can catch
  /// up rather than showing a star that is no longer true.
  final VoidCallback? onChanged;

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  late PageController _pages;
  late int _index;
  late List<Photo> _photos;
  bool _chrome = true;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    _photos = List.of(widget.photos);
    _pages = PageController(initialPage: _index);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _warmNeighbours(_index);
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  String _full(Photo p) {
    final base = context.read<Session>().baseUrl ?? '';
    return p.url.startsWith('http') ? p.url : '$base${p.url}';
  }

  /// Start fetching the photos either side of [i], so a swipe lands on a
  /// picture that is already there. Photos only — a video's file is streamed
  /// by its player, and pulling a whole clip ahead "just in case" would spend
  /// the data a swipe past it never needed.
  void _warmNeighbours(int i) {
    for (final j in [i + 1, i - 1]) {
      if (j < 0 || j >= _photos.length || _photos[j].isVideo) continue;
      precacheImage(NetworkImage(_full(_photos[j])), context,
          onError: (_, _) {});
    }
  }

  /// The video's still, shown behind the player the instant it opens so a slow
  /// load reads as "loading this clip" rather than a black rectangle.
  String _fullThumb(Photo p) {
    if (p.thumbUrl.isEmpty) return '';
    final base = context.read<Session>().baseUrl ?? '';
    return p.thumbUrl.startsWith('http') ? p.thumbUrl : '$base${p.thumbUrl}';
  }

  Future<void> _toggleFavourite() async {
    final p = _photos[_index];
    // Flipped on screen first: the server is a round trip away and a star that
    // waits for it feels broken. Put back if the call fails.
    setState(() => _photos[_index] = p.copyWith(isFavourite: !p.isFavourite));
    try {
      await context.read<Session>().api.post('/api/gallery/${p.id}/favourite');
      widget.onChanged?.call();
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _photos[_index] = p);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _trash() async {
    final p = _photos[_index];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Move to trash?'),
        content: const Text(
          'It stays in the trash on your computer until you empty it, and it '
          'is still on this phone either way.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Move to trash'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<Session>().api.delete('/api/gallery/${p.id}');
      widget.onChanged?.call();
      if (!mounted) return;
      setState(() {
        _photos.removeAt(_index);
        if (_index >= _photos.length) _index = _photos.length - 1;
      });
      if (_photos.isEmpty && mounted) Navigator.pop(context);
    } on ApiError catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  /// Out of the timeline, still in the library.
  ///
  /// NOT A BIN, and the wording has to carry that or nobody will use it: an
  /// archived photo keeps its albums, its faces and its search text, and the
  /// only thing it stops doing is appearing in the main grid. It is for the
  /// receipts, the screenshot of a wifi password, the twelve shots of a
  /// whiteboard — things worth keeping and not worth scrolling past daily.
  Future<void> _archive() async {
    final p = _photos[_index];
    final messenger = ScaffoldMessenger.of(context);
    try {
      await context.read<Session>().api.post(
        '/api/gallery/${p.id}/archive',
        const {},
      );
      widget.onChanged?.call();
      if (!mounted) return;
      // Removed from THIS viewer as well as from the grid behind: the photo
      // is no longer in the timeline these pages came from, and leaving it
      // swipeable would let somebody archive it twice.
      setState(() {
        _photos.removeAt(_index);
        if (_index >= _photos.length) _index = _photos.length - 1;
      });
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Archived — find it under Collections › Archive'),
        ),
      );
      if (_photos.isEmpty && mounted) Navigator.pop(context);
    } on ApiError catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.status == 404
                ? 'Your computer needs its SafeNest updated for this.'
                : e.message,
          ),
        ),
      );
    }
  }

  /// Crop, rotate, filter or draw on it — or, for a video, trim it.
  ///
  /// The editor returns the UPDATED item, and the viewer swaps it in rather
  /// than waiting for the grid behind to reload: the media URL keeps the same
  /// filename after an edit, so without a fresh one the browser-side cache
  /// would show the old picture and Save would appear to have done nothing.
  Future<void> _edit() async {
    final p = _photos[_index];
    final updated = await Navigator.of(context).push<Object?>(
      MaterialPageRoute(
        builder: (_) => p.isVideo
            ? VideoTrimScreen(
                api: context.read<Session>().api,
                photoId: p.id,
                videoUrl: _abs(p.url),
                durationMs: p.durationMs ?? 0,
                initial: p.edit,
              )
            : PhotoEditorScreen(
                api: context.read<Session>().api,
                photoId: p.id,
                imageUrl: _abs(p.url),
                initial: p.edit,
              ),
      ),
    );
    if (updated is! Map || !mounted) return;
    final fresh = Photo.fromJson(updated.cast<String, dynamic>());
    setState(() => _photos[_index] = fresh);
    widget.onChanged?.call();
  }

  String _abs(String u) =>
      u.startsWith('http') ? u : '${context.read<Session>().baseUrl ?? ''}$u';

  /// Send this photo out of the app.
  ///
  /// The ORIGINAL, not the thumbnail: somebody sharing a photo means the photo.
  /// The bytes are fetched with the session token and shared as a file — never
  /// the signed URL, which would lapse before the recipient opened it and would
  /// put an address for a private machine into a chat thread.
  Future<void> _share() async {
    final p = _photos[_index];
    final messenger = ScaffoldMessenger.of(context);
    final api = context.read<Session>().api;
    messenger.showSnackBar(const SnackBar(content: Text('Preparing…')));
    final problem = await shareFromServer(
      api,
      items: [(path: p.url, name: 'photo.jpg')],
    );
    if (problem != null && mounted) {
      messenger.showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  Future<void> _info() async {
    final p = _photos[_index];
    Map<String, dynamic>? d;
    try {
      final r = await context.read<Session>().api.get(
        '/api/gallery/${p.id}/info',
      );
      if (r is Map) d = Map<String, dynamic>.from(r);
    } on ApiError {
      // A details sheet that cannot load is not worth an error over the photo.
    }
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) =>
          _InfoSheet(detail: d, photo: p, api: context.read<Session>().api),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_photos.isEmpty) return const SizedBox.shrink();
    final p = _photos[_index];

    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: _chrome
          ? AppBar(
              // TRANSPARENT, with the scrim painted in the body below, so the
              // gradient can fade out BELOW the toolbar instead of stopping
              // dead at its edge. A flat bar ends in a visible horizontal line
              // across the photograph.
              backgroundColor: Colors.transparent,
              elevation: 0,
              scrolledUnderElevation: 0,

              // EVERY COLOUR HERE IS SET EXPLICITLY, AND THAT IS THE BUG FIX.
              //
              // Reported as "the back button is not visible properly", and it
              // was invisible rather than faint. This bar used to say
              // `foregroundColor: Colors.white` and nothing else, which looks
              // like it should colour the back arrow and does not:
              // AppBarTheme.iconTheme BEATS a widget's foregroundColor in
              // Flutter's resolution order, and theme.dart sets iconTheme
              // unconditionally for both skins. So on Classic the arrow came
              // out `ink` — near-black — drawn over a photograph, and the date
              // beside it the same, because AppBarTheme.titleTextStyle wins
              // over foregroundColor in exactly the same way.
              //
              // The bottom action row never had this problem, which is the
              // clearest evidence for the diagnosis: it hardcodes
              // Colors.white on each Icon and Text, so it was legible the
              // whole time while the one control that leaned on the theme was
              // not. Do not "tidy" these back into foregroundColor.
              iconTheme: const IconThemeData(color: Colors.white),
              actionsIconTheme: const IconThemeData(color: Colors.white),
              titleTextStyle: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),

              // The viewer is black whatever the app's theme is, so the clock
              // and battery must be light. Classic leaves this null in
              // theme.dart, which lets Flutter derive it from the bar's
              // background — and a transparent background is not something it
              // can derive anything useful from.
              systemOverlayStyle: SystemUiOverlayStyle.light,

              // Vivid gives app bars a rounded bottom in theme.dart. Over a
              // photograph that would clip two notches out of the scrim, so
              // this bar opts out rather than inheriting it.
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.zero,
              ),

              title: Text(fmtDate(p.takenAt)),
            )
          : null,
      body: Stack(
        children: [
          PhotoViewGallery.builder(
            pageController: _pages,
            itemCount: _photos.length,
            onPageChanged: (i) {
              setState(() => _index = i);
              _warmNeighbours(i);
            },
            backgroundDecoration: const BoxDecoration(color: Colors.black),
            loadingBuilder: (context, event) =>
                const Center(child: CircularProgressIndicator()),
            builder: (ctx, i) {
              // A video gets a player instead of a zoomable image, in the same
              // page of the same gallery — swiping still carries on into the
              // photos either side of it. `customChild` rather than a separate
              // screen, so a video is an item in the library rather than
              // somewhere you get sent.
              if (_photos[i].isVideo) {
                return PhotoViewGalleryPageOptions.customChild(
                  child: VideoPage(
                    url: _full(_photos[i]),
                    poster: _fullThumb(_photos[i]),
                  ),
                  // Zoom off: the pinch belongs to the player's own frame, and
                  // a scaled video surface is where playback stutters.
                  minScale: PhotoViewComputedScale.contained,
                  maxScale: PhotoViewComputedScale.contained,
                  heroAttributes: PhotoViewHeroAttributes(tag: _photos[i].id),
                );
              }
              // THE THUMBNAIL FIRST, THE PHOTO WHEN IT ARRIVES — as Google
              // Photos does. The original can be several megabytes through
              // the tunnel; the thumbnail is already on the phone (the grid
              // saved it, thumb_cache.dart), so the photo appears at once,
              // soft, and sharpens in place instead of a spinner on black.
              return PhotoViewGalleryPageOptions.customChild(
                child: ProgressivePhoto(
                  thumb: _photos[i].thumbUrl.isEmpty
                      ? null
                      : ThumbImage(
                          thumbCacheKey(_photos[i].thumbUrl,
                              edit: _photos[i].edit),
                          _fullThumb(_photos[i]),
                        ),
                  full: NetworkImage(_full(_photos[i])),
                ),
                // Bounded so a photo cannot be flung off screen and lost, and
                // covered at 4x which is enough to read a document photographed
                // on a phone.
                minScale: PhotoViewComputedScale.contained,
                maxScale: PhotoViewComputedScale.covered * 4,
                heroAttributes: PhotoViewHeroAttributes(tag: _photos[i].id),
                onTapUp: (context, details, value) =>
                    setState(() => _chrome = !_chrome),
              );
            },
          ),
          // THE TOP SCRIM — what makes white chrome readable on a WHITE photo.
          //
          // White icons alone are not enough: a scanned document, a snow or sky
          // shot, or a bright selfie leaves a white arrow on near-white pixels.
          // The old flat `Colors.black38` bar was too weak to help, being only
          // a light tint. A gradient is what Google Photos uses and it is the
          // right shape for the job — strongest behind the arrow and the date,
          // gone by the time it clears the toolbar, so it darkens the chrome
          // without putting a grey band across the picture.
          //
          // It lives in the body rather than the bar's flexibleSpace so it can
          // extend PAST the bar and fade out; in flexibleSpace it would be
          // clipped to the bar and end in a hard line.
          if (_chrome)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: MediaQuery.of(context).padding.top + kToolbarHeight + 28,
              child: const IgnorePointer(
                // Taps belong to the photo underneath — this is paint, not a
                // surface. Without this, the top of every photograph stops
                // responding to the tap that hides the chrome.
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x8C000000), Color(0x00000000)],
                    ),
                  ),
                ),
              ),
            ),
          // BOLD+: a white panel with the date and six coloured action tiles,
          // as on the canvas's Photo viewer. Same six actions, same handlers.
          if (_chrome && context.skin.isBold)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                key: const ValueKey('bold-viewer-panel'),
                padding: EdgeInsets.fromLTRB(
                  14,
                  10,
                  14,
                  MediaQuery.of(context).padding.bottom + 12,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(26),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 40,
                      height: 5,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.outlineVariant,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (p.takenAt != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12, left: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                fmtDateTime(p.takenAt!),
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.cloud_done_outlined,
                              size: 18,
                              color: kModuleColours['documents'],
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Backed up',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: kModuleColours['documents'],
                              ),
                            ),
                          ],
                        ),
                      ),
                    Row(
                      children: [
                        _BoldAction(
                          icon: p.isFavourite ? Icons.star : Icons.star_border,
                          label: 'Favourite',
                          colour: kWarn,
                          onTap: _toggleFavourite,
                        ),
                        _BoldAction(
                          icon: Icons.ios_share,
                          label: 'Share',
                          colour: kModuleColours['gallery']!,
                          onTap: _share,
                        ),
                        _BoldAction(
                          icon: p.isVideo ? Icons.content_cut : Icons.tune,
                          label: p.isVideo ? 'Trim' : 'Edit',
                          colour: kModuleColours['reminders']!,
                          onTap: _edit,
                        ),
                        _BoldAction(
                          icon: Icons.info_outline,
                          label: 'Details',
                          colour: kModuleColours['vault']!,
                          onTap: _info,
                        ),
                        _BoldAction(
                          icon: Icons.archive_outlined,
                          label: 'Archive',
                          colour: kModuleColours['todos']!,
                          onTap: _archive,
                        ),
                        _BoldAction(
                          icon: Icons.delete_outline,
                          label: 'Delete',
                          colour: kDanger,
                          onTap: _trash,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            )
          else if (_chrome)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                color: Colors.black38,
                padding: EdgeInsets.only(
                  bottom: MediaQuery.of(context).padding.bottom + 6,
                  top: 6,
                ),
                // SIX ACTIONS, ONE PHONE. Laid out with spaceEvenly and their
                // natural widths, these came to 623pt against a 390pt screen
                // and overflowed by 233 — a yellow-and-black stripe across the
                // bottom of every photograph, at every width the app ships
                // into. Each one takes an equal share now, and its label
                // shrinks to fit rather than pushing its neighbours off.
                child: Row(
                  children: [
                    Expanded(
                      child: _Action(
                        icon: p.isFavourite ? Icons.star : Icons.star_border,
                        label: 'Favourite',
                        active: p.isFavourite,
                        onTap: _toggleFavourite,
                      ),
                    ),
                    Expanded(
                      child: _Action(
                        icon: Icons.ios_share,
                        label: 'Share',
                        onTap: _share,
                      ),
                    ),
                    Expanded(
                      child: _Action(
                        icon: p.isVideo ? Icons.content_cut : Icons.tune,
                        label: p.isVideo ? 'Trim' : 'Edit',
                        onTap: _edit,
                      ),
                    ),
                    Expanded(
                      child: _Action(
                        icon: Icons.archive_outlined,
                        label: 'Archive',
                        onTap: _archive,
                      ),
                    ),
                    Expanded(
                      child: _Action(
                        icon: Icons.info_outline,
                        label: 'Details',
                        onTap: _info,
                      ),
                    ),
                    Expanded(
                      child: _Action(
                        icon: Icons.delete_outline,
                        label: 'Trash',
                        onTap: _trash,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// One coloured action tile in the Bold+ viewer panel.
class _BoldAction extends StatelessWidget {
  const _BoldAction({
    required this.icon,
    required this.label,
    required this.colour,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color colour;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Expanded(
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: colour.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Icon(icon, color: colour, size: 22),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.fade,
              textScaler: TextScaler.noScaling,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Action extends StatelessWidget {
  const _Action({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colour = active ? Colors.amber : Colors.white;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: colour),
            const SizedBox(height: 4),
            // An equal share of a 320pt screen is 53pt, and "Favourite" does
            // not fit that at 11pt. Shrunk rather than ellipsised: "Favour…"
            // under a star tells you less than a smaller word that is whole.
            Text(
              label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.fade,
              textScaler: TextScaler.noScaling,
              style: TextStyle(color: colour, fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }
}

/// What the server knows about one photo.
///
/// THE BUG THIS REPLACES: /api/gallery/{id}/info answers
/// `{photo: {...}, albums: [...], people: [...]}`, and this read `d['width']`,
/// `d['orig_name']` and the rest straight off the TOP level — one level above
/// where they live. Every lookup returned null, so `rows` was always empty and
/// every photo in the app reported "Nothing recorded for this photo."
///
/// It also threw away the two things the endpoint returns that nothing else in
/// the app can tell you: which albums a photo is in, and who is in it.
class _InfoSheet extends StatefulWidget {
  const _InfoSheet({
    required this.detail,
    required this.photo,
    required this.api,
  });
  final Map<String, dynamic>? detail;
  final Photo photo;
  final Api api;

  @override
  State<_InfoSheet> createState() => _InfoSheetState();
}

class _InfoSheetState extends State<_InfoSheet> {
  Photo get photo => widget.photo;
  Map<String, dynamic>? get detail => widget.detail;

  /// Who is in the photo, as this sheet currently believes it.
  ///
  /// Held locally rather than re-read from `detail` because tagging somebody
  /// has to show on the pill row at once. Round-tripping /info after every tag
  /// would be a spinner between a tap and its result, and this is a list of
  /// names — the server's answer cannot differ from what was just sent.
  List<Map<String, dynamic>>? _people;

  List<Map<String, dynamic>> get people {
    final cached = _people;
    if (cached != null) return cached;
    final root = detail ?? const <String, dynamic>{};
    return _people = [
      for (final e in ((root['people'] as List?) ?? const []))
        Map<String, dynamic>.from(e as Map),
    ];
  }

  /// Say who this is — an existing person, or somebody new.
  ///
  /// WHY TAGGING BY HAND EXISTS AT ALL when faces are found automatically: the
  /// automatic pass only ever sees faces it can detect. A photo taken from
  /// behind, a child asleep, somebody at the far edge of a group — those are
  /// in nobody's group and never will be, and until now there was no way to
  /// say so. It is also the only way to attach a person to a photo that has
  /// no face in it at all.
  Future<void> _tag() async {
    final messenger = ScaffoldMessenger.of(context);
    List<Map<String, dynamic>> known = const [];
    try {
      final r = await widget.api.get('/api/people');
      known = [
        for (final e in ((r as Map)['people'] as List? ?? const []))
          Map<String, dynamic>.from(e as Map),
      ];
    } on ApiError {
      // An empty list still lets a NEW name be typed, which is the case that
      // matters on a library nobody has named anybody in yet.
    }
    if (!mounted) return;

    final taken = {for (final p in people) (p['id'] as num?)?.toInt()};
    final choice = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _PersonPicker(
        people: [
          for (final p in known)
            if (!taken.contains((p['id'] as num?)?.toInt())) p,
        ],
      ),
    );
    if (choice == null || !mounted) return;

    try {
      final r = await widget.api.post('/api/gallery/${photo.id}/tag', choice);
      final m = r is Map ? r : const {};
      if (!mounted) return;
      setState(
        () => people.add({
          'id': (m['person_id'] as num?)?.toInt(),
          'name': '${m['name'] ?? choice['name'] ?? 'Someone'}',
        }),
      );
    } on ApiError catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.status == 404
                ? 'Your computer needs its SafeNest updated for this.'
                : e.message,
          ),
        ),
      );
    }
  }

  /// Take a name off this photo.
  ///
  /// It removes the LINK between this photo and that person — not the person,
  /// and not the photo. The wording has to carry that, because "remove" next
  /// to somebody's name reads as deleting them from the library.
  Future<void> _untag(Map<String, dynamic> person) async {
    final id = (person['id'] as num?)?.toInt();
    if (id == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${person['name'] ?? 'them'} from this photo?'),
        content: const Text(
          'Only this photo stops being theirs. They stay in People, and '
          'every other photo of them is untouched.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.api.post('/api/gallery/${photo.id}/untag', {
        'person_id': id,
      });
      if (!mounted) return;
      setState(
        () => people.removeWhere((p) => (p['id'] as num?)?.toInt() == id),
      );
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  String _size(dynamic b) {
    final n = b is num ? b.toDouble() : double.tryParse('${b ?? ''}');
    if (n == null || n == 0) return '';
    if (n < 1024 * 1024) return '${(n / 1024).round()} KB';
    return '${(n / 1048576).toStringAsFixed(1)} MB';
  }

  String _coord(dynamic lat, dynamic lon) {
    final a = lat is num ? lat.toDouble() : double.tryParse('${lat ?? ''}');
    final o = lon is num ? lon.toDouble() : double.tryParse('${lon ?? ''}');
    if (a == null || o == null) return '';
    final ns = a >= 0 ? 'N' : 'S';
    final ew = o >= 0 ? 'E' : 'W';
    return '${a.abs().toStringAsFixed(4)}° $ns, ${o.abs().toStringAsFixed(4)}° $ew';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final root = detail ?? const <String, dynamic>{};

    // The photo's own fields are NESTED. Falling back to the root keeps this
    // working if the endpoint is ever flattened.
    final d = root['photo'] is Map
        ? Map<String, dynamic>.from(root['photo'] as Map)
        : root;
    final albums = (root['albums'] as List?) ?? const [];
    final people = (root['people'] as List?) ?? const [];

    final where = _coord(d['lat'], d['lon']);
    final rows = <List<String>>[
      if (d['orig_name'] != null) ['Name', '${d['orig_name']}'],
      if (photo.takenAt != null) ['Taken', fmtDate(photo.takenAt)],
      if (d['width'] != null && d['height'] != null)
        [
          'Dimensions',
          '${d['width']} × ${d['height']}'
              '${d['megapixels'] != null ? '  (${d['megapixels']} MP)' : ''}',
        ],
      if (_size(d['size_bytes']).isNotEmpty)
        ['On disk', _size(d['size_bytes'])],
      if (d['camera'] != null) ['Camera', '${d['camera']}'],
      if (d['lens'] != null) ['Lens', '${d['lens']}'],
      if (where.isNotEmpty) ['Where', where],
      // Date AND time: "when did this reach my computer" is a question about a
      // moment, and it is usually asked right after a backup run.
      if (d['uploaded_at'] != null)
        ['Backed up', fmtDateTime(parseDate('${d['uploaded_at']}'))],
    ];

    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
      children: [
        Text('Details', style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        if (rows.isEmpty)
          const Text('Nothing recorded for this photo.')
        else
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 96,
                    child: Text(r[0], style: theme.textTheme.bodySmall),
                  ),
                  Expanded(child: Text(r[1])),
                ],
              ),
            ),

        // Which albums it is in — nothing else in the app can answer this, and
        // it is how you find out you already filed a photo somewhere.
        if (albums.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('In albums', style: theme.textTheme.bodySmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final a in albums)
                Pill(
                  '${(a as Map)['name'] ?? 'Album'}',
                  colour: kModuleColours['gallery'],
                  icon: Icons.photo_album_outlined,
                ),
            ],
          ),
        ],

        // ALWAYS shown, even with nobody in it — this is the only way to say
        // who is in a photograph the face finder missed, and a section that
        // appears only once somebody is already tagged can never be the place
        // the first tag is made.
        const SizedBox(height: 16),
        Text('People', style: theme.textTheme.bodySmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final pr in people)
              InputChip(
                avatar: const Icon(Icons.person_outline, size: 17),
                label: Text('${pr['name'] ?? 'Someone'}'),
                onDeleted: () => _untag(pr),
                deleteIcon: const Icon(Icons.close, size: 16),
                tooltip: 'Remove from this photo',
              ),
            ActionChip(
              avatar: const Icon(Icons.person_add_alt, size: 17),
              label: const Text('Add someone'),
              onPressed: _tag,
            ),
          ],
        ),

        const SizedBox(height: 16),
        Text(
          'This photo is stored on your own computer.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// Choose who is in a photo: somebody already known, or a new name.
///
/// THE NEW NAME COMES FIRST and is always available, because the common case
/// for hand-tagging is exactly the person the face finder has never seen — a
/// photo taken from behind, or somebody who appears once. A picker that only
/// offers existing people cannot serve that case at all.
///
/// The server takes either shape at the same endpoint: `{person_id}` picks
/// somebody known, `{name}` finds them by name or creates them. So this
/// returns whichever the person chose and lets the server reconcile it — which
/// also means typing a name that already exists attaches to that person
/// instead of making a second one with the same name.
class _PersonPicker extends StatefulWidget {
  const _PersonPicker({required this.people});
  final List<Map<String, dynamic>> people;

  @override
  State<_PersonPicker> createState() => _PersonPickerState();
}

class _PersonPickerState extends State<_PersonPicker> {
  final _name = TextEditingController();
  String _filter = '';

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool _isPlaceholder(String n) =>
      RegExp(r'^Person\s*\d+$', caseSensitive: false).hasMatch(n);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final q = _filter.trim().toLowerCase();
    final shown = [
      for (final p in widget.people)
        if (q.isEmpty || '${p['name'] ?? ''}'.toLowerCase().contains(q)) p,
    ];
    final typed = _name.text.trim();

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Who is in this photo?',
              style: theme.textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Name',
              hintText: 'Type a name, or pick somebody below',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (v) => setState(() => _filter = v),
            onSubmitted: (v) {
              if (v.trim().isNotEmpty) {
                Navigator.pop(context, {'name': v.trim()});
              }
            },
          ),
          if (typed.isNotEmpty &&
              !shown.any(
                (p) =>
                    '${p['name'] ?? ''}'.toLowerCase() == typed.toLowerCase(),
              ))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const CircleAvatar(child: Icon(Icons.person_add_alt)),
              title: Text(
                'Add “$typed”',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text('Somebody new'),
              onTap: () => Navigator.pop(context, {'name': typed}),
            ),
          if (shown.isNotEmpty) ...[
            const Divider(),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: shown.length,
                itemBuilder: (ctx, i) {
                  final p = shown[i];
                  final name = '${p['name'] ?? ''}'.trim();
                  final placeholder = name.isEmpty || _isPlaceholder(name);
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const CircleAvatar(child: Icon(Icons.person)),
                    // An unnamed cluster is still worth offering — tagging a
                    // photo to it is a perfectly good way to say "this is that
                    // one" before deciding what to call them.
                    title: Text(placeholder ? 'Unnamed person' : name),
                    subtitle: Text('${p['count'] ?? 0} photos'),
                    onTap: () => Navigator.pop(ctx, {
                      'person_id': (p['id'] as num?)?.toInt(),
                    }),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}
