/// The coloured module banner and category chips — the phone half of the
/// web's `.files-band` / `.mod-band` (ModuleScreen in screens/Scaffold.tsx)
/// and `.fb-chip`.
///
/// One banner shape everywhere: back, the module's icon on a frosted tile,
/// title and a count line, a white primary "New" button in the banner's ink,
/// an optional search field, and up to three figures. It is parameterised by
/// the web's four variables — `--fb1/--fb2/--fb3` (gradient stops) and
/// `--fbt` (the ink used on white, e.g. the New button's text) — via
/// [SnBannerColours], with presets for the banners the web already has.
///
/// On a phone it stacks: the title row first, then search, then the figures,
/// so nothing is squeezed into one line the way a desktop band can afford.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'sn_tone.dart';

/// `--fb1 --fb2 --fb3 --fbt`.
class SnBannerColours {
  const SnBannerColours(this.c1, this.c2, this.c3, this.ink);

  /// Darkest stop (left), middle stop, lightest stop (right).
  final Color c1, c2, c3;

  /// The banner's ink on white: the New button's text and icon.
  final Color ink;

  /// `.mod-band`: derived from one module colour, as the web does with `--mod`.
  factory SnBannerColours.fromTone(Color tone) => SnBannerColours(
        snMix(tone, 0.78, Colors.black),
        tone,
        snMix(tone, 0.62, Colors.white),
        snMix(tone, 0.85, Colors.black),
      );

  /// Files (green).
  static const files = SnBannerColours(Color(0xFF15803D), Color(0xFF16A34A), Color(0xFF22C55E), Color(0xFF15803D));

  /// Media (blue → indigo → violet).
  static const media = SnBannerColours(Color(0xFF1D4ED8), Color(0xFF4F46E5), Color(0xFF8B5CF6), Color(0xFF4338CA));

  /// Expenses (orange).
  static const expenses = SnBannerColours(Color(0xFFC2410C), Color(0xFFEA580C), Color(0xFFF59E0B), Color(0xFFC2410C));

  /// The recycle bin (slate, with a red primary for "Empty bin").
  static const bin = SnBannerColours(Color(0xFF334155), Color(0xFF475569), Color(0xFF94A3B8), Color(0xFFB91C1C));

  LinearGradient get gradient => LinearGradient(
        begin: const Alignment(-1, -0.6),
        end: const Alignment(1, 0.6),
        colors: [c1, c2, c3],
        stops: const [0, 0.55, 1],
      );

  /// Left to right only, so the status strip above a bleeding banner and the
  /// banner's own top edge are the same colours at every x: no seam.
  LinearGradient get bandGradient => LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [c1, c2, c3],
        stops: const [0, 0.55, 1],
      );
}

/// A drop-in for the `SafeArea` a banner screen's body already has: the same
/// insets, plus [SnStatusBand] behind the status bar. Use it as the Scaffold's
/// body (no app bar), with the banner set to `bleed: true`.
class SnBandSafeArea extends StatelessWidget {
  const SnBandSafeArea({super.key, required this.colours, this.bottom = true, required this.child});
  final SnBannerColours colours;
  final bool bottom;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      SnStatusBand(colours: colours, child: SafeArea(bottom: bottom, child: child));
}

/// Paints the status bar in a banner's colours and keeps it there while the
/// page scrolls, with light status-bar icons over it. Wrap the Scaffold (it
/// needs the unremoved top padding), and give the banner `bleed: true`.
class SnStatusBand extends StatelessWidget {
  const SnStatusBand({super.key, required this.colours, required this.child});
  final SnBannerColours colours;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
      child: Stack(children: [
        child,
        if (top > 0)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: top,
            child: IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(gradient: colours.bandGradient))),
          ),
      ]),
    );
  }
}

enum SnStatTone { good, warn }

/// One figure in the banner: "Outstanding  ₹12.5L".
class SnBannerStat {
  const SnBannerStat({required this.label, required this.value, this.tone, this.hint});
  final String label;
  final String value;

  /// good → a green dot after the value; warn → an amber wash and a yellow dot.
  final SnStatTone? tone;

  /// A longer explanation, shown as a tooltip on long-press.
  final String? hint;
}

class SnModuleBanner extends StatelessWidget {
  const SnModuleBanner({
    super.key,
    required this.title,
    required this.icon,
    this.subtitle,
    this.colours = SnBannerColours.media,
    this.onBack,
    this.onNew,
    this.newLabel = 'New',
    this.newIcon = Icons.add_rounded,
    this.actions = const [],
    this.searchHint,
    this.searchController,
    this.onSearchChanged,
    this.onSearchSubmitted,
    this.stats = const [],
    this.bottom,
    this.margin = const EdgeInsets.fromLTRB(14, 8, 14, 10),
    this.bleed = false,
  });

  /// The banner is the top of the screen: edge to edge, square at the top and
  /// flush under the status bar, so the strip [SnStatusBand] paints behind the
  /// clock and the banner read as one header. Without it an iPhone showed a
  /// white band above every module's colour, with the clock white on white.
  final bool bleed;

  final String title;
  final IconData icon;

  /// The count line under the title: "128 files", "3 due this week".
  final String? subtitle;
  final SnBannerColours colours;

  /// Shows a back button at the start when set.
  final VoidCallback? onBack;

  /// Shows the white primary button when set.
  final VoidCallback? onNew;
  final String newLabel;
  final IconData newIcon;

  /// Extra controls before the New button — use [SnBannerButton].
  final List<Widget> actions;

  /// The search field shows when [onSearchChanged] or [searchController] is set.
  final String? searchHint;
  final TextEditingController? searchController;
  final ValueChanged<String>? onSearchChanged;
  final ValueChanged<String>? onSearchSubmitted;

  /// Up to three figures (`.mod-stats`); more are ignored, as on the web.
  final List<SnBannerStat> stats;

  /// Anything else inside the banner, under the figures.
  final Widget? bottom;
  final EdgeInsetsGeometry margin;

  bool get _hasSearch => onSearchChanged != null || searchController != null;

  @override
  Widget build(BuildContext context) {
    final shown = stats.take(3).toList();
    return Container(
      margin: bleed ? const EdgeInsets.only(bottom: 10) : margin,
      decoration: BoxDecoration(
        gradient: bleed ? colours.bandGradient : colours.gradient,
        borderRadius: bleed
            ? const BorderRadius.vertical(bottom: Radius.circular(24))
            : BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(color: colours.c1.withValues(alpha: 0.45), blurRadius: 24, offset: const Offset(0, 10), spreadRadius: -12),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(children: [
        const Positioned(right: -40, top: -80, child: SnHeaderCircle(size: 180, opacity: 0.09)),
        const Positioned(left: 60, bottom: -110, child: SnHeaderCircle(size: 170, opacity: 0.07)),
        Padding(
          padding: bleed ? const EdgeInsets.fromLTRB(16, 6, 16, 16) : const EdgeInsets.fromLTRB(12, 12, 12, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              if (onBack != null) ...[
                _FrostButton(icon: Icons.chevron_left_rounded, tooltip: 'Back', onTap: onBack!),
                const SizedBox(width: 8),
              ],
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, size: 21, color: Colors.white),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 19, height: 1.15, fontWeight: FontWeight.w800)),
                  if (subtitle != null)
                    Text(subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.92), fontSize: 12.5)),
                ]),
              ),
              for (final a in actions) ...[const SizedBox(width: 6), a],
              if (onNew != null) ...[
                const SizedBox(width: 8),
                SnBannerButton(label: newLabel, icon: newIcon, onTap: onNew, primary: true, ink: colours.ink),
              ],
            ]),
            if (_hasSearch) ...[
              const SizedBox(height: 10),
              _BannerSearch(
                hint: searchHint ?? 'Search',
                controller: searchController,
                onChanged: onSearchChanged,
                onSubmitted: onSearchSubmitted,
              ),
            ],
            if (shown.isNotEmpty) ...[
              const SizedBox(height: 10),
              Row(children: [
                for (var i = 0; i < shown.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(child: _StatBox(stat: shown[i])),
                ],
              ]),
            ],
            if (bottom != null) ...[const SizedBox(height: 10), bottom!],
          ]),
        ),
      ]),
    );
  }
}

/// `.fb-btn` (frosted outline) or, with [primary], `.fb-new` (white, in the
/// banner's [ink]). At least 44dp tall.
class SnBannerButton extends StatelessWidget {
  const SnBannerButton({
    super.key,
    required this.label,
    this.icon,
    required this.onTap,
    this.primary = false,
    this.ink,
    this.showLabel = true,
  });
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool primary;

  /// Text colour of a primary button (the banner's `--fbt`).
  final Color? ink;

  /// Icon only (label becomes the tooltip) — for a crowded phone row.
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final fg = primary ? (ink ?? const Color(0xFF15803D)) : Colors.white;
    final child = Opacity(
      opacity: onTap == null ? 0.6 : 1,
      child: Material(
        color: primary ? Colors.white : Colors.white.withValues(alpha: 0.14),
        elevation: 0,
        shadowColor: Colors.black26,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: primary ? BorderSide.none : BorderSide(color: Colors.white.withValues(alpha: 0.5)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            height: 44,
            constraints: const BoxConstraints(minWidth: 44),
            padding: EdgeInsets.symmetric(horizontal: showLabel ? 14 : 0),
            alignment: Alignment.center,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) Icon(icon, size: 18, color: fg),
              if (icon != null && showLabel) const SizedBox(width: 6),
              if (showLabel)
                Flexible(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: fg)),
                ),
            ]),
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      label: showLabel ? null : label,
      child: showLabel ? child : Tooltip(message: label, child: child),
    );
  }
}

class _FrostButton extends StatelessWidget {
  const _FrostButton({required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Material(
          color: Colors.white.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: SizedBox(width: 44, height: 44, child: Icon(icon, color: Colors.white, size: 26)),
          ),
        ),
      );
}

class _BannerSearch extends StatefulWidget {
  const _BannerSearch({required this.hint, this.controller, this.onChanged, this.onSubmitted});
  final String hint;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<_BannerSearch> createState() => _BannerSearchState();
}

class _BannerSearchState extends State<_BannerSearch> {
  TextEditingController? _own;
  TextEditingController get _c => widget.controller ?? (_own ??= TextEditingController());

  @override
  void initState() {
    super.initState();
    _c.addListener(_refresh);
  }

  void _refresh() => setState(() {});

  @override
  void dispose() {
    _c.removeListener(_refresh);
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [BoxShadow(color: Color(0x1F000000), blurRadius: 18, offset: Offset(0, 6))],
      ),
      padding: const EdgeInsets.only(left: 12),
      child: Row(children: [
        const Icon(Icons.search_rounded, size: 20, color: Color(0xFF64748B)),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: _c,
            onChanged: widget.onChanged,
            onSubmitted: widget.onSubmitted,
            textInputAction: TextInputAction.search,
            style: const TextStyle(fontSize: 15, color: Color(0xFF0F172A)),
            cursorColor: const Color(0xFF0F172A),
            decoration: InputDecoration(
              hintText: widget.hint,
              hintStyle: const TextStyle(color: Color(0xFF94A3B8)),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
              isDense: true,
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ),
        if (_c.text.isNotEmpty)
          IconButton(
            tooltip: 'Clear search',
            icon: const Icon(Icons.close_rounded, size: 18, color: Color(0xFF475569)),
            onPressed: () {
              _c.clear();
              widget.onChanged?.call('');
            },
          )
        else
          const SizedBox(width: 8),
      ]),
    );
  }
}

class _StatBox extends StatelessWidget {
  const _StatBox({required this.stat});
  final SnBannerStat stat;

  @override
  Widget build(BuildContext context) {
    final warn = stat.tone == SnStatTone.warn;
    final dot = switch (stat.tone) {
      SnStatTone.good => const Color(0xFF86EFAC),
      SnStatTone.warn => const Color(0xFFFDE047),
      null => null,
    };
    final box = Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 8, 7),
      decoration: BoxDecoration(
        color: warn ? const Color(0xFFFFEDD5).withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: warn ? const Color(0xFFFED7AA).withValues(alpha: 0.7) : Colors.white.withValues(alpha: 0.22),
        ),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(stat.label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.85),
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
            )),
        const SizedBox(height: 1),
        Row(children: [
          Flexible(
            child: Text(stat.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 16, height: 1.25, fontWeight: FontWeight.w800)),
          ),
          if (dot != null) ...[
            const SizedBox(width: 6),
            Container(width: 7, height: 7, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          ],
        ]),
      ]),
    );
    return stat.hint == null ? box : Tooltip(message: stat.hint!, child: box);
  }
}

// ═════════════════════════════════════════════════════════════ chips

/// `.fb-chip` — a category chip in its own colour [colour] (`--cc`), with an
/// optional count bubble. Selected: solid colour, white text.
class SnChip extends StatelessWidget {
  const SnChip({
    super.key,
    required this.label,
    this.count,
    this.colour = const Color(0xFF2563EB),
    this.selected = false,
    this.icon,
    this.onTap,
  });
  final String label;
  final int? count;
  final Color colour;
  final bool selected;
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cc = colour;
    final fg = selected ? Colors.white : (dark ? snMix(cc, 0.5, Colors.white) : snMix(cc, 0.82, Colors.black));
    final bg = selected ? cc : snWash(context, cc, dark ? 0.2 : 0.11);
    final empty = count == 0 && !selected;
    return Semantics(
      button: true,
      selected: selected,
      child: Opacity(
        opacity: empty ? 0.62 : 1,
        // 44dp tall to tap; the chip itself is 34dp.
        child: SizedBox(
          height: 44,
          child: Center(
            child: Material(
              color: bg,
              shape: StadiumBorder(
                side: selected ? BorderSide.none : BorderSide(color: snWash(context, cc, dark ? 0.35 : 0.22)),
              ),
              elevation: 0,
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: onTap,
                child: Container(
                  height: 34,
                  padding: EdgeInsets.fromLTRB(icon != null ? 10 : 13, 0, count != null ? 5 : 13, 0),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (icon != null) ...[Icon(icon, size: 16, color: fg), const SizedBox(width: 5)],
                    Text(label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: fg)),
                    if (count != null) ...[
                      const SizedBox(width: 6),
                      Container(
                        constraints: const BoxConstraints(minWidth: 22),
                        height: 22,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: selected ? Colors.white.withValues(alpha: 0.25) : Theme.of(context).colorScheme.surface,
                          borderRadius: BorderRadius.circular(999),
                          border: selected ? null : Border.all(color: snWash(context, cc, 0.25)),
                        ),
                        child: Text('$count',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: selected ? Colors.white : (dark ? snMix(cc, 0.5, Colors.white) : snInk(cc)),
                            )),
                      ),
                    ],
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// `.fb-chip-row` — one horizontally scrolling line of [SnChip]s.
class SnChipRow extends StatelessWidget {
  const SnChipRow({
    super.key,
    required this.children,
    this.padding = const EdgeInsets.symmetric(horizontal: 14),
    this.spacing = 6,
  });
  final List<Widget> children;
  final EdgeInsetsGeometry padding;
  final double spacing;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 48,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: padding,
          itemCount: children.length,
          separatorBuilder: (_, _) => SizedBox(width: spacing),
          itemBuilder: (_, i) => Center(child: children[i]),
        ),
      );
}
