/// The gallery, shaped like Google Photos.
///
/// WHAT "LIKE GOOGLE PHOTOS" ACTUALLY MEANS HERE, mechanically:
///
///   * Photos grouped by the day they were TAKEN, newest first, with a sticky
///     date header — not one flat grid. `taken_at` on the server already drives
///     this, and it is the EXIF date rather than the upload date, so a photo
///     scanned in years later still lands in the right month.
///   * A tight square grid that stays smooth over tens of thousands of items,
///     which means building a slice at a time and never the whole library.
///   * Thumbnails from the server's `/thumb` variant, never the full image. A
///     full-size 12MP photo per grid cell is how a gallery screen runs a phone
///     out of memory.
///
/// AND ONE THING GOOGLE PHOTOS DOES THAT THIS DELIBERATELY WILL NOT:
/// nothing here uploads by itself the moment you open the screen. The backup is
/// something the owner starts, or schedules. An app that quietly copies a
/// person's whole camera roll somewhere the moment it is launched is exactly
/// what people are right to be suspicious of, and this product's entire argument
/// is that it is not that.
library;

import 'dart:async';

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart'; // HapticFeedback on selection
// BoxHitTestResult and RenderMetaData, for finding which tile a drag is over.
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../dates.dart';
import '../grid_snapshot.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/face_circle.dart';
import '../widgets/people_strip.dart';
import '../sharing.dart';
import '../widgets/date_scrubber.dart';
import '../widgets/media_group.dart';
import '../widgets/selection_bar.dart';
import '../widgets/sn_name_dialog.dart' show showSnConfirm;
import '../widgets/sn_selection_bar.dart';
import '../widgets/photo_tile.dart';
import '../thumb_cache.dart';
import '../widgets/brand_button.dart';
import 'photo_viewer.dart';

class Photo {
  Photo(
    this.id,
    this.url,
    this.thumbUrl,
    this.takenAt,
    this.isFavourite, {
    this.isVideo = false,
    this.durationMs,
    this.edit,
  });
  final int id;

  /// Full size — for the viewer only. The grid must never load these.
  final String url;
  final String thumbUrl;
  final DateTime? takenAt;
  final bool isFavourite;

  /// A video, whose `thumbUrl` is a still taken from it. Everything else about
  /// it — trashing, albums, favourites, the signed URLs — is identical, which
  /// is why this is a flag rather than a second kind of object.
  final bool isVideo;
  final int? durationMs;

  /// The edit currently applied — crop, rotate, filter, markup, or a video's
  /// trim. Null for an untouched item.
  ///
  /// Carried so the editor can open with the sliders where they were left,
  /// and so the viewer can offer "Use original" ONLY when there is an
  /// original to go back to. A button that does nothing reads as a broken one.
  final Map<String, dynamic>? edit;

  /// "1:04". Blank when the server could not read a duration, which happens
  /// with some containers and is not worth showing a zero for.
  String get durationLabel {
    final ms = durationMs ?? 0;
    if (ms <= 0) return '';
    final total = (ms / 1000).round();
    final m = total ~/ 60, sec = total % 60;
    return '$m:${sec.toString().padLeft(2, '0')}';
  }

  Photo copyWith({bool? isFavourite}) => Photo(
    id,
    url,
    thumbUrl,
    takenAt,
    isFavourite ?? this.isFavourite,
    isVideo: isVideo,
    durationMs: durationMs,
    edit: edit,
  );

  static Photo fromJson(Map<String, dynamic> j) => Photo(
    j['id'] as int,
    (j['url'] ?? '') as String,
    (j['thumb_url'] ?? '') as String,
    DateTime.tryParse((j['taken_at'] ?? '') as String),
    (j['is_favourite'] ?? j['is_favorite'] ?? 0) == 1,
    isVideo: '${j['kind'] ?? 'photo'}' == 'video',
    durationMs: j['duration_ms'] is int ? j['duration_ms'] as int : null,
    edit: j['edit'] is Map ? (j['edit'] as Map).cast<String, dynamic>() : null,
  );
}

/// One day's photos, which is the unit the grid is built from.
class DayGroup {
  DayGroup(this.day, this.photos);
  final DateTime day;
  final List<Photo> photos;
}

/// What the grid is selecting, for whoever draws the app bar above it.
///
/// EMBEDDED, THE GRID DOES NOT OWN ITS APP BAR — PhotosHome does, and the
/// selection lives down here. Without something to carry the count upwards the
/// bar cannot become "3 selected ✕", which is most of what makes a selection
/// feel like Google Photos: the ordinary title just sits there while you pick.
///
/// Deliberately a notifier rather than a callback per action: the parent needs
/// to REBUILD when the count changes, not merely be told.
class GallerySelection extends ChangeNotifier {
  int _count = 0;
  int get count => _count;

  /// -1 means the grid is selecting with nothing picked yet, which is still a
  /// selection — the bar must appear, or the Select button would do nothing
  /// visible at all.
  bool get active => _count != 0;

  /// Filled in by the grid once it is mounted.
  VoidCallback? clear;
  VoidCallback? selectAll;

  void report(int n) {
    if (n == _count) return;
    _count = n;
    notifyListeners();
  }
}

/// The Photos header's way into the grid's options (Bold+ design A).
///
/// The search bar and the options button live in PhotosHome's blue header,
/// above the tab view, while the state they change — the query, the filters,
/// the order, the size — belongs to the grid. Same arrangement as
/// [GallerySelection]: the grid fills in [open] and reports what the button's
/// badge and the search hint need.
class GalleryOptions extends ChangeNotifier {
  VoidCallback? open;

  /// Load the grid again from the top. PhotosHome calls it on the way back
  /// from the backup screen: the grid is kept alive behind it, so without
  /// this a backup that just added 40 photos came back to "No photos here
  /// yet" until the app was restarted (seen on the emulator, 3 Dec 2026).
  VoidCallback? reload;
  bool _smart = false;
  int _active = 0;

  /// Smart search is on — the header's hint and icon change with it.
  bool get smart => _smart;

  /// How many filters are narrowing the grid, for the button's badge.
  int get active => _active;

  void report({required bool smart, required int active}) {
    if (smart == _smart && active == _active) return;
    _smart = smart;
    _active = active;
    notifyListeners();
  }
}

/// One of the big buttons at the foot of the options sheet.
class GalleryTool {
  const GalleryTool(this.icon, this.label, this.colour, this.onTap);
  final IconData icon;
  final String label;
  final Color colour;
  final VoidCallback onTap;
}

/// The tools as a row of big coloured buttons — the options sheet's footer,
/// and the whole of the Collections tab's ⋮ sheet.
class GalleryToolRow extends StatelessWidget {
  const GalleryToolRow({super.key, required this.tools, this.onBefore});
  final List<GalleryTool> tools;

  /// Run before a tool's own action — closing the sheet it sits in.
  final VoidCallback? onBefore;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final t in tools)
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () {
              onBefore?.call();
              t.onTap();
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      gradient: boldFill(t.colour),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(t.icon, color: Colors.white),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    t.label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
    ],
  );
}

class GalleryScreen extends StatefulWidget {
  const GalleryScreen({
    super.key,
    this.embedded = false,
    this.selection,
    this.header,
    this.searchController,
    this.options,
    this.tools = const [],
  });

  /// When set, the search box is drawn by the PARENT (the Photos header) and
  /// this grid only listens to it; the in-scroll search box and the row of
  /// view/filter/sort buttons are not drawn — they are in [options] instead.
  final TextEditingController? searchController;

  /// Filled in with a way to open the options sheet. See [GalleryOptions].
  final GalleryOptions? options;

  /// The buttons along the bottom of the options sheet.
  final List<GalleryTool> tools;

  /// Drawn at the top of the scroll, above the search box, and scrolled away
  /// with the photos — Bold+'s Memories row, which would otherwise hold a
  /// third of a small phone's height above a shrunken grid.
  final Widget? header;

  /// Inside PhotosHome's tab view the section already has an AppBar and tabs, so
  /// the grid must not draw a second one on top of them.
  final bool embedded;

  /// Set by PhotosHome so its app bar can show the count and clear it.
  final GallerySelection? selection;
  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen>
    with AutomaticKeepAliveClientMixin, TickerProviderStateMixin {
  @override
  bool get wantKeepAlive => true;

  static const _page = 150;

  final _scroll = ScrollController();
  late final TextEditingController _search =
      widget.searchController ?? TextEditingController();
  final List<Photo> _photos = [];
  int _total = 0;
  // How many of the library are videos — so the header can say "N photos · M
  // videos" instead of labelling a grid full of clips "photos". Only meaningful
  // (and only fetched) on the plain library view.
  int _videoTotal = 0;
  int _offset = 0;
  bool _loading = true;
  bool _more = false;
  bool _done = false;
  String? _error;

  // Typing must not become a request per keystroke; the committed term lags the
  // field by a beat, the same way the web app does it.
  String _query = '';
  bool _smart = false;
  bool _favesOnly = false;

  /// '' for everything, 'photos' or 'videos'. Mutually exclusive rather than
  /// two checkboxes: "neither" and "both" mean the same thing and offering
  /// four states for two answers is how a filter row becomes a puzzle.
  String _mediaKind = '';

  /// Which face the grid is narrowed to, and their name for the chip.
  ///
  /// WHY A FACE AND NOT A NAME. The text search already matches a person's
  /// name — and the clustering names nobody. It calls them "Person 3",
  /// "Person 12", and those are most of them, so "search by person" was
  /// reachable only for faces somebody had already gone and named. Tapping a
  /// face needs no name to exist.
  /// Which people the grid is narrowed to, and their names for the chips.
  ///
  /// A SET, because "photos of Amma AND Appa" is the question people actually
  /// ask — it is how you find the few pictures with both of your parents out
  /// of the hundreds with either. The server ANDs them for the same reason:
  /// choosing a second face must narrow the result, not widen it.
  ///
  /// The faces used to sit in a permanent strip across the top of this page,
  /// which spent a row of the screen on something most visits never use, and
  /// could only ever filter by one person. They live in the filter menu now,
  /// and in Collections, where the whole People screen already was.
  final Set<int> _personIds = <int>{};
  final Map<int, String> _personNames = <int, String>{};
  List<Map<String, dynamic>> _people = [];
  bool _peopleTried = false;

  String _labelFor(int id) {
    final n = (_personNames[id] ?? '').trim();
    return n.isEmpty || _placeholderName.hasMatch(n) ? 'Unnamed' : n;
  }

  void _togglePerson(Map<String, dynamic> person) {
    final id = (person['id'] as num?)?.toInt() ?? 0;
    if (id == 0) return;
    setState(() {
      if (!_personIds.remove(id)) {
        _personIds.add(id);
        _personNames[id] = '${person['name'] ?? ''}'.trim();
      }
    });
    _load(reset: true);
  }

  /// People whose NAME matches what is being typed.
  ///
  /// Only people somebody has actually named. "Person 12" is the clustering's
  /// own placeholder, and matching it would mean typing "person" produced a
  /// row of every unnamed face in the library — noise, dressed as an answer.
  static final _placeholderName = RegExp(
    r'^Person\s*\d+$',
    caseSensitive: false,
  );

  List<Map<String, dynamic>> get _namedMatches {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return [
      for (final p in _people)
        if (() {
          final n = '${p['name'] ?? ''}'.trim();
          return n.isNotEmpty &&
              !_placeholderName.hasMatch(n) &&
              n.toLowerCase().contains(q);
        }())
          p,
    ];
  }

  /// How the grid is ordered. 'newest' (default) is newest TAKEN first — the
  /// order every phone gallery opens on. 'oldest' is the reverse. 'added' is
  /// newest BACKED UP first, a genuinely different order: a photo scanned in
  /// years later sorts by its EXIF date everywhere else, so 'added' is the only
  /// way to see "what reached the computer most recently".
  String _sort = 'newest';
  bool get _oldestFirst => _sort == 'oldest';

  /// How many photos fit across. Changed by pinching.
  ///
  /// FIVE (the "small grid") is the default: a dense, find-it-fast view like
  /// Google Photos opens on, where more of the library is on screen at once. Two
  /// is for looking at pictures, three is the roomier phone-gallery look, and
  /// seven turns a year into a few flicks. Pinch changes it at any time.
  ///
  /// FOUR since Bold+ (2 Dec 2026): the design's grid, roomy enough to see
  /// each photo and dense enough to cover a day at a glance.
  static const _colChoices = [2, 3, 4, 5, 7];
  int _cols = 4;

  /// Days, Months or Years (the web's GroupSwitch), remembered between visits.
  MediaGroup _group = MediaGroup.day;

  /// Columns actually drawn: the pinch's choice, a size denser per step from
  /// days to months to years — a month or a year heads far more photos, and
  /// keeping day-sized tiles under it is how a year becomes a long scroll.
  int get _gridCols {
    final i = _colChoices.indexOf(_cols) + mediaGroupDensityStep(_group);
    return _colChoices[i.clamp(0, _colChoices.length - 1)];
  }

  void _setGroup(MediaGroup g) {
    if (g == _group) return;
    setState(() => _group = g);
    MediaGroupPref.save(g);
  }

  /// A one-per-row list instead of the grid — the "List" view. Pinch still works
  /// on the grid; this is the explicit alternative the view switcher offers.
  bool _listView = false;

  /// The column count when the current pinch began, so the gesture is measured
  /// from where it started rather than compounding each frame — without this a
  /// slow spread races from seven to two and back.
  int? _pinchFrom;

  /// The month a given fraction down the grid lands in.
  ///
  /// Worked out from the LOADED photos rather than from pixel offsets: the grid
  /// is many slivers of different heights with headers between them, so any
  /// arithmetic on scroll extent is approximate — but the list of photos in
  /// order is exact, and the fraction indexes straight into it.
  ///
  /// Only what has been fetched so far is in that list, which is honest: the
  /// rail cannot travel to a month the app has not loaded yet either.
  String _dateAtFraction(double f) {
    if (_photos.isEmpty) return '';
    final i = (f * (_photos.length - 1)).round().clamp(0, _photos.length - 1);
    final d = _photos[i].takenAt;
    if (d == null) return 'Undated';
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    // The year is what people are aiming for over a long library, so it is
    // always there — "Aug" alone is ambiguous across ten years of photos.
    return '${months[d.month - 1]} ${d.year}';
  }

  void _pinch(ScaleUpdateDetails d) {
    final from = _pinchFrom;
    if (from == null || d.pointerCount < 2) return;
    // Spreading (scale > 1) means fewer, bigger tiles.
    final steps = (math.log(d.scale) / math.ln2 * 1.6).round();
    final i = (_colChoices.indexOf(from) - steps).clamp(
      0,
      _colChoices.length - 1,
    );
    if (_colChoices[i] != _cols) {
      setState(() => _cols = _colChoices[i]);
    }
  }

  /// List / small / medium / large — an explicit alternative to the pinch gesture.
  /// ONE compact toolbar — view density, filters and Smart on a single line,
  /// instead of a full-width view rail, a filter row and a Smart chip stacked
  /// three deep before a single photo appeared. Pinch still changes density; this
  /// is the discoverable way to the same thing, kept small.
  Widget _toolbar() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final active = (_favesOnly ? 1 : 0) + (_mediaKind.isNotEmpty ? 1 : 0);

    Widget pill(Widget child, {Color? bg}) => Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg ?? cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
      ),
      child: child,
    );

    final viewIcon = _listView
        ? Icons.view_list
        : _cols >= 5
        ? Icons.grid_on
        : _cols == 2
        ? Icons.crop_square
        : Icons.grid_view;

    return Row(
      children: [
        // View density — options behind a tap rather than a four-button rail.
        PopupMenuButton<String>(
          tooltip: 'View',
          position: PopupMenuPosition.under,
          onSelected: (v) => setState(() {
            switch (v) {
              case 'list':
                _listView = true;
              case 'small':
                _listView = false;
                _cols = 5;
              case 'medium':
                _listView = false;
                _cols = 3;
              case 'large':
                _listView = false;
                _cols = 2;
            }
          }),
          itemBuilder: (_) => [
            CheckedPopupMenuItem(
              value: 'list',
              checked: _listView,
              child: const Text('List'),
            ),
            CheckedPopupMenuItem(
              value: 'small',
              checked: !_listView && _cols >= 5,
              child: const Text('Small grid'),
            ),
            CheckedPopupMenuItem(
              value: 'medium',
              checked: !_listView && _cols == 3,
              child: const Text('Medium grid'),
            ),
            CheckedPopupMenuItem(
              value: 'large',
              checked: !_listView && _cols == 2,
              child: const Text('Large grid'),
            ),
          ],
          child: pill(Icon(viewIcon, size: 18, color: cs.onSurfaceVariant)),
        ),
        const SizedBox(width: 8),
        // Filters — one menu; the pill carries the count when any are on.
        PopupMenuButton<String>(
          tooltip: 'Filter',
          position: PopupMenuPosition.under,
          onSelected: (v) {
            // People opens a picker rather than toggling, so it must not fall
            // through to the reload below — the sheet reloads when it closes.
            if (v == 'people') {
              _pickPeople();
              return;
            }
            setState(() {
              switch (v) {
                case 'fav':
                  _favesOnly = !_favesOnly;
                case 'photos':
                  _mediaKind = _mediaKind == 'photos' ? '' : 'photos';
                case 'videos':
                  _mediaKind = _mediaKind == 'videos' ? '' : 'videos';
                case 'screenshots':
                  _mediaKind = _mediaKind == 'screenshots' ? '' : 'screenshots';
                case 'clear':
                  _favesOnly = false;
                  _mediaKind = '';
                  // "Clear filters" has to clear the faces too. Leaving a face
                  // on after it is exactly the kind of thing that reads as the
                  // gallery having lost photos.
                  _personIds.clear();
                  _personNames.clear();
              }
            });
            _load(reset: true);
          },
          itemBuilder: (_) => [
            CheckedPopupMenuItem(
              value: 'fav',
              checked: _favesOnly,
              child: const Text('Favourites'),
            ),
            CheckedPopupMenuItem(
              value: 'photos',
              checked: _mediaKind == 'photos',
              child: const Text('Photos only'),
            ),
            CheckedPopupMenuItem(
              value: 'videos',
              checked: _mediaKind == 'videos',
              child: const Text('Videos only'),
            ),
            CheckedPopupMenuItem(
              value: 'screenshots',
              checked: _mediaKind == 'screenshots',
              child: const Text('Screenshots'),
            ),
            const PopupMenuDivider(),
            PopupMenuItem(
              value: 'people',
              child: Text(
                _personIds.isEmpty
                    ? 'People\u2026'
                    : '${_personIds.length} '
                          '${_personIds.length == 1 ? 'person' : 'people'}\u2026',
              ),
            ),
            if (active > 0) const PopupMenuDivider(),
            if (active > 0)
              const PopupMenuItem(value: 'clear', child: Text('Clear filters')),
          ],
          child: pill(
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.tune,
                  size: 18,
                  color: active > 0 ? Colors.white : cs.onSurfaceVariant,
                ),
                if (active > 0) ...[
                  const SizedBox(width: 5),
                  Text(
                    '$active',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ],
              ],
            ),
            bg: active > 0 ? cs.primary : null,
          ),
        ),
        const SizedBox(width: 8),
        // Sort — newest first by default; oldest, or newest reached the computer.
        // A control of its own, because "what order am I looking at" is a question
        // people ask of a gallery, distinct from filtering it down. The pill lights
        // up when the order is not the default so the current choice is visible.
        PopupMenuButton<String>(
          tooltip: 'Sort',
          position: PopupMenuPosition.under,
          onSelected: (v) {
            if (v == _sort) return;
            setState(() => _sort = v);
            _load(reset: true);
          },
          itemBuilder: (_) => [
            CheckedPopupMenuItem(
              value: 'newest',
              checked: _sort == 'newest',
              child: const Text('Newest first'),
            ),
            CheckedPopupMenuItem(
              value: 'oldest',
              checked: _sort == 'oldest',
              child: const Text('Oldest first'),
            ),
            CheckedPopupMenuItem(
              value: 'added',
              checked: _sort == 'added',
              child: const Text('Recently added'),
            ),
          ],
          child: pill(
            Icon(
              Icons.sort,
              size: 18,
              color: _sort == 'newest' ? cs.onSurfaceVariant : Colors.white,
            ),
            bg: _sort == 'newest' ? null : cs.primary,
          ),
        ),
        const SizedBox(width: 8),
        // Smart search — an icon toggle, not a labelled chip.
        InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: () {
            setState(() => _smart = !_smart);
            if (_query.isNotEmpty) _load(reset: true);
          },
          child: pill(
            Icon(
              Icons.auto_awesome,
              size: 18,
              color: _smart ? Colors.white : cs.onSurfaceVariant,
            ),
            bg: _smart ? cs.primary : null,
          ),
        ),
        // One chip per chosen face, each removable on its own. A single chip
        // saying "3 people" would make removing one of them impossible without
        // starting again.
        for (final id in _personIds) ...[
          const SizedBox(width: 8),
          Flexible(
            child: InputChip(
              avatar: const Icon(Icons.person, size: 16),
              label: Text(_labelFor(id), overflow: TextOverflow.ellipsis),
              onDeleted: () {
                setState(() {
                  _personIds.remove(id);
                  _personNames.remove(id);
                });
                _load(reset: true);
              },
            ),
          ),
        ],
        const Spacer(),
      ],
    );
  }

  /// Choose any number of faces, and see only the photos with ALL of them in.
  ///
  /// The sheet is the filter — there is no Apply button, because every tap
  /// already changed the answer and a second confirmation for something this
  /// reversible is a step that exists only to be dismissed. The count in the
  /// heading is what tells you it took.
  Future<void> _pickPeople() async {
    await _loadPeople();
    if (!mounted) return;
    if (_people.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No faces have been found yet.')),
      );
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Who is in the photo?',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (_personIds.isNotEmpty)
                      TextButton(
                        onPressed: () {
                          setSheet(
                            () => setState(() {
                              _personIds.clear();
                              _personNames.clear();
                            }),
                          );
                          _load(reset: true);
                        },
                        child: const Text('Clear'),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  // Said plainly, because it is the one thing about this that
                  // surprises people: picking a second face shows FEWER photos,
                  // not more.
                  child: Text(
                    _personIds.length < 2
                        ? 'Pick one, or several to see only the photos they are '
                              'in together.'
                        : 'Showing only photos with all '
                              '${_personIds.length} of them in.',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
              ),
              Flexible(
                child: GridView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 4,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 14,
                    childAspectRatio: 0.72,
                  ),
                  itemCount: _people.length,
                  itemBuilder: (c, i) {
                    final person = _people[i];
                    final id = (person['id'] as num?)?.toInt() ?? 0;
                    final on = _personIds.contains(id);
                    return GestureDetector(
                      onTap: () => setSheet(() => _togglePerson(person)),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Stack(
                            children: [
                              Container(
                                width: 62,
                                height: 62,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: on
                                        ? Theme.of(c).colorScheme.primary
                                        : Colors.transparent,
                                    width: 3,
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: FaceCircle(
                                  // absoluteMedia, not a hand-rolled join: the
                                  // server mints a RELATIVE signed path and
                                  // Image.network cannot resolve one, which is how
                                  // every face in the old strip rendered as a grey
                                  // silhouette.
                                  imageUrl: person['cover_url'] == null
                                      ? null
                                      : absoluteMedia(
                                          '${person['cover_url']}',
                                          context.read<Session>().baseUrl ?? '',
                                        ),
                                  box: person['box'] is Map
                                      ? (person['box'] as Map)
                                            .cast<String, dynamic>()
                                      : null,
                                  size: 62,
                                ),
                              ),
                              if (on)
                                Positioned(
                                  right: 0,
                                  bottom: 0,
                                  child: CircleAvatar(
                                    radius: 10,
                                    backgroundColor: Theme.of(
                                      c,
                                    ).colorScheme.primary,
                                    child: const Icon(
                                      Icons.check,
                                      size: 13,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          Text(
                            _isPlaceholder('${person['name'] ?? ''}')
                                ? 'Unnamed'
                                : '${person['name']}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            '${person['count'] ?? 0}',
                            style: Theme.of(c).textTheme.labelSmall,
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  static bool _isPlaceholder(String n) =>
      n.trim().isEmpty || _placeholderName.hasMatch(n.trim());

  /// One day's photos as a list of rows (used when _listView is on).
  Widget _daySliverList(List<Photo> photos) {
    // Same URL rule PhotoTile uses: an absolute thumb URL as-is, a relative one
    // prefixed with the server address. The signed token rides in the query
    // string, so no auth header is needed.
    final base = context.read<Session>().baseUrl ?? '';
    return SliverList(
      delegate: SliverChildBuilderDelegate((ctx, i) {
        final p = photos[i];
        final url = p.thumbUrl.startsWith('http')
            ? p.thumbUrl
            : '$base${p.thumbUrl}';
        final sub = [
          if (p.takenAt != null) fmtDate(p.takenAt),
          if (p.isVideo && p.durationLabel.isNotEmpty) p.durationLabel,
        ].join(' · ');
        return InkWell(
          onTap: () {
            if (_selecting) {
              _toggle(p);
              return;
            }
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => PhotoViewer(
                  photos: _photos,
                  initialIndex: _photos.indexOf(p),
                  onChanged: () => _load(reset: true),
                ),
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: Stack(
                    alignment: Alignment.bottomRight,
                    children: [
                      Image(
                        // The same saved thumbnail the grid uses — see
                        // thumb_cache.dart. 56 POINTS ON SCREEN, and without
                        // ResizeImage Flutter decodes the whole thumbnail into
                        // memory to draw it, once per row.
                        image: ResizeImage(
                          ThumbImage(
                            thumbCacheKey(p.thumbUrl, edit: p.edit),
                            url,
                            maxAge: p.isVideo ? ThumbStore.videoMaxAge : null,
                          ),
                          width: 160,
                        ),
                        width: 56,
                        height: 56,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => Container(
                          width: 56,
                          height: 56,
                          color: Colors.black26,
                          child: Icon(
                            p.isVideo ? Icons.videocam : Icons.image,
                            color: Colors.white38,
                          ),
                        ),
                      ),
                      if (p.isVideo)
                        const Padding(
                          padding: EdgeInsets.all(3),
                          child: Icon(
                            Icons.play_circle_fill,
                            size: 16,
                            color: Colors.white,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.isVideo ? 'Video' : 'Photo',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                      if (sub.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(sub, style: Theme.of(ctx).textTheme.bodySmall),
                      ],
                    ],
                  ),
                ),
                if (_selected.contains(p.id))
                  Icon(
                    Icons.check_circle,
                    size: 20,
                    color: Theme.of(ctx).colorScheme.primary,
                  )
                else if (p.isFavourite)
                  const Icon(Icons.star, size: 16, color: Color(0xFFFFCF4D)),
              ],
            ),
          ),
        );
      }, childCount: photos.length),
    );
  }

  Timer? _debounce;

  // ------------------------------------------------------------ selection ---
  //
  // The backend has supported this all along and the phone never used it:
  // /albums/{id}/photos and /albums/{id}/remove both take a LIST of photo_ids,
  // and album creation takes one too — its own comment says "creating an album
  // straight from a selection is the common case". There was simply no way to
  // select anything, so none of it was reachable.
  //
  // Ids rather than Photo objects: the list is reloaded after every action and
  // the objects replaced, so holding them would leave a selection pointing at
  // rows that no longer exist.
  final Set<int> _selected = {};
  bool _busy = false;

  /// How long a finger must rest on a photo before it starts a selection.
  ///
  /// FOUR TIMES THE PLATFORM DEFAULT, at the owner's request: Flutter and
  /// Android both use 500ms, and Google Photos takes that default. Two seconds
  /// is deliberate here — the complaint was that a selection began before it
  /// was meant to, and a grid people scroll fast is exactly where an eager
  /// long-press turns a flick into an accidental pick.
  ///
  /// The cost, worth knowing before it is tuned again: the hold must be STILL
  /// for the whole two seconds. Any real movement hands the gesture to the
  /// scroll instead, so a longer wait is also a longer chance to fail. The
  /// Select button beside the count exists partly so that is never the only
  /// way in.
  static const _holdToSelect = Duration(seconds: 2);

  /// True once SELECT has been tapped, even before anything is picked.
  ///
  /// Selection used to be derived from the set alone, which meant it could
  /// only ever begin by picking something — and the only way to pick a first
  /// photo was a long-press nothing on screen mentioned. A mode that can be
  /// empty is what lets a button start it.
  bool _selectMode = false;

  bool get _selecting => _selectMode || _selected.isNotEmpty;

  void _startSelecting() {
    HapticFeedback.selectionClick();
    setState(() => _selectMode = true);
  }

  void _toggle(Photo p) => setState(() {
    if (!_selected.remove(p.id)) _selected.add(p.id);
  });

  /// Select — or, if it is already all selected, clear — every photo in one
  /// day/month section from its header. Google Photos grabs a day this way, and
  /// picking a whole holiday one tap at a time is exactly the tedium selection
  /// exists to avoid.
  void _toggleGroup(DayGroup g) => setState(() {
    final allIn = g.photos.every((p) => _selected.contains(p.id));
    for (final p in g.photos) {
      if (allIn) {
        _selected.remove(p.id);
      } else {
        _selected.add(p.id);
      }
    }
  });

  void _clearSelection() => setState(() {
    _selected.clear();
    // AND LEAVE THE MODE. Without this, ✕ empties the grid of ticks and
    // leaves the selection bar sitting there over nothing, with no way
    // back to the ordinary screen.
    _selectMode = false;
  });

  /// Whether this drag is selecting or clearing.
  ///
  /// Decided by the FIRST photo the finger lands on: start on an unselected
  /// one and the drag selects; start on a selected one and it clears. Toggling
  /// each tile as it is crossed instead would make a drag that wobbles back
  /// over its own path undo itself, which feels broken and is easy to do.
  bool? _dragMode;

  /// The photo id under a point on screen, or null.
  ///
  /// Hit-tests for the MetaData wrapper each tile carries. The alternative —
  /// working out a row and column from the offset — cannot survive this grid:
  /// it is several slivers with date headers between them, so the arithmetic
  /// is wrong at exactly the boundaries a drag crosses.
  int? _photoIdAt(Offset globalPosition) {
    final result = BoxHitTestResult();
    WidgetsBinding.instance.renderViews.first.hitTest(
      result,
      position: globalPosition,
    );
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderMetaData) {
        final data = target.metaData;
        if (data is int) return data;
      }
    }
    return null;
  }

  void _dragSelectStart(Offset at) {
    final id = _photoIdAt(at);
    if (id == null) return;
    // A haptic tick the instant the long-press takes — the way Google Photos
    // marks the moment a browse turns into a selection. Without it the 500ms
    // press has no acknowledgement, so it reads as either "nothing happened" or
    // "it selected the moment I touched it"; the tick makes it feel deliberate.
    // Only when STARTING a selection (going from none to one), not on every tile
    // a drag crosses — a buzz per photo across a holiday would be worse than
    // silence.
    if (_selected.isEmpty) HapticFeedback.selectionClick();
    _dragMode = !_selected.contains(id);
    setState(() {
      if (_dragMode!) {
        _selected.add(id);
      } else {
        _selected.remove(id);
      }
    });
  }

  /// How close to an edge the finger must come before the grid starts moving,
  /// and how fast it then goes.
  ///
  /// A BAND, NOT A LINE, and the speed ramps across it: a single threshold
  /// gives one speed, which is either too slow to cross a month or too fast to
  /// stop on the photo you wanted. Nearer the edge is faster, so the same
  /// gesture does both.
  static const _edgeBand = 90.0;
  static const _fastest = 26.0; // logical px per 16ms tick, at the very edge

  Ticker? _autoScroll;
  double _autoScrollBy = 0;

  /// Scroll while a selection drag rests near the top or bottom.
  ///
  /// Without this you can only ever select what is already on screen — to take
  /// a fortnight you select a screenful, let go, scroll, and start again,
  /// which loses the selection's run. The drag keeps extending as the grid
  /// moves under it, which is the behaviour people have from Google Photos.
  void _autoScrollFor(Offset at) {
    final box = context.findRenderObject();
    if (box is! RenderBox) return;
    final h = box.size.height;
    final top = at.dy - box.localToGlobal(Offset.zero).dy;

    var by = 0.0;
    if (top < _edgeBand) {
      by = -_fastest * ((_edgeBand - top) / _edgeBand).clamp(0.0, 1.0);
    } else if (top > h - _edgeBand) {
      by = _fastest * ((top - (h - _edgeBand)) / _edgeBand).clamp(0.0, 1.0);
    }
    _autoScrollBy = by;

    if (by == 0) {
      _autoScroll?.dispose();
      _autoScroll = null;
      return;
    }
    if (_autoScroll != null) return;
    _autoScroll = createTicker((_) {
      if (!_scroll.hasClients || _dragMode == null) return;
      final to = (_scroll.offset + _autoScrollBy).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      if (to == _scroll.offset) return;
      _scroll.jumpTo(to);
      // The finger has not moved, but the grid under it has, so the tile now
      // beneath it is a different one. Re-reading here is what makes the
      // selection keep extending while the view slides.
      final id = _photoIdAt(_lastDragAt);
      if (id != null && _dragMode! != _selected.contains(id)) {
        setState(() => _dragMode! ? _selected.add(id) : _selected.remove(id));
      }
    })..start();
  }

  void _stopAutoScroll() {
    _autoScroll?.dispose();
    _autoScroll = null;
    _autoScrollBy = 0;
  }

  Offset _lastDragAt = Offset.zero;

  void _dragSelectMove(Offset at) {
    if (_dragMode == null) return;
    _lastDragAt = at;
    _autoScrollFor(at);
    final id = _photoIdAt(at);
    if (id == null) return;
    // Nothing to do if this tile is already in the state the drag is applying.
    // Without this, every pointer move rebuilds the whole grid — several times
    // a second, over thousands of tiles.
    if (_dragMode! == _selected.contains(id)) return;
    setState(() {
      if (_dragMode!) {
        _selected.add(id);
      } else {
        _selected.remove(id);
      }
    });
  }

  /// Every photo currently LOADED. Deliberately not "every photo you own": the
  /// grid pages, and an action on ten thousand rows somebody has never laid
  /// eyes on is not what they meant by "select all".
  void _selectAllLoaded() =>
      setState(() => _selected.addAll(_photos.map((p) => p.id)));

  /// Runs an action over the selection, then reloads and clears.
  ///
  /// One place, so every action reports the same way and none of them can
  /// forget to clear a selection that now points at trashed rows.
  Future<void> _run(
    String verb,
    Future<void> Function(List<int> ids) act,
  ) async {
    final ids = _selected.toList();
    if (ids.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await act(ids);
      _selected.clear();
      await _load(reset: true);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '$verb ${ids.length} '
            '${ids.length == 1 ? "photo" : "photos"}',
          ),
        ),
      );
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteSelected() async {
    final n = _selected.length;
    final ok = await showSnConfirm(
      context,
      title: 'Delete $n ${n == 1 ? "photo" : "photos"}?',
      // Not destructive, and saying so is the difference between somebody
      // tapping it and somebody backing out of a screen they wanted.
      message: 'They go to the bin, where you can put them back. '
          'Nothing is removed from this phone — only from your computer.',
      confirmLabel: 'Delete',
      cancelLabel: 'Keep',
    );
    if (!ok || !mounted) return;
    final api = context.read<Session>().api;
    await _run(
      'Deleted',
      (ids) =>
          _bulk('trash', ids, oneByOne: (id) => api.delete('/api/gallery/$id')),
    );
  }

  /// One action, one request — falling back to one request per photo.
  ///
  /// A selected day is easily two hundred photos, and two hundred POSTs is two
  /// hundred commits and a progress bar to watch. Worse, a phone that loses
  /// its connection halfway leaves the selection half-applied with nothing
  /// saying which half. `/bulk` applies the lot or none of it.
  ///
  /// The FALLBACK is not belt-and-braces. A computer running an older SafeNest
  /// answers 404 here, and without it every bulk action on this screen would
  /// simply stop working the day the phone was updated ahead of the computer —
  /// which is the normal order, not an edge case.
  Future<void> _bulk(
    String action,
    List<int> ids, {
    required Future<void> Function(int id) oneByOne,
    Map<String, dynamic> extra = const {},
  }) async {
    final api = context.read<Session>().api;
    try {
      await api.post('/api/gallery/bulk', {
        'action': action,
        'ids': ids,
        ...extra,
      });
      return;
    } on ApiError catch (e) {
      if (e.status != 404 && e.status != 400) rethrow;
    }
    // Four at a time rather than all at once — the same pacing the backup
    // uses, and for the same reason.
    for (var i = 0; i < ids.length; i += 4) {
      await Future.wait(ids.skip(i).take(4).map(oneByOne));
    }
  }

  /// Send the selection out of the app.
  ///
  /// Not through _run(): sharing changes nothing on the server, so reloading
  /// the grid and clearing the selection afterwards would be undoing work the
  /// person may want to carry on with.
  Future<void> _shareSelected() async {
    final ids = _selected.toList();
    if (ids.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final api = context.read<Session>().api;
    final chosen = _photos.where((p) => ids.contains(p.id)).toList();

    setState(() => _busy = true);
    final problem = await shareFromServer(
      api,
      items: [
        for (var i = 0; i < chosen.length; i++)
          (path: chosen[i].url, name: 'photo_${i + 1}.jpg'),
      ],
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (problem != null) {
      messenger.showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  /// Star the selection — SET, not toggle.
  ///
  /// The per-photo route toggles, so starring a mixed selection one photo at a
  /// time un-starred the ones already starred: press Star on fifty photos of
  /// which ten were starred and ten lose their star. `/bulk` sets them all to
  /// starred, which is what the button says it does. The fallback keeps the
  /// old toggle behaviour only because on an older server that is the only
  /// behaviour there is.
  Future<void> _favouriteSelected() async {
    final api = context.read<Session>().api;
    await _run(
      'Starred',
      (ids) => _bulk(
        'favourite',
        ids,
        oneByOne: (id) => api.post('/api/gallery/$id/favourite'),
      ),
    );
  }

  /// Out of the timeline, still in the library.
  ///
  /// Archive and delete are different promises and the wording has to keep
  /// them apart: trash ends in the file being removed, archive ends in
  /// nothing at all — the photo, its faces, its albums and its searchability
  /// are untouched, and only the timeline stops showing it.
  Future<void> _archiveSelected() async {
    final n = _selected.length;
    final ok = await showSnConfirm(
      context,
      title: 'Archive $n ${n == 1 ? "photo" : "photos"}?',
      message: 'They leave the timeline and stay in your library — search, '
          'albums and people still find them. Nothing is deleted.',
      confirmLabel: 'Archive',
      danger: false,
    );
    if (!ok || !mounted) return;
    final api = context.read<Session>().api;
    await _run('Archived', (ids) async {
      // Archive has its OWN bulk route rather than an action on /bulk, so it
      // cannot share _bulk's body shape.
      try {
        await api.post('/api/gallery/archive/bulk', {
          'ids': ids,
          'archived': true,
        });
        return;
      } on ApiError catch (e) {
        if (e.status != 404) rethrow;
      }
      for (var i = 0; i < ids.length; i += 4) {
        await Future.wait(
          ids
              .skip(i)
              .take(4)
              .map(
                (id) =>
                    api.post('/api/gallery/$id/archive', {'archived': true}),
              ),
        );
      }
    });
  }

  /// Add to an existing album, or make one from the selection.
  Future<void> _addToAlbum() async {
    final session = context.read<Session>();
    final messenger = ScaffoldMessenger.of(context);

    List<Map<String, dynamic>> albums = const [];
    try {
      final d = await session.api.get('/api/gallery/albums');
      final raw = d is Map ? (d['items'] ?? d['albums'] ?? const []) : const [];
      albums = [
        for (final e in (raw as List)) Map<String, dynamic>.from(e as Map),
      ];
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
      return;
    }
    if (!mounted) return;

    final choice = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => AlbumPicker(albums: albums, count: _selected.length),
    );
    if (choice == null || !mounted) return;

    final api = context.read<Session>().api;
    if (choice['new'] == true) {
      await _run('Added', (ids) async {
        // Creating an album WITH the photos in one call — the endpoint takes
        // photo_ids for exactly this, so there is no window where the album
        // exists empty.
        await api.post('/api/gallery/albums', {
          'name': choice['name'],
          'photo_ids': ids,
        });
      });
    } else {
      await _run('Added', (ids) async {
        await api.post('/api/gallery/albums/${choice['id']}/photos', {
          'photo_ids': ids,
        });
      });
    }
  }

  void _typed(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (v.trim() == _query) return;
      setState(() => _query = v.trim());
      _load(reset: true);
    });
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      // Fetch the next page before the person reaches the bottom, so the grid
      // never visibly stops. 1200px is roughly three rows of headroom.
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 1200) {
        _load();
      }
    });
    _load(reset: true);
    _loadPeople();
    MediaGroupPref.load().then((g) {
      if (mounted && g != _group) setState(() => _group = g);
    });
    // AFTER THE FIRST FRAME, not during it. The panel is a header on a screen
    // whose job is photographs, and two more requests on the launch path is
    // exactly the kind of thing that was just taken off it.
    if (widget.embedded) {}
    // The bar that shows the count is PhotosHome's, so the buttons on it have
    // to reach back down here.
    widget.selection
      ?..clear = _clearSelection
      ..selectAll = _selectAllLoaded;
    widget.options
      ?..open = _showOptions
      ..reload = () {
        if (mounted) _load(reset: true);
      };
    if (widget.searchController != null) {
      _search.addListener(_externalTyped);
    }
  }

  String _lastExternal = '';

  /// The header's search box changed. Cursor moves fire this too, so only a
  /// change of TEXT goes on to the search.
  void _externalTyped() {
    if (_search.text == _lastExternal) return;
    _lastExternal = _search.text;
    _typed(_search.text);
  }

  int get _activeFilters =>
      (_favesOnly ? 1 : 0) +
      (_mediaKind.isNotEmpty ? 1 : 0) +
      (_personIds.isNotEmpty ? 1 : 0);

  /// After the frame, never during it: notifying the header while this grid
  /// builds would rebuild an ancestor mid-build.
  void _reportOptions() {
    final o = widget.options;
    if (o == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) o.report(smart: _smart, active: _activeFilters);
    });
  }

  /// EVERY OPTION IN ONE SHEET — Bold+ design A.
  ///
  /// What to show, the order, the size, Smart search, and the page's tools.
  /// They used to be four small round buttons and a ⋮ menu, each opening its
  /// own menu, which is what made the page feel crowded. Every choice
  /// applies the moment it is tapped; there is no Apply button.
  Future<void> _showOptions() async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final cs = Theme.of(ctx).colorScheme;
          void apply(VoidCallback f, {bool reload = true}) {
            setState(f);
            setSheet(() {});
            _reportOptions();
            if (reload) _load(reset: true);
          }

          Widget label(String t) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              t.toUpperCase(),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: cs.onSurfaceVariant,
              ),
            ),
          );

          Widget chip(String t, bool on, VoidCallback tap) => FilterChip(
            label: Text(t),
            selected: on,
            showCheckmark: false,
            onSelected: (_) => tap(),
          );

          final everything =
              !_favesOnly && _mediaKind.isEmpty && _personIds.isEmpty;
          final size = _listView
              ? 3
              : _cols <= 2
              ? 0
              : _cols <= 4
              ? 1
              : 2;
          final order = const ['newest', 'oldest', 'added'].indexOf(_sort);
          const kinds = [
            ('photos', 'Photos'),
            ('videos', 'Videos'),
            ('screenshots', 'Screenshots'),
          ];

          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  label('Show'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      chip(
                        'Everything',
                        everything,
                        () => apply(() {
                          _favesOnly = false;
                          _mediaKind = '';
                          _personIds.clear();
                          _personNames.clear();
                        }),
                      ),
                      for (final k in kinds)
                        chip(
                          k.$2,
                          _mediaKind == k.$1,
                          () => apply(
                            () => _mediaKind = _mediaKind == k.$1 ? '' : k.$1,
                          ),
                        ),
                      chip(
                        'Favourites',
                        _favesOnly,
                        () => apply(() => _favesOnly = !_favesOnly),
                      ),
                      chip(
                        _personIds.isEmpty
                            ? 'People…'
                            : '${_personIds.length} '
                                  '${_personIds.length == 1 ? 'person' : 'people'}…',
                        _personIds.isNotEmpty,
                        () async {
                          Navigator.of(ctx).pop();
                          await _pickPeople();
                          _reportOptions();
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  label('Order'),
                  Segmented(
                    labels: const ['Newest', 'Oldest', 'Recently added'],
                    index: order < 0 ? 0 : order,
                    onChanged: (i) {
                      final v = const ['newest', 'oldest', 'added'][i];
                      if (v != _sort) apply(() => _sort = v);
                    },
                  ),
                  const SizedBox(height: 18),
                  label('Size'),
                  Segmented(
                    labels: const ['Large', 'Medium', 'Small', 'List'],
                    index: size,
                    onChanged: (i) => apply(() {
                      _listView = i == 3;
                      if (i < 3) _cols = const [2, 4, 5][i];
                    }, reload: false),
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.auto_awesome),
                    title: const Text('Smart search'),
                    subtitle: const Text(
                      'Search by what is in the photo — beach, cake, my dog',
                    ),
                    value: _smart,
                    onChanged: (v) =>
                        apply(() => _smart = v, reload: _query.isNotEmpty),
                  ),
                  if (widget.tools.isNotEmpty) ...[
                    const Divider(height: 24),
                    GalleryToolRow(
                      tools: widget.tools,
                      onBefore: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }


  @override
  void dispose() {
    widget.selection
      ?..clear = null
      ..selectAll = null;
    _debounce?.cancel();
    // A Ticker outlives its State unless it is disposed, and this one holds a
    // closure over the scroll controller — so leaving it running turns a
    // leave-mid-drag into a crash on a disposed object.
    _autoScroll?.dispose();
    widget.options?.open = null;
    if (widget.searchController == null) {
      _search.dispose();
    } else {
      _search.removeListener(_externalTyped);
    }
    _scroll.dispose();
    super.dispose();
  }

  /// Which request is the current one.
  ///
  /// Bumped on every load. A response whose number is no longer current is
  /// thrown away — without it, changing a filter while a page is in flight lets
  /// the OLD page arrive after the list has been cleared and append photos the
  /// new filter excludes.
  int _loadSeq = 0;

  /// The plain library view — no filter, search, favourites, person or "recently
  /// added". Only here does the "photos · videos" split make sense; a filtered
  /// view shows a single count for what it is showing.
  bool get _plainView =>
      _mediaKind.isEmpty &&
      _query.isEmpty &&
      !_favesOnly &&
      _personIds.isEmpty &&
      _sort != 'added';

  String _plural(int n, String w) => '$n $w${n == 1 ? '' : 's'}';

  /// The header count. A grid full of clips must not be called "photos".
  String _countLabel() {
    if (_mediaKind == 'videos') return _plural(_total, 'video');
    if (_mediaKind == 'photos') return _plural(_total, 'photo');
    if (_mediaKind == 'screenshots') return _plural(_total, 'screenshot');
    if (_plainView && _videoTotal > 0) {
      final photos = (_total - _videoTotal).clamp(0, _total);
      // Lead with the TOTAL (photos + videos), because that is the single number
      // the Modules tile shows for Gallery — it counts every non-trashed item.
      // Without this the tile said "77" while the gallery header said "67
      // photos", and the two read as disagreeing when 67 + 10 videos = 77.
      return '${_plural(_total, 'item')} · $photos photos · '
          '${_plural(_videoTotal, 'video')}';
    }
    return _plural(_total, _plainView ? 'photo' : 'item');
  }

  // ------------------------------------------------- the storage panel

  Future<void> _load({bool reset = false}) async {
    // A RESET IS NEVER DROPPED. This read `if (_more || ...)`, so a filter tap
    // that landed while a page was being fetched returned immediately and did
    // nothing at all — no request, no error, the chip simply lit up and the
    // grid stayed as it was.
    //
    // With eight hundred photos the grid is fetching almost constantly, so that
    // was most taps. It looked exactly like the filter not being implemented.
    if (!reset && (_more || _done)) return;
    final seq = ++_loadSeq;
    final snapshotable = reset && _plainView && _sort == 'newest';
    // DRAW FROM THE PHONE FIRST, as Google Photos does: the last first page is
    // saved after every load, so opening Photos shows the grid at once —
    // thumbnails from the phone's own cache — and the network refresh then
    // replaces it in place. Only for the plain timeline, and only when the
    // grid is empty, so a filter never flashes the unfiltered library.
    if (snapshotable && _photos.isEmpty) {
      final snap = await GridSnapshot.read(context.read<Session>());
      if (snap != null && seq == _loadSeq && mounted && _photos.isEmpty) {
        setState(() {
          _photos.addAll(snap.items.map(Photo.fromJson));
          _total = snap.total;
          _videoTotal = snap.videoTotal;
          _offset = _photos.length;
          _loading = false;
        });
      }
    }
    if (!mounted || seq != _loadSeq) return;
    setState(() {
      _more = true;
      if (reset) {
        // A grid already drawn from the saved snapshot stays up while the
        // fresh page loads, rather than blanking to a spinner.
        _loading = _photos.isEmpty || !snapshotable;
        _error = null;
      }
    });
    try {
      final api = context.read<Session>().api;
      final off = reset ? 0 : _offset;
      final d = await api.get('/api/gallery', {
        'offset': '$off',
        'limit': '$_page',
        if (_query.isNotEmpty) 'q': _query,
        // Content search, using the CLIP embeddings the server already builds.
        // Only offered once there are enough photos for the scores to mean
        // anything — see CLIP_MIN_LIBRARY on the server.
        if (_query.isNotEmpty && _smart) 'smart': '1',
        if (_favesOnly) 'fav': '1',
        if (_mediaKind.isNotEmpty) 'kind': _mediaKind,
        // Comma-separated, and the server ANDs them: several faces means
        // "photos they are in TOGETHER", not "photos of any of them".
        if (_personIds.isNotEmpty) 'person': _personIds.join(','),
        // 'newest' is the server's default order, so it needs no param; 'oldest'
        // and 'added' are sent through. A server too old to know 'oldest' simply
        // returns its default (newest) rather than erroring.
        if (_sort != 'newest') 'sort': _sort,
      });
      final raw = [
        for (final e in ((d as Map)['items'] as List))
          Map<String, dynamic>.from(e as Map),
      ];
      final items = raw.map(Photo.fromJson).toList();
      // A response from a filter the person has already moved on from must not
      // be shown. Checked after the await, which is the only place it can be.
      if (seq != _loadSeq) return;
      setState(() {
        if (reset) _photos.clear();
        _photos.addAll(items);
        _total = (d['total'] ?? 0) as int;
        _offset = off + items.length;
        _done = items.length < _page;
        _loading = false;
        _more = false;
      });
      // On the plain library view, also count the videos so the header can split
      // "photos · videos". Cosmetic and best-effort — a failure just leaves the
      // header on the combined count.
      if (reset && _plainView) {
        try {
          final vd = await api.get('/api/gallery', {
            'limit': '1',
            'kind': 'videos',
          });
          if (seq == _loadSeq && mounted) {
            setState(() => _videoTotal = ((vd as Map)['total'] ?? 0) as int);
          }
        } catch (_) {
          /* header count is cosmetic */
        }
        if (snapshotable && seq == _loadSeq && mounted) {
          GridSnapshot.write(
              context.read<Session>(), raw, _total, _videoTotal);
        }
      } else if (reset) {
        _videoTotal = 0;
      }
    } on ApiError catch (e) {
      if (seq != _loadSeq) return;
      setState(() {
        _error = e.message;
        _loading = false;
        _more = false;
      });
    }
  }

  /// The faces to offer along the top, most-photographed first.
  ///
  /// Loaded once and separately from the grid: it is a different endpoint and
  /// a slow or empty answer must not hold up the photos. A library that has
  /// not been indexed yet has no people at all, and the strip simply does not
  /// appear — an empty row of circles reads as broken.
  Future<void> _loadPeople() async {
    if (_peopleTried) return;
    _peopleTried = true;
    try {
      // min_photos=2: a face seen in ONE photo is usually a passer-by, a
      // poster or a statue rather than somebody you would filter by. The
      // People screen still offers everyone.
      final r = await context.read<Session>().api.get(
        '/api/people?limit=40&min_photos=2&quality=1',
      );
      final list = (r is Map ? r['people'] as List? : null) ?? const [];
      if (!mounted) return;
      setState(
        () => _people = [
          for (final e in list)
            if (e is Map) Map<String, dynamic>.from(e),
        ],
      );
    } catch (_) {
      // Faces are an extra. The gallery works without them.
    }
  }

  /// Photos into days, months or years — the Days/Months/Years switch, which
  /// replaced the old rule of widening to months once zoomed out to five
  /// across. Anything without a date goes under "No date" rather than being
  /// dropped — a photo you cannot see is worse than one filed oddly. The rule
  /// itself is pure and tested: see media_group.dart.
  //
  // Memoised, because build() reads it every frame. Grouping thousands of photos
  // into days and sorting the keys on each rebuild — and a rebuild fires on every
  // drag-select move, pinch and page-append — was the scroll stutter. The result
  // only changes when the photo list or the day/month split changes, so it is
  // recomputed only then. Identity of the first and last photo catches a filter
  // reset that happens to return the same COUNT (different photos, same length).
  List<DayGroup>? _groupCache;
  int _groupKeyLen = -1;
  MediaGroup _groupKeyGroup = MediaGroup.day;
  bool _groupKeyOldest = false;
  Photo? _groupKeyFirst;
  Photo? _groupKeyLast;

  List<DayGroup> get _grouped {
    final n = _photos.length;
    final first = n > 0 ? _photos.first : null;
    final last = n > 0 ? _photos.last : null;
    if (_groupCache != null &&
        _groupKeyLen == n &&
        _groupKeyGroup == _group &&
        _groupKeyOldest == _oldestFirst &&
        identical(_groupKeyFirst, first) &&
        identical(_groupKeyLast, last)) {
      return _groupCache!;
    }
    // Headers run newest-first by default, oldest-first when that sort is
    // chosen — matching the order the photos themselves came back in, so the
    // headers and the tiles under them agree.
    final result = [
      for (final b in groupByDate<Photo>(_photos, (p) => p.takenAt, _group,
          oldestFirst: _oldestFirst))
        DayGroup(b.key, b.items),
    ];
    _groupCache = result;
    _groupKeyLen = n;
    _groupKeyGroup = _group;
    _groupKeyOldest = _oldestFirst;
    _groupKeyFirst = first;
    _groupKeyLast = last;
    return result;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // required by AutomaticKeepAliveClientMixin
    _reportOptions();

    // REPORTED FROM HERE, not from each place that changes the set. There are
    // eight of those — tap, day header, drag start, drag move, the auto-scroll
    // tick, select-all, clear, and the clear after an action completes — and a
    // count that is right in seven of them is a bar that lies in the eighth.
    // A post-frame callback sees the result of all of them, and report() is a
    // no-op when the number has not moved.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        // -1 means "selecting, nothing picked yet", which the bar renders as
        // "Select photos" rather than "0 selected".
        widget.selection?.report(
          _selecting && _selected.isEmpty ? -1 : _selected.length,
        );
      }
    });

    final groups = _grouped;
    return PopScope(
      // BACK CLEARS THE SELECTION FIRST. Without this, picking three photos
      // and pressing back shuts the whole Gallery — selection and all — which
      // is not what back means anywhere else, and is the easiest way to lose a
      // careful selection by reflex.
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selecting) _clearSelection();
      },
      child: Scaffold(
        // PRESS AND DRAG TO SELECT, the way every photo app does it.
        //
        // Selecting a holiday meant tapping forty times. The long-press already
        // started selection and then let go of the gesture, so the obvious next
        // motion — keep holding, slide across the ones you want — did nothing.
        //
        // It is a LONG-press drag, not a plain drag, so an ordinary swipe still
        // scrolls the grid. Which tile is under the finger is found by hit-testing
        // for the MetaData wrapper on each tile rather than by computing grid
        // arithmetic: the grid is several slivers with date headers between them,
        // so any sum of row heights would be wrong at exactly the boundaries
        // people drag across.
        // The scrubber floats OVER the grid rather than beside it, so the photos
        // keep the full width. It hides itself when there is not enough to
        // scroll through — a rail next to forty photos is clutter over a problem
        // nobody has.
        body: Stack(
          children: [
            // RawGestureDetector, NOT GestureDetector, for one reason: the hold
            // that starts a selection is two seconds here and GestureDetector
            // gives no way to say so — it hands you Flutter's 500ms and nothing
            // else. Spelling the recognisers out is the only way to set it.
            RawGestureDetector(
              gestures: <Type, GestureRecognizerFactory>{
                LongPressGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                      LongPressGestureRecognizer
                    >(
                      () => LongPressGestureRecognizer(duration: _holdToSelect),
                      // A BLOCK BODY, not a cascade off an arrow. `(r) => r ..a = (d) =>
                      // f(d) ..b = …` parses the second `..` as a cascade on f's result,
                      // which is void — the analyser catches it, but only after it has
                      // looked like a formatting choice.
                      (r) {
                        r.onLongPressStart = (d) =>
                            _dragSelectStart(d.globalPosition);
                        r.onLongPressMoveUpdate = (d) =>
                            _dragSelectMove(d.globalPosition);
                        r.onLongPressEnd = (_) {
                          _dragMode = null;
                          _stopAutoScroll();
                        };
                        r.onLongPressCancel = () {
                          _dragMode = null;
                          _stopAutoScroll();
                        };
                      },
                    ),
                // PINCH TO CHANGE HOW MANY FIT ACROSS, the way every phone gallery
                // does. Spreading two fingers makes the photos bigger, pinching them
                // together fits more on screen — which is how you find one picture
                // in four thousand without scrolling past all of them.
                //
                // Guarded on pointerCount >= 2: a single-finger drag is the scroll,
                // and a scale recogniser that accepts one pointer eats it.
                ScaleGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                      ScaleGestureRecognizer
                    >(ScaleGestureRecognizer.new, (r) {
                      r.onStart = (d) =>
                          _pinchFrom = d.pointerCount >= 2 ? _cols : null;
                      r.onUpdate = _pinch;
                      r.onEnd = (_) => _pinchFrom = null;
                    }),
              },
              child: RefreshIndicator(
                onRefresh: () => _load(reset: true),
                child: CustomScrollView(
                  controller: _scroll,
                  // LOAD AHEAD OF THE FINGER. Flutter builds 250 px past the
                  // edge by default — under one row — so every tile scrolled
                  // into view started its download at that moment. One and a
                  // half screens beyond means the thumbnails are fetched (or
                  // read from the phone) before they are reached, which is
                  // what keeps Google Photos' grid full while scrolling.
                  scrollCacheExtent: const ScrollCacheExtent.viewport(1.5),
                  slivers: [
                    if (!widget.embedded)
                      SliverAppBar.large(title: const Text('Media')),

                    // THE STORAGE PANEL AND THE BACKED-UP TILES USED TO BE HERE, and
                    // they are in Collections now.
                    //
                    // This is the page the app opens on, and Google Photos opens on
                    // photographs — not on a figure about a disk. The panel was a
                    // storage number, a six-tile count card and a backup strip above
                    // the grid: the whole first screen was the app talking about
                    // itself, and the first photograph was a flick away.
                    //
                    // Nothing was deleted. StorageHero and BackedUpGrid moved to the
                    // Collections tab, which is where a library's counts belong and
                    // is one tap from here.
                    if (widget.header != null && _query.isEmpty)
                      SliverToBoxAdapter(child: widget.header),

                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (widget.searchController == null)
                            TextField(
                              controller: _search,
                              onChanged: _typed,
                              textInputAction: TextInputAction.search,
                              decoration: InputDecoration(
                                hintText: _smart
                                    ? 'Describe it — beach, cake, my dog'
                                    : 'Search by name, person, album or year',
                                prefixIcon: Icon(
                                  _smart ? Icons.auto_awesome : Icons.search,
                                ),
                                suffixIcon: _search.text.isEmpty
                                    ? null
                                    : IconButton(
                                        icon: const Icon(Icons.close),
                                        onPressed: () {
                                          _search.clear();
                                          setState(() => _query = '');
                                          _load(reset: true);
                                        },
                                      ),
                              ),
                            ),
                            // Only when there is something to view — no point offering
                            // list/grid on an empty gallery, and keeping it out of the
                            // empty layout is what lets the header fit an iPhone SE.
                            // ONE compact toolbar — view, filters and Smart on a single
                            // line — rather than a full-width view rail and a filter row
                            // stacked before a single photo. Only when there is something
                            // to act on, so an empty gallery stays bare.
                            if (widget.searchController == null &&
                                (_photos.isNotEmpty ||
                                _favesOnly ||
                                _mediaKind.isNotEmpty ||
                                _sort != 'newest' ||
                                _personIds.isNotEmpty)) ...[
                              const SizedBox(height: 8),
                              _toolbar(),
                            ],
                            // TYPING A NAME SHOWS THE PERSON, not only their photos.
                            //
                            // Searching a name already worked — the server matches it
                            // — but nothing on screen ever said so, so it was a
                            // feature nobody could find. Now the faces strip answers
                            // the question being typed: matching people come to the
                            // front under a heading that names the search.
                            if (_query.isNotEmpty &&
                                _namedMatches.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Text(
                                'People matching “$_query”',
                                style: Theme.of(context).textTheme.labelMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 6),
                              SizedBox(
                                height: 78,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: _namedMatches.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(width: 10),
                                  itemBuilder: (ctx, i) {
                                    final person = _namedMatches[i];
                                    final id =
                                        (person['id'] as num?)?.toInt() ?? 0;
                                    return FaceChip(
                                      person: person,
                                      selected: _personIds.contains(id),
                                      // Picking the person REPLACES the typed words.
                                      // Leaving both on would narrow to their photos
                                      // and then filter those by the same name again,
                                      // which reads as the search having lost most of
                                      // the results.
                                      onTap: () {
                                        _search.clear();
                                        setState(() => _query = '');
                                        _togglePerson(person);
                                      },
                                    );
                                  },
                                ),
                              ),
                            ],
                            // THE FACES STRIP IS GONE FROM THIS PAGE.
                            //
                            // It sat permanently across the top, spending a row of
                            // every visit on something most visits never use, and it
                            // could only ever narrow to ONE person. Faces are now in
                            // the filter menu, where several can be combined, and the
                            // whole People screen is a tap away in Collections — which
                            // is where somebody looking for a person goes.
                          ],
                        ),
                      ),
                    ),
                    // ALL THREE ARE `hasScrollBody: false`, AND THAT IS NOT A STYLE
                    // CHOICE. The default pins the child to exactly the space left in
                    // the viewport, which was the whole viewport while these were the
                    // only slivers — so an empty state had a screen to render in and
                    // the default looked correct. The storage panel and the backed-up
                    // grid now sit above them, leaving about 25 points, and
                    // "No photos here yet" overflowed by 61 on an iPhone SE. With
                    // `false` the child takes its own height and the sliver scrolls
                    // when the message is taller than the gap, instead of being
                    // clipped to it.
                    // OFFLINE, BUT THE PHOTOS ARE ALREADY HERE. When the grid
                    // was drawn from what the phone holds (grid_snapshot.dart,
                    // thumb_cache.dart), a failed refresh is a one-line note
                    // above it, not a screen that hides the pictures — which
                    // is what Google Photos does with no signal.
                    if (_error != null && _photos.isNotEmpty)
                      SliverToBoxAdapter(
                        key: const ValueKey('grid-offline-note'),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                          child: Row(
                            children: [
                              Icon(Icons.cloud_off_outlined,
                                  size: 18,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Offline — showing photos saved on this phone',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                              TextButton(
                                onPressed: () => _load(reset: true),
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (_loading)
                      const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (_error != null && _photos.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _Message(
                          text: _error!,
                          onRetry: () => _load(reset: true),
                        ),
                      )
                    else if (_photos.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _Message(
                          // A filtered grid that is empty is not an empty
                          // library, and saying "no photos yet" there reads
                          // as photos having been lost.
                          text: _activeFilters > 0 || _query.isNotEmpty
                              ? 'Nothing matches.\n\n'
                                    'Change the search, or choose Everything '
                                    'in the options.'
                              : 'No photos here yet.\n\n'
                                    'Tap “not backed up yet” above to back up '
                                    'this phone — it takes the whole library, '
                                    'not a selection.',
                        ),
                      )
                    else ...[
                      // THE FACES, INLINE — Colourful only.
                      //
                      // A face is how people look for a photograph: not a date, not a
                      // folder, "the one of Anita at the beach". The app already knew
                      // who was in each picture and kept it three taps down behind a
                      // menu and a sheet, which for anybody who never opened that menu
                      // is the same as not having it at all.
                      //
                      // Classic does not get it, and that is not an oversight: Classic
                      // is the look people already chose, and adding a row to the top
                      // of their photo grid is not a recolour.
                      if (context.skin.isVivid &&
                          stripPeople(_people).isNotEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                            child: PeopleStrip(
                              people: stripPeople(_people),
                              selected: _personIds,
                              onToggle: (p) {
                                _togglePerson(p);
                                _load(reset: true);
                              },
                              onSeeAll: _pickPeople,
                              thumbUrl: (p) {
                                final raw = p['cover_url'] as String?;
                                if (raw == null || raw.isEmpty) return null;
                                return absoluteMedia(
                                  raw,
                                  context.read<Session>().baseUrl ?? '',
                                );
                              },
                            ),
                          ),
                        ),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 0, 8, 6),
                          child: Row(
                            children: [
                              // Days | Months | Years — remembered, as on the web.
                              MediaGroupSwitch(
                                value: _group,
                                onChanged: _setGroup,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _countLabel(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                              // A WAY IN THAT IS NOT A GESTURE. Press-and-hold still
                              // works and is still how most selections will start, but
                              // nothing on screen said so — and a gesture nobody is told
                              // about is a feature half the people never find.
                              //
                              // Here rather than in the app bar because that bar already
                              // carries four icons, and on a 320-point phone a fifth
                              // starts eating the title. This sits directly above the
                              // photographs, beside the number it applies to.
                              //
                              // FLEXIBLE, AND THE LABEL ELLIPSISES. At a 2x text scale
                              // the icon and the word together outgrew what was left of
                              // the row and striped it yellow — found by the shell test
                              // that pumps the whole app at that scale, only once this
                              // screen became the one the app opens on and the test
                              // started rendering it at all.
                              if (!_selecting && _photos.isNotEmpty)
                                Flexible(
                                  child: TextButton.icon(
                                    onPressed: _startSelecting,
                                    icon: const Icon(
                                      Icons.check_circle_outline,
                                      size: 18,
                                    ),
                                    label: const Text(
                                      'Select',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      // Each date section is its own SliverMainAxisGroup so its header
                      // pins to the top like Google Photos — sticking while that month
                      // is on screen and being pushed up by the next, rather than
                      // scrolling away (which is what a plain adapter header did, despite
                      // this file long claiming otherwise).
                      for (final g in groups)
                        SliverMainAxisGroup(
                          slivers: [
                            SliverPersistentHeader(
                              pinned: true,
                              delegate: GalleryStickyHeader(
                                day: g.day,
                                group: _group,
                                count: g.photos.length,
                                videos: _group == MediaGroup.day
                                    ? 0
                                    : g.photos.where((p) => p.isVideo).length,
                                allSelected:
                                    g.photos.isNotEmpty &&
                                    g.photos.every(
                                      (p) => _selected.contains(p.id),
                                    ),
                                onToggle: () => _toggleGroup(g),
                              ),
                            ),
                            // SOLVED, 3 October 2026 — and worth keeping, because the
                            // symptom pointed everywhere except at the cause.
                            //
                            // This grid laid out and painted NOTHING: null geometry, a
                            // maxScrollExtent of 0, no exception anywhere. The Gallery
                            // showed its header and not one photograph. The cause was two
                            // points of disagreement in the sticky header ABOVE it — see
                            // GalleryStickyHeader.build — which stopped the viewport
                            // laying out every sliver that follows. Nothing here was ever
                            // wrong.
                            //
                            // Four things were blamed first and each killed by
                            // measurement, which is the part worth remembering: the tile
                            // widget, the panel above, SliverMainAxisGroup, and the
                            // renderer. The measurement that actually cracked it was
                            // dumping SliverGeometry from the live render tree — paint,
                            // layout and scroll extents per sliver — rather than reading
                            // screenshots, which had twice sent me the wrong way.
                            SliverPadding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 2,
                              ),
                              sliver: _listView
                                  ? _daySliverList(g.photos)
                                  : SliverGrid(
                                      // Not const — the column count is a pinch away from
                                      // changing, which is the whole point.
                                      gridDelegate:
                                          SliverGridDelegateWithFixedCrossAxisCount(
                                            crossAxisCount: _gridCols,
                                            mainAxisSpacing: 2,
                                            crossAxisSpacing: 2,
                                          ),
                                      delegate: SliverChildBuilderDelegate(
                                        // MetaData carries the id into the render tree so a drag
                                        // can hit-test for it. `opaque` so the tile is found even
                                        // where its child would not itself be hit.
                                        (ctx, i) => MetaData(
                                          metaData: g.photos[i].id,
                                          behavior: HitTestBehavior.opaque,
                                          child: PhotoTile(
                                            photo: g.photos[i],
                                            selecting: _selecting,
                                            selected: _selected.contains(
                                              g.photos[i].id,
                                            ),
                                            // While selecting, a tap TOGGLES rather than opening.
                                            // That is the convention on both platforms and the one
                                            // thing here that must not surprise anybody.
                                            //
                                            // Opened against the WHOLE loaded list, not just this
                                            // day, so swiping carries on across dates the way it
                                            // does in any gallery worth the name.
                                            onOpen: () {
                                              if (_selecting) {
                                                _toggle(g.photos[i]);
                                                return;
                                              }
                                              Navigator.of(context).push(
                                                MaterialPageRoute(
                                                  builder: (_) => PhotoViewer(
                                                    photos: _photos,
                                                    initialIndex: _photos
                                                        .indexOf(g.photos[i]),
                                                    onChanged: () =>
                                                        _load(reset: true),
                                                  ),
                                                ),
                                              );
                                            },
                                            // No onLongPress here: the grid's own long-press
                                            // handles it, and two long-press recognisers competing
                                            // for the same gesture means the drag never starts.
                                          ),
                                        ),
                                        childCount: g.photos.length,
                                      ),
                                    ),
                            ),
                          ],
                        ),
                      if (_more)
                        const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Center(child: CircularProgressIndicator()),
                          ),
                        ),
                      // Room under the last row for the floating selection
                      // bar, so it never sits over photos that cannot scroll
                      // out from beneath it.
                      SliverToBoxAdapter(
                        child: SizedBox(height: _selecting ? 104 : 24),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            DateScrubber(controller: _scroll, labelAt: _dateAtFraction),
            // THE FLOATING SELECTION BAR — the web's `.selbar` with labelled
            // SelAct buttons. Only while selecting, and at the BOTTOM: on a
            // phone the top of the screen is out of thumb reach, and these are
            // the actions taken repeatedly. Every action carries its word, so
            // nobody has to guess what a symbol does.
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SnSelectionBar(
                key: const ValueKey('media-selection-bar'),
                visible: _selecting,
                count: _selected.length,
                countLabel: _selected.isEmpty ? 'Select photos' : null,
                busy: _busy,
                onClose: _clearSelection,
                onSelectAll: _selectAllLoaded,
                actions: [
                  SnSelAction(
                    icon: Icons.ios_share,
                    label: 'Share',
                    onTap: _selected.isEmpty ? null : _shareSelected,
                  ),
                  SnSelAction(
                    icon: Icons.photo_album_outlined,
                    label: 'Album',
                    onTap: _selected.isEmpty ? null : _addToAlbum,
                  ),
                  SnSelAction(
                    icon: Icons.star_outline_rounded,
                    // "Star", not "Favourite": five labels share a 360dp bar.
                    label: 'Star',
                    onTap: _selected.isEmpty ? null : _favouriteSelected,
                  ),
                  SnSelAction(
                    icon: Icons.archive_outlined,
                    label: 'Archive',
                    onTap: _selected.isEmpty ? null : _archiveSelected,
                  ),
                  SnSelAction(
                    icon: Icons.delete_outline_rounded,
                    label: 'Delete',
                    danger: true,
                    onTap: _selected.isEmpty ? null : _deleteSelected,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pins a date header to the top while its section is on screen, the way Google
/// Photos does. Opaque, because the photos scroll underneath it and a see-through
/// bar over them reads as a rendering glitch.
/// PUBLIC so a test can put it in a viewport. It was private, and the defect
/// it carried — a child two points shorter than the extent it declared, which
/// silently stopped the viewport laying out every sliver after it — could not
/// be reached from a test while it stayed that way.
class GalleryStickyHeader extends SliverPersistentHeaderDelegate {
  GalleryStickyHeader({
    required this.day,
    this.monthOnly = false,
    MediaGroup? group,
    required this.allSelected,
    required this.onToggle,
    this.count = 0,
    this.videos = 0,
  }) : group = group ?? (monthOnly ? MediaGroup.month : MediaGroup.day);
  final DateTime day;

  /// Older spelling of `group: MediaGroup.month`, kept for callers and tests.
  final bool monthOnly;
  final MediaGroup group;
  final bool allSelected;
  final VoidCallback onToggle;

  /// How many items the group holds — the count pill and "Select all N".
  final int count;

  /// How many of them are videos, for the "312 photos · 14 videos" line under
  /// a month or year (the web shows it only there, never per day).
  final int videos;

  /// Day bars are the compact size; a month or year heads far more photos and
  /// is a size up, as on the web (32 vs 38 there, plus touch room here).
  double get _extent => group == MediaGroup.day ? 44 : 48;

  @override
  double get minExtent => _extent;
  @override
  double get maxExtent => _extent;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    // THE CHILD MUST FILL THE EXTENT THIS DELEGATE DECLARES, and the header's
    // own SizedBox is what guarantees it rather than leaving the two to agree
    // by arithmetic.
    //
    // A row that measured 44 against a declared maxExtent of 46 once stopped
    // the viewport laying out EVERY SLIVER AFTER THIS ONE: the photo grid came
    // back with a null geometry, maxScrollExtent collapsed to 0, and NO
    // EXCEPTION WAS THROWN ANYWHERE. The Gallery drew its header and not one
    // photograph. sticky_header_test.dart pins it.
    return MediaGroupHeader(
      height: maxExtent,
      label: mediaGroupLabel(day, group),
      group: group,
      count: count,
      sub: group == MediaGroup.day ? null : mediaMixLabel(count - videos, videos),
      allSelected: allSelected,
      onToggle: onToggle,
    );
  }

  @override
  bool shouldRebuild(covariant GalleryStickyHeader old) =>
      old.day != day ||
      old.group != group ||
      old.count != count ||
      old.videos != videos ||
      old.allSelected != allSelected;
}

/// One face along the top of the gallery.
///
/// The name is shown when there is one. The clustering calls unnamed faces
/// "Person 3", which is not a name and is worth nothing under a picture of
/// somebody — the count is the thing that helps you recognise which face you
/// are looking for, so that is what goes there instead. It says "411 photos"
/// and not "411": a bare number under a face reads as a fault, which is exactly
/// how it was reported.
///
/// THE COVER URL MUST BE MADE ABSOLUTE, like every other image in this app.
/// The server mints `/api/gallery/media/thumb/<name>?t=<signature>` — a RELATIVE
/// path — and Image.network cannot resolve one, so every face fell to the
/// errorBuilder and the whole strip showed grey silhouettes. It looked like face
/// detection had failed; the faces were found and the pictures were simply never
/// fetched. The same rule is spelled out in photo_tile.dart, _daySliverList
/// above, library_tabs.dart and collections_home.dart — this was the one place
/// that forgot it.
class FaceChip extends StatelessWidget {
  const FaceChip({
    super.key,
    required this.person,
    required this.selected,
    required this.onTap,
  });
  final Map<String, dynamic> person;
  final bool selected;
  final VoidCallback onTap;

  bool get _unnamed {
    final n = '${person['name'] ?? ''}'.trim();
    return n.isEmpty ||
        RegExp(r'^Person\s*\d+$', caseSensitive: false).hasMatch(n);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final raw = person['cover_url'] as String?;
    final url = (raw == null || raw.isEmpty)
        ? null
        : absoluteMedia(raw, context.read<Session>().baseUrl ?? '');
    final count = (person['count'] as num?)?.toInt() ?? 0;
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 58,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? theme.colorScheme.primary
                      : Colors.transparent,
                  width: 2.5,
                ),
              ),
              // The face, cropped from wherever it was found — the whole
              // photo in a circle is a shoulder on any group shot.
              child: FaceCircle(
                imageUrl: url,
                box: person['box'] is Map
                    ? (person['box'] as Map).cast<String, dynamic>()
                    : null,
                size: 52,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              _unnamed
                  ? '$count ${count == 1 ? 'photo' : 'photos'}'
                  : '${person['name']}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.onRetry});
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, textAlign: TextAlign.center),
          if (onRetry != null) ...[
            const SizedBox(height: 16),
            FilledButton.tonal(
              onPressed: onRetry,
              child: const Text('Try again'),
            ),
          ],
        ],
      ),
    ),
  );
}
