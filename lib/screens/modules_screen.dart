/// Modules — every part of SafeNest, with what needs attention on it.
///
/// The web app's second tab, and it is not a plain menu: each tile carries its
/// count, and anything wanting attention carries a badge. /api/dashboard already
/// returns moduleTotals and moduleAttention for exactly this, so the phone shows
/// the same numbers the laptop does rather than a list of names.
///
/// The order is the PERSON'S to set: tap Arrange, then drag a tile onto where it
/// should go. The chosen order is saved on the phone (see customize.dart) and
/// survives a new module being added — see Customize.apply.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../customize.dart';
import '../modules.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/module_tile.dart' show gradientFor;

typedef _Mod = ({
  String key,
  String label,
  IconData icon,
  Color colour,
  String blurb,
});

class ModulesScreen extends StatefulWidget {
  const ModulesScreen({
    super.key,
    required this.onOpen,
    this.allowed,
    this.refreshTick = 0,
    this.debugTotals,
  });
  final void Function(String key) onOpen;
  final Set<String>? allowed;

  /// Counts, supplied instead of fetched. Tests only.
  ///
  /// The screen's layout depends on WHICH modules have a count, because a tile
  /// with no number is one line shorter than its neighbours — and that is a
  /// difference no test could ever see while every tile in a test was equally
  /// blank. The seam exists because the bug did.
  final Map<String, dynamic>? debugTotals;

  /// Home bumps this when a pushed module returns, so a newly added habit's
  /// count is re-read instead of the tile keeping the number it loaded once.
  final int refreshTick;

  @override
  State<ModulesScreen> createState() => _ModulesScreenState();
}

class _ModulesScreenState extends State<ModulesScreen> {
  Map<String, dynamic> _totals = {};
  Map<String, dynamic> _attention = {};
  bool _loading = true;
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _load();
    Customize.ensureLoaded().then((_) {
      if (mounted) setState(() {});
    });
    Customize.revision.addListener(_onCustomize);
  }

  @override
  void dispose() {
    Customize.revision.removeListener(_onCustomize);
    super.dispose();
  }

  void _onCustomize() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(ModulesScreen old) {
    super.didUpdateWidget(old);
    if (widget.refreshTick != old.refreshTick) _load();
  }

  Future<void> _load() async {
    if (widget.debugTotals != null) {
      setState(() {
        _totals = Map<String, dynamic>.from(widget.debugTotals!);
        _loading = false;
      });
      return;
    }
    try {
      final d = await context.read<Session>().api.get('/api/dashboard');
      if (d is Map && mounted) {
        setState(() {
          _totals = Map<String, dynamic>.from(d['moduleTotals'] ?? {});
          _attention = Map<String, dynamic>.from(d['moduleAttention'] ?? {});
          _loading = false;
        });
        return;
      }
    } catch (_) {
      /* counts are a nicety; the tiles still work without them */
    }
    if (mounted) setState(() => _loading = false);
  }

  /// Every module the app can open, in the web app's order — the seven record
  /// ones plus Gallery, Documents and Vault, which are screens of their own.
  List<_Mod> get _all => [
    for (final m in kModules)
      (
        key: m.key,
        label: m.label,
        icon: m.icon,
        colour: m.colour,
        blurb: m.blurb,
      ),
    (
      key: 'habits',
      label: 'Habits',
      icon: Icons.local_fire_department_outlined,
      colour: kModuleColours['habits']!,
      blurb: 'Build a routine, keep the streak',
    ),
    (
      key: 'gallery',
      label: moduleName('gallery'),
      icon: Icons.photo_library_outlined,
      colour: kModuleColours['gallery']!,
      blurb: 'Every photo and video, backed up here',
    ),
    (
      key: 'documents',
      label: moduleName('documents'),
      icon: Icons.folder_outlined,
      colour: kModuleColours['documents']!,
      blurb: 'Your files — bills, IDs and paperwork',
    ),
    (
      key: 'sheets',
      label: 'Sheets',
      icon: Icons.table_chart_outlined,
      colour: kModuleColours['sheets']!,
      blurb: 'Edit spreadsheets, saved as you type',
    ),
    (
      key: 'docs',
      label: 'Docs',
      icon: Icons.description_outlined,
      colour: kModuleColours['docs']!,
      blurb: 'Write Word documents, saved as you type',
    ),
    (
      key: 'vault',
      label: 'Vault',
      icon: Icons.lock_outline,
      colour: kModuleColours['vault']!,
      blurb: 'Passwords, encrypted',
    ),
    (
      key: 'notes',
      label: 'Notes',
      icon: Icons.lightbulb_outline,
      colour: kModuleColours['notes']!,
      blurb: 'Quick notes and checklists',
    ),
    (
      key: 'memory',
      label: 'Life Memory',
      icon: Icons.auto_stories_outlined,
      colour: kModuleColours['memory']!,
      blurb: 'Say it once, find it for ever',
    ),
    (
      key: 'track',
      label: 'Track Me',
      icon: Icons.timeline,
      colour: kModuleColours['track']!,
      blurb: 'Where you were, on any day',
    ),
  ];

  /// The tiles to show: the saved order, filtered to what this account may see.
  List<_Mod> _tiles() {
    final allowed = widget.allowed;
    final byKey = {for (final m in _all) m.key: m};
    // THE TWO MAIN ONES LEAD, unless the person has arranged the grid
    // themselves — then their order wins, every time. This only changes where
    // the tiles START: photographs and files are what SafeNest is for, and
    // they were sitting eighth and ninth behind seven record modules.
    final rest = _all.map((m) => m.key).where((k) => !kMainModules.contains(k));
    final natural = [
      for (final k in kMainModules)
        if (byKey.containsKey(k)) k,
      ...rest,
    ];
    final ordered = Customize.apply(Customize.moduleOrder, natural);
    return [
      for (final k in ordered)
        // Sheets and Docs are documents on the server, so whoever may see
        // Documents may see both.
        if (byKey[k] != null &&
            (allowed == null ||
                allowed.contains(k == 'sheets' || k == 'docs' ? 'documents' : k)))
          byKey[k]!,
    ];
  }

  /// Move [moved] to sit where [onto] is. Reordered across the FULL set of keys,
  /// not just the visible ones, so the saved order stays complete.
  Future<void> _reorder(String moved, String onto) async {
    if (moved == onto) return;
    final natural = _all.map((m) => m.key).toList();
    final order = Customize.apply(Customize.moduleOrder, natural);
    order.remove(moved);
    final idx = order.indexOf(onto);
    order.insert(idx < 0 ? order.length : idx, moved);
    await Customize.setModuleOrder(order);
  }

  /// The sections of the Bold+ Modules page, as designed. Keys not listed
  /// here (a module added later) land in "More" rather than vanishing.
  static const _sections = <(String, List<String>)>[
    ('Your library', ['gallery', 'documents', 'sheets', 'docs']),
    ('Money', ['expenses', 'cards', 'loans', 'insurance', 'investments']),
    ('Daily life', ['reminders', 'todos', 'habits', 'notes', 'memory']),
    ('Safety', ['vault', 'track']),
  ];

  String _countLine(String key, Object? count, int attention) {
    if (attention > 0) return '$attention need${attention == 1 ? 's' : ''} you';
    if (_loading) return ' ';
    if (count == null) return 'Open';
    final n = count is num ? count.toInt() : int.tryParse('$count');
    if (n == null) return '$count';
    final noun = switch (key) {
      'gallery' => 'photos',
      'documents' => 'files',
      'sheets' => 'sheets',
      'docs' => 'docs',
      'notes' => 'notes',
      'reminders' => 'reminders',
      'habits' => 'habits',
      'vault' => 'entries',
      'cards' => 'cards',
      'loans' => 'loans',
      _ => 'items',
    };
    return '${vividCountOf(n)} $noun';
  }

  Widget _buildBold(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.skin;
    final tiles = _tiles();
    final byKey = {for (final m in tiles) m.key: m};
    final placed = <String>{for (final s in _sections) ...s.$2};
    final more = [
      for (final m in tiles)
        if (!placed.contains(m.key)) m.key,
    ];
    final sections = [
      for (final s in _sections)
        (
          s.$1,
          // The person's own order WITHIN each section, from Arrange.
          [
            for (final m in tiles)
              if (s.$2.contains(m.key)) m.key,
          ],
        ),
      if (more.isNotEmpty) ('More', more),
    ];

    return Scaffold(
      appBar: AppBar(
        // The design puts the title on the page, not on a coloured bar: this
        // screen is every colour at once, so it has none of its own.
        backgroundColor: theme.scaffoldBackgroundColor,
        foregroundColor: theme.colorScheme.onSurface,
        systemOverlayStyle: theme.brightness == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        titleTextStyle: theme.textTheme.headlineSmall?.copyWith(
          fontWeight: FontWeight.w900,
          fontSize: 28,
          letterSpacing: -0.5,
        ),
        shape: const RoundedRectangleBorder(),
        title: const Text('Modules'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: OutlinedButton.icon(
              style: compactButtonStyle,
              onPressed: () => setState(() => _editing = true),
              icon: const Icon(Icons.tune, size: 18),
              label: const Text('Arrange'),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 120),
          children: [
            for (final (title, keys) in sections)
              if (keys.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 14, 4, 10),
                  child: Text(
                    title.toUpperCase(),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.9,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                LayoutBuilder(
                  builder: (context, c) {
                    final w = (c.maxWidth - 20) / 3;
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final k in keys)
                          SizedBox(
                            width: w,
                            child: _BoldModCard(
                              key: ValueKey('bold-mod-$k'),
                              // "Photos", not "Photos & videos": a third of
                              // the screen is too narrow and it cut to
                              // "Photos & vid…" on the emulator.
                              label: k == 'gallery'
                                  ? moduleShortName('gallery')
                                  : byKey[k]!.label,
                              icon: byKey[k]!.icon,
                              colour: t.module(k),
                              line: _countLine(
                                k,
                                _totals[k] ??
                                    _totals[k == 'todos' ? 'todo' : k],
                                (_attention[k] ??
                                        _attention[k == 'todos' ? 'todo' : k] ??
                                        0)
                                    as int,
                              ),
                              onTap: () => widget.onOpen(k),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Bold+ shows the sectioned cards; Arrange still uses the drag grid
    // below, which is what reordering needs.
    if (context.skin.isBold && !_editing) return _buildBold(context);
    final tiles = _tiles();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Modules'),
        actions: [
          if (_editing && Customize.moduleOrder.isNotEmpty)
            TextButton(
              onPressed: () async {
                await Customize.reset();
              },
              child: const Text('Reset'),
            ),
          TextButton.icon(
            onPressed: () => setState(() => _editing = !_editing),
            icon: Icon(_editing ? Icons.check : Icons.tune, size: 18),
            label: Text(_editing ? 'Done' : 'Arrange'),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_editing)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: kBrand.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  const Icon(Icons.drag_indicator, size: 18, color: kBrand),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Drag a tile onto where you want it. Your order is '
                      'saved on this phone.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              child: GridView.builder(
                // PACKED LIKE A PHONE'S OWN APP GRID, which is what the owner
                // asked for and what this screen is competing with. At 0.80
                // with 12 of spacing a row was 140 tall for 94 of content, so
                // fifteen modules needed four and a half screens of scrolling
                // to see and the grid read as sparse rather than calm. Five
                // rows fit now, and the icons are what fills the screen
                // instead of the gaps between them.
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 24),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 6,
                  mainAxisSpacing: 6,
                  childAspectRatio: 0.97,
                ),
                itemCount: tiles.length,
                itemBuilder: (ctx, i) {
                  final m = tiles[i];
                  final count =
                      _totals[m.key] ??
                      _totals[m.key == 'todos' ? 'todo' : m.key];
                  final attn =
                      (_attention[m.key] ??
                              _attention[m.key == 'todos' ? 'todo' : m.key] ??
                              0)
                          as int;
                  final tile = _ModTile(
                    label: m.label,
                    icon: m.icon,
                    colour: m.colour,
                    count: _loading ? null : count,
                    attention: attn,
                    editing: _editing,
                    onTap: _editing ? null : () => widget.onOpen(m.key),
                  );
                  if (!_editing) return tile;
                  // Drag one tile onto another to drop it into that slot.
                  return DragTarget<String>(
                    onWillAcceptWithDetails: (d) => d.data != m.key,
                    onAcceptWithDetails: (d) => _reorder(d.data, m.key),
                    builder: (ctx, cand, rej) {
                      final hovering = cand.isNotEmpty;
                      return AnimatedScale(
                        scale: hovering ? 1.10 : 1.0,
                        duration: const Duration(milliseconds: 120),
                        child: LongPressDraggable<String>(
                          data: m.key,
                          // A short delay so a scroll is not read as a drag.
                          delay: const Duration(milliseconds: 120),
                          feedback: Material(
                            color: Colors.transparent,
                            child: SizedBox(
                              width: 108,
                              height: 118,
                              child: tile,
                            ),
                          ),
                          childWhenDragging: Opacity(
                            opacity: 0.25,
                            child: tile,
                          ),
                          child: tile,
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "12,480" — thousands grouped.
String vividCountOf(int v) {
  final s = v.abs().toString();
  final b = StringBuffer(v < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// A Bold+ module card: the module's gradient, its icon, its name, and one
/// line of what is in it — "326 files", "3 need you".
class _BoldModCard extends StatelessWidget {
  const _BoldModCard({
    super.key,
    required this.label,
    required this.icon,
    required this.colour,
    required this.line,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color colour;
  final String line;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: boldFill(colour),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: colour.withValues(alpha: 0.22),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Stack(
            children: [
              Positioned(
                right: -16,
                top: -16,
                child: Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.12),
                  ),
                ),
              ),
              SizedBox(
                height: 96,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 10, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(icon, color: Colors.white, size: 23),
                      const Spacer(),
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      Text(
                        line,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A module tile: a soft card tinted in the module's colour, a large gradient
/// icon chip, the name, and its count. The gradient chip and the tint are what
/// lift it from "a glyph on the background" to something that looks built —
/// each module keeps its own colour identity across the whole screen.
class _ModTile extends StatelessWidget {
  const _ModTile({
    required this.label,
    required this.icon,
    required this.colour,
    required this.count,
    required this.attention,
    required this.onTap,
    this.editing = false,
  });

  final String label;
  final IconData icon;
  final Color colour;
  final Object? count;
  final int attention;
  final VoidCallback? onTap;
  final bool editing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (light, deep) = gradientFor(colour);
    final card = theme.colorScheme.surface;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        // NO TINTED CARD BEHIND EACH TILE, and that is the whole difference
        // between the grid as it was and the reference the owner sent. Fifteen
        // pastel panels, each with its own border, is fifteen competing
        // rectangles; the icons are already strongly coloured and a panel in
        // the same hue only dilutes them. On a white card the tiles read as
        // objects on a surface, which is what gives that layout its calm.
        child: Ink(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(20)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
            // TOP-ALIGNED, NOT CENTRED, and that is a bug fix rather than a
            // tidy-up. A module with no count is one line shorter, so centring
            // it in the cell pushed its icon DOWN — "Notes" sat visibly below
            // "Documents" and "Vault" in the same row, which reads as a
            // misplaced tile rather than as a missing number. Aligning to the
            // top puts every icon on the same line whatever is under it.
            child: Column(
              mainAxisAlignment: MainAxisAlignment.start,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [light, deep],
                        ),
                        borderRadius: BorderRadius.circular(18),
                        boxShadow: [
                          // IN THE TILE'S OWN HUE, never grey. A grey shadow under
                          // a blue square reads as a sticker on paper; a blue one
                          // reads as a lit object, and that is most of what makes
                          // the reference look the way it does.
                          BoxShadow(
                            color: deep.withValues(alpha: 0.34),
                            blurRadius: 12,
                            offset: const Offset(0, 5),
                          ),
                        ],
                      ),
                      child: Icon(icon, size: 28, color: Colors.white),
                    ),
                    // While arranging, a drag handle in the corner instead of a
                    // count badge — it says "this moves" without a word.
                    if (editing)
                      Positioned(
                        top: -6,
                        right: -6,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: card,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.15),
                                blurRadius: 4,
                              ),
                            ],
                          ),
                          child: Icon(
                            Icons.drag_indicator,
                            size: 15,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    else if (attention > 0)
                      Positioned(
                        top: -6,
                        right: -6,
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 20),
                          height: 20,
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          decoration: BoxDecoration(
                            color: kDanger,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: card, width: 2),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            attention > 9 ? '9+' : '$attention',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              height: 1,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 7),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (count != null && !editing) ...[
                  const SizedBox(height: 2),
                  Text(
                    '$count',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurfaceVariant,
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
