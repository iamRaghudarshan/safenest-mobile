/// SafeNest's own date and time pickers — the phone half of the web's
/// `DateField` / `TimeField` (frontend/src/DatePicker.tsx).
///
/// The platform pickers look different on every phone and offer no shortcuts.
/// These rise from the bottom like the web calendar does on a phone
/// (`.dp-pop.phone`): a coloured header in the tone of the screen that opened
/// it, the picked value large with how far away it is, a month grid you can
/// tap the title of to jump by month or year, and quick chips (Today,
/// Tomorrow, Next week, Next month; Morning, Noon, Evening, Night).
///
/// Tapping a day picks it and closes, exactly as on the web. The time picker
/// keeps its sheet open while the hour, minute and AM/PM are set, and Done
/// returns the result; a quick chip returns at once. Dismissing returns null,
/// which is what every caller already reads as "cancelled".
library;

import 'package:flutter/material.dart';

import '../dates.dart';
import 'sn_tone.dart';

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', //
  'August', 'September', 'October', 'November', 'December',
];
const _dow = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);
DateTime _today() => _day(DateTime.now());
bool _same(DateTime? a, DateTime? b) =>
    a != null && b != null && a.year == b.year && a.month == b.month && a.day == b.day;
int _diff(DateTime a, DateTime b) =>
    // Calendar days, computed in UTC so a daylight-saving hour cannot make a
    // 23-hour day round to zero.
    DateTime.utc(a.year, a.month, a.day).difference(DateTime.utc(b.year, b.month, b.day)).inDays;
DateTime _addMonths(DateTime p, int n) {
  final last = DateTime(p.year, p.month + n + 1, 0).day;
  return DateTime(p.year, p.month + n, p.day > last ? last : p.day);
}

/// "Today", "Tomorrow", "in 3 days", "2 weeks ago", "in 4 months".
String snRelativeDay(DateTime d) {
  final n = _diff(d, _today());
  if (n == 0) return 'Today';
  if (n == 1) return 'Tomorrow';
  if (n == -1) return 'Yesterday';
  final a = n.abs();
  final span = a < 14
      ? '$a days'
      : a < 60
          ? '${(a / 7).round()} weeks'
          : a < 730
              ? '${(a / 30.4).round()} months'
              : '${(a / 365).round()} years';
  return n > 0 ? 'in $span' : '$span ago';
}

/// "Fri, 5 Dec 2026".
String snPrettyDate(DateTime d) =>
    '${_dow[d.weekday % 7]}, ${d.day} ${_months[d.month - 1].substring(0, 3)} ${d.year}';

// ═════════════════════════════════════════════════════════════════ date

/// Pick a date. Returns the chosen day (midnight, local) or null if dismissed.
///
/// [first]/[last] bound the selectable days (inclusive); [tone] colours the
/// header and selection (default: the app's blue); [label] replaces the small
/// caption above the date in the header ("Which day?").
Future<DateTime?> showSnDatePicker(
  BuildContext context, {
  DateTime? initial,
  DateTime? first,
  DateTime? last,
  Color? tone,
  String? label,
}) {
  return showModalBottomSheet<DateTime>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => SnCalendarSheet(
      initial: initial == null ? null : _day(initial),
      first: first == null ? null : _day(first),
      last: last == null ? null : _day(last),
      tone: tone ?? kSnTone,
      label: label,
    ),
  );
}

/// The calendar sheet itself. Public so it can be pumped directly in tests;
/// screens should call [showSnDatePicker].
class SnCalendarSheet extends StatefulWidget {
  const SnCalendarSheet({
    super.key,
    this.initial,
    this.first,
    this.last,
    this.tone = kSnTone,
    this.label,
  });
  final DateTime? initial;
  final DateTime? first;
  final DateTime? last;
  final Color tone;
  final String? label;

  @override
  State<SnCalendarSheet> createState() => _SnCalendarSheetState();
}

enum _Mode { days, months, years }

class _SnCalendarSheetState extends State<SnCalendarSheet> {
  late DateTime _focus;
  _Mode _mode = _Mode.days;

  @override
  void initState() {
    super.initState();
    var f = widget.initial ?? _today();
    if (widget.first != null && f.isBefore(widget.first!)) f = widget.first!;
    if (widget.last != null && f.isAfter(widget.last!)) f = widget.last!;
    _focus = f;
  }

  bool _blocked(DateTime p) =>
      (widget.first != null && _diff(p, widget.first!) < 0) ||
      (widget.last != null && _diff(p, widget.last!) > 0);

  void _pick(DateTime p) {
    if (_blocked(p)) return;
    Navigator.of(context).pop(_day(p));
  }

  void _step(int dir) => setState(() {
        _focus = switch (_mode) {
          _Mode.days => _addMonths(_focus, dir),
          _Mode.months => _addMonths(_focus, 12 * dir),
          _Mode.years => _addMonths(_focus, 144 * dir),
        };
      });

  @override
  Widget build(BuildContext context) {
    final tone = widget.tone;
    final value = widget.initial;
    final t = _today();
    final yearStart = (_focus.year ~/ 12) * 12;
    final title = switch (_mode) {
      _Mode.days => '${_months[_focus.month - 1]} ${_focus.year}',
      _Mode.months => '${_focus.year}',
      _Mode.years => '$yearStart – ${yearStart + 11}',
    };
    final quick = <(String, DateTime)>[
      ('Today', t),
      ('Tomorrow', t.add(const Duration(days: 1))),
      ('Next week', DateTime(t.year, t.month, t.day + 7)),
      ('Next month', _addMonths(t, 1)),
    ];

    return _SnPickerFrame(
      tone: tone,
      caption: widget.label ?? (value != null ? snRelativeDay(value) : 'No date yet'),
      big: value != null ? snPrettyDate(value) : 'Pick a day',
      semantics: 'Choose a date',
      children: [
        // ‹  December 2026 ▾  ›
        Row(children: [
          _NavArrow(
            icon: Icons.chevron_left_rounded,
            tooltip: _mode == _Mode.days ? 'Previous month' : _mode == _Mode.months ? 'Previous year' : 'Earlier years',
            onTap: () => _step(-1),
          ),
          Expanded(
            child: Center(
              child: TextButton(
                onPressed: () => setState(() => _mode = switch (_mode) {
                      _Mode.days => _Mode.months,
                      _Mode.months => _Mode.years,
                      _Mode.years => _Mode.days,
                    }),
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 44),
                  foregroundColor: Theme.of(context).colorScheme.onSurface,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  const SizedBox(width: 4),
                  const Icon(Icons.expand_more_rounded, size: 18),
                ]),
              ),
            ),
          ),
          _NavArrow(
            icon: Icons.chevron_right_rounded,
            tooltip: _mode == _Mode.days ? 'Next month' : _mode == _Mode.months ? 'Next year' : 'Later years',
            onTap: () => _step(1),
          ),
        ]),
        const SizedBox(height: 6),
        if (_mode == _Mode.days) _dayGrid(context, tone, value, t),
        if (_mode == _Mode.months)
          _CellGrid(
            tone: tone,
            labels: [for (final m in _months) m.substring(0, 3)],
            on: (i) => i == _focus.month - 1,
            now: (i) => i == t.month - 1 && _focus.year == t.year,
            onTap: (i) => setState(() {
              _focus = DateTime(_focus.year, i + 1, 1);
              _mode = _Mode.days;
            }),
          ),
        if (_mode == _Mode.years)
          _CellGrid(
            tone: tone,
            labels: [for (var i = 0; i < 12; i++) '${yearStart + i}'],
            on: (i) => yearStart + i == _focus.year,
            now: (i) => yearStart + i == t.year,
            onTap: (i) => setState(() {
              _focus = DateTime(yearStart + i, _focus.month, 1);
              _mode = _Mode.months;
            }),
          ),
        _QuickRow(children: [
          for (final q in quick)
            _QuickChip(
              label: q.$1,
              tone: tone,
              on: _same(q.$2, value),
              onTap: _blocked(q.$2) ? null : () => _pick(q.$2),
            ),
        ]),
      ],
    );
  }

  Widget _dayGrid(BuildContext context, Color tone, DateTime? value, DateTime t) {
    final theme = Theme.of(context);
    final first = DateTime(_focus.year, _focus.month, 1);
    final start = first.subtract(Duration(days: first.weekday % 7));
    final weekendInk = theme.brightness == Brightness.dark ? const Color(0xFFFDA4AF) : const Color(0xFFBE123C);
    final cells = [for (var i = 0; i < 42; i++) DateTime(start.year, start.month, start.day + i)];
    return Column(children: [
      Row(children: [
        for (var i = 0; i < 7; i++)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                _dow[i].substring(0, 2),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: i == 0 || i == 6
                      ? snMix(const Color(0xFFE11D48), 0.7, const Color(0xFF94A3B8))
                      : const Color(0xFF94A3B8),
                ),
              ),
            ),
          ),
      ]),
      for (var r = 0; r < 6; r++)
        Row(children: [
          for (var c = 0; c < 7; c++)
            Expanded(
              child: _DayCell(
                day: cells[r * 7 + c],
                tone: tone,
                out: cells[r * 7 + c].month != _focus.month,
                today: _same(cells[r * 7 + c], t),
                on: _same(cells[r * 7 + c], value),
                weekend: c == 0 || c == 6,
                weekendInk: weekendInk,
                blocked: _blocked(cells[r * 7 + c]),
                onTap: () => _pick(cells[r * 7 + c]),
              ),
            ),
        ]),
    ]);
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.tone,
    required this.out,
    required this.today,
    required this.on,
    required this.weekend,
    required this.weekendInk,
    required this.blocked,
    required this.onTap,
  });
  final DateTime day;
  final Color tone;
  final bool out, today, on, weekend, blocked;
  final Color weekendInk;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    Color ink = theme.colorScheme.onSurface;
    if (weekend) ink = weekendInk;
    if (today) ink = dark ? snMix(tone, 0.5, Colors.white) : snInk(tone);
    if (out) ink = dark ? const Color(0xFF475569) : const Color(0xFFCBD5E1);
    if (blocked) ink = dark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    if (on) ink = Colors.white;

    return Semantics(
      button: true,
      selected: on,
      enabled: !blocked,
      label: snPrettyDate(day),
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.all(1.5),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: blocked ? null : onTap,
            borderRadius: BorderRadius.circular(12),
            splashColor: tone.withValues(alpha: 0.18),
            highlightColor: tone.withValues(alpha: 0.10),
            child: Ink(
              height: 44,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                gradient: on
                    ? LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [snMix(tone, 0.8, Colors.white), tone],
                      )
                    : null,
                border: today && !on ? Border.all(color: snMix(tone, 0.55, theme.colorScheme.surface), width: 2) : null,
                boxShadow: on
                    ? [BoxShadow(color: tone.withValues(alpha: 0.45), blurRadius: 14, offset: const Offset(0, 6), spreadRadius: -4)]
                    : null,
              ),
              child: Stack(alignment: Alignment.center, children: [
                Text('${day.day}', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: ink)),
                if (today)
                  Positioned(
                    bottom: 5,
                    child: Container(
                      width: 4,
                      height: 4,
                      decoration: BoxDecoration(shape: BoxShape.circle, color: on ? Colors.white : tone),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════ time

/// Pick a time of day. Returns the time or null if dismissed.
///
/// Hours 1–12 with AM/PM and minutes in fives, as on the web (`.tp-pop`), plus
/// a one-minute nudge either side of the big time for the odd 9:07 the web's
/// keyboard would allow. [label] is the header's caption ("At what time?").
Future<TimeOfDay?> showSnTimePicker(
  BuildContext context, {
  TimeOfDay? initial,
  Color? tone,
  String? label,
}) {
  return showModalBottomSheet<TimeOfDay>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => SnTimeSheet(initial: initial, tone: tone ?? kSnTone, label: label),
  );
}

/// The time sheet itself; screens should call [showSnTimePicker].
class SnTimeSheet extends StatefulWidget {
  const SnTimeSheet({super.key, this.initial, this.tone = kSnTone, this.label});
  final TimeOfDay? initial;
  final Color tone;
  final String? label;

  @override
  State<SnTimeSheet> createState() => _SnTimeSheetState();
}

class _SnTimeSheetState extends State<SnTimeSheet> {
  late TimeOfDay _cur = widget.initial ?? const TimeOfDay(hour: 9, minute: 0);
  late bool _chosen = widget.initial != null;

  bool get _pm => _cur.hour >= 12;
  int get _h12 => _cur.hour % 12 == 0 ? 12 : _cur.hour % 12;

  void _set(TimeOfDay t) => setState(() {
        _cur = t;
        _chosen = true;
      });

  void _nudge(int minutes) {
    // Dart's % is never negative for a positive divisor, so 12:00 AM - 1 wraps
    // to 11:59 PM rather than going below zero.
    final total = (_cur.hour * 60 + _cur.minute + minutes) % (24 * 60);
    _set(TimeOfDay(hour: total ~/ 60, minute: total % 60));
  }

  @override
  Widget build(BuildContext context) {
    final tone = widget.tone;
    const quick = [
      ('Morning', TimeOfDay(hour: 9, minute: 0)),
      ('Noon', TimeOfDay(hour: 12, minute: 0)),
      ('Evening', TimeOfDay(hour: 18, minute: 0)),
      ('Night', TimeOfDay(hour: 21, minute: 0)),
    ];
    final labStyle = TextStyle(
      fontSize: 11.5,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.6,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );

    return _SnPickerFrame(
      tone: tone,
      caption: widget.label ?? (_chosen ? 'Time' : 'No time yet'),
      big: _chosen ? fmtHm(_cur.hour, _cur.minute) : 'Pick a time',
      semantics: 'Choose a time',
      headerExtra: Row(mainAxisSize: MainAxisSize.min, children: [
        _HeaderNudge(icon: Icons.remove_rounded, tooltip: 'One minute earlier', onTap: () => _nudge(-1)),
        const SizedBox(width: 6),
        _HeaderNudge(icon: Icons.add_rounded, tooltip: 'One minute later', onTap: () => _nudge(1)),
        const SizedBox(width: 10),
        _AmPm(
          pm: _pm,
          onChanged: (pm) => _set(TimeOfDay(hour: _cur.hour % 12 + (pm ? 12 : 0), minute: _cur.minute)),
        ),
      ]),
      children: [
        Padding(padding: const EdgeInsets.fromLTRB(2, 4, 0, 6), child: Text('HOUR', style: labStyle)),
        _CellGrid(
          tone: tone,
          columns: 6,
          height: 46,
          labels: [for (var h = 1; h <= 12; h++) '$h'],
          on: (i) => _chosen && i + 1 == _h12,
          onTap: (i) => _set(TimeOfDay(hour: (i + 1) % 12 + (_pm ? 12 : 0), minute: _cur.minute)),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(2, 10, 0, 6), child: Text('MINUTE', style: labStyle)),
        _CellGrid(
          tone: tone,
          columns: 6,
          height: 46,
          labels: [for (var i = 0; i < 12; i++) ':${(i * 5).toString().padLeft(2, '0')}'],
          on: (i) => _chosen && i * 5 == _cur.minute,
          onTap: (i) => _set(TimeOfDay(hour: _cur.hour, minute: i * 5)),
        ),
        _QuickRow(children: [
          for (final q in quick)
            _QuickChip(
              label: '${q.$1} · ${fmtHm(q.$2.hour, q.$2.minute)}',
              tone: tone,
              on: _chosen && _cur == q.$2,
              onTap: () => Navigator.of(context).pop(q.$2),
            ),
        ]),
        const SizedBox(height: 12),
        SizedBox(
          height: 48,
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: tone,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            onPressed: () => Navigator.of(context).pop(_cur),
            child: const Text('Done'),
          ),
        ),
      ],
    );
  }
}

class _AmPm extends StatelessWidget {
  const _AmPm({required this.pm, required this.onChanged});
  final bool pm;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget seg(String l, bool on, bool v) => Semantics(
          button: true,
          selected: on,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(v),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              constraints: const BoxConstraints(minWidth: 46, minHeight: 40),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: on ? Colors.white : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Builder(builder: (context) {
                final tone = _FrameTone.of(context);
                return Text(l,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: on ? snInk(tone) : Colors.white,
                    ));
              }),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [seg('AM', !pm, false), seg('PM', pm, true)]),
    );
  }
}

class _HeaderNudge extends StatelessWidget {
  const _HeaderNudge({required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Material(
          color: Colors.white.withValues(alpha: 0.18),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(width: 40, height: 40, child: Icon(icon, size: 18, color: Colors.white)),
          ),
        ),
      );
}

// ═════════════════════════════════════════════════════════ shared parts

/// Lets descendants of the frame read its tone without threading it down.
class _FrameTone extends InheritedWidget {
  const _FrameTone({required this.tone, required super.child});
  final Color tone;
  static Color of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FrameTone>()?.tone ?? kSnTone;
  @override
  bool updateShouldNotify(_FrameTone old) => old.tone != tone;
}

/// The sheet both pickers share: rounded top, grab handle, the coloured
/// `.dp-head` with its stripes and circle, then the body.
class _SnPickerFrame extends StatelessWidget {
  const _SnPickerFrame({
    required this.tone,
    required this.caption,
    required this.big,
    required this.semantics,
    required this.children,
    this.headerExtra,
  });
  final Color tone;
  final String caption;
  final String big;
  final String semantics;
  final Widget? headerExtra;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottom = MediaQuery.of(context).viewPadding.bottom;
    return _FrameTone(
      tone: tone,
      child: Semantics(
        container: true,
        label: semantics,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Material(
              color: theme.colorScheme.surface,
              clipBehavior: Clip.antiAlias,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  // Header
                  Container(
                    decoration: BoxDecoration(gradient: snToneGradient(tone)),
                    child: Stack(children: [
                      const Positioned.fill(child: CustomPaint(painter: _StripePainter())),
                      const Positioned(right: -36, top: -46, child: SnHeaderCircle()),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 8, 8, 14),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Center(
                            child: Container(
                              width: 40,
                              height: 4,
                              margin: const EdgeInsets.only(bottom: 6),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.5),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  caption.toUpperCase(),
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.85),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.7,
                                  ),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Close',
                              onPressed: () => Navigator.of(context).maybePop(),
                              icon: const Icon(Icons.close_rounded, color: Colors.white, size: 22),
                            ),
                          ]),
                          Padding(
                            padding: const EdgeInsets.only(right: 10),
                            child: Row(children: [
                              Expanded(
                                child: Text(
                                  big,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 23,
                                    height: 1.2,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              ?headerExtra,
                            ]),
                          ),
                        ]),
                      ),
                    ]),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(12, 8, 12, 14 + bottom),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: children,
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// `repeating-linear-gradient(135deg, #fff 0 2px, transparent 2px 12px)` at 16%.
class _StripePainter extends CustomPainter {
  const _StripePainter();
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white.withValues(alpha: 0.16)
      ..strokeWidth = 2;
    for (double x = -size.height; x < size.width; x += 12) {
      canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), p);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _NavArrow extends StatelessWidget {
  const _NavArrow({required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: dark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(icon, size: 24, color: dark ? Colors.white70 : const Color(0xFF334155)),
          ),
        ),
      ),
    );
  }
}

/// `.dp-cells` / `.tp-grid` — a grid of rounded cells, one of them "on".
class _CellGrid extends StatelessWidget {
  const _CellGrid({
    required this.tone,
    required this.labels,
    required this.on,
    required this.onTap,
    this.now,
    this.columns = 3,
    this.height = 50,
  });
  final Color tone;
  final List<String> labels;
  final bool Function(int) on;
  final bool Function(int)? now;
  final ValueChanged<int> onTap;
  final int columns;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final rows = (labels.length / columns).ceil();
    return Column(children: [
      for (var r = 0; r < rows; r++)
        Row(children: [
          for (var c = 0; c < columns; c++)
            Expanded(
              child: r * columns + c >= labels.length
                  ? const SizedBox()
                  : Padding(
                      padding: const EdgeInsets.all(3),
                      child: Builder(builder: (context) {
                        final i = r * columns + c;
                        final isOn = on(i);
                        final isNow = now?.call(i) ?? false;
                        return Semantics(
                          button: true,
                          selected: isOn,
                          child: Material(
                            color: isOn
                                ? tone
                                : dark
                                    ? Colors.white.withValues(alpha: 0.06)
                                    : const Color(0xFFF8FAFC),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: isNow && !isOn
                                  ? BorderSide(color: snMix(tone, 0.45, theme.colorScheme.surface), width: 2)
                                  : BorderSide.none,
                            ),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              splashColor: tone.withValues(alpha: 0.18),
                              onTap: () => onTap(i),
                              child: SizedBox(
                                height: height,
                                child: Center(
                                  child: Text(
                                    labels[i],
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: isOn
                                          ? Colors.white
                                          : dark
                                              ? Colors.white70
                                              : const Color(0xFF334155),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
            ),
        ]),
    ]);
  }
}

/// `.dp-quick` — the dashed rule and the wrap of chips under the grid.
class _QuickRow extends StatelessWidget {
  const _QuickRow({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          CustomPaint(
            size: const Size(double.infinity, 1),
            painter: _DashPainter(Theme.of(context).colorScheme.outlineVariant),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 0, children: children),
        ]),
      );
}

class _DashPainter extends CustomPainter {
  _DashPainter(this.colour);
  final Color colour;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = colour
      ..strokeWidth = 1;
    for (double x = 0; x < size.width; x += 7) {
      canvas.drawLine(Offset(x, 0), Offset(x + 4, 0), p);
    }
  }

  @override
  bool shouldRepaint(covariant _DashPainter old) => old.colour != colour;
}

class _QuickChip extends StatelessWidget {
  const _QuickChip({required this.label, required this.tone, required this.on, this.onTap});
  final String label;
  final Color tone;
  final bool on;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = on ? tone : snWash(context, tone, dark ? 0.22 : 0.10);
    final fg = on ? Colors.white : (dark ? snMix(tone, 0.45, Colors.white) : snInk(tone));
    // 44dp of height to tap, a 34dp chip to look at.
    return Opacity(
      opacity: onTap == null ? 0.4 : 1,
      child: SizedBox(
        height: 44,
        child: Center(
          child: Material(
            color: bg,
            shape: const StadiumBorder(),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: onTap,
              child: Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 13),
                alignment: Alignment.center,
                child: Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: fg)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════ fields

/// `.dp-field` — a tappable field that shows the date in words
/// ("Fri, 5 Dec 2026  [in 3 days]  ✕") and opens [showSnDatePicker].
class SnDateField extends StatelessWidget {
  const SnDateField({
    super.key,
    required this.value,
    required this.onChanged,
    this.placeholder = 'Pick a date',
    this.label,
    this.first,
    this.last,
    this.tone,
    this.clearable = true,
  });
  final DateTime? value;
  final ValueChanged<DateTime?> onChanged;
  final String placeholder;

  /// A caption above the field ("Due date").
  final String? label;
  final DateTime? first;
  final DateTime? last;
  final Color? tone;
  final bool clearable;

  @override
  Widget build(BuildContext context) {
    final v = value;
    return _SnFieldShell(
      label: label,
      icon: Icons.calendar_today_rounded,
      tone: tone ?? kSnTone,
      text: v == null ? null : snPrettyDate(v),
      placeholder: placeholder,
      pill: v == null ? null : snRelativeDay(v),
      onClear: v != null && clearable ? () => onChanged(null) : null,
      onTap: () async {
        final picked = await showSnDatePicker(context, initial: v, first: first, last: last, tone: tone, label: label);
        if (picked != null) onChanged(picked);
      },
    );
  }
}

/// `.dp-field` for a time ("6:30 PM  ✕"), opening [showSnTimePicker].
class SnTimeField extends StatelessWidget {
  const SnTimeField({
    super.key,
    required this.value,
    required this.onChanged,
    this.placeholder = 'Pick a time',
    this.label,
    this.tone,
    this.clearable = true,
  });
  final TimeOfDay? value;
  final ValueChanged<TimeOfDay?> onChanged;
  final String placeholder;
  final String? label;
  final Color? tone;
  final bool clearable;

  @override
  Widget build(BuildContext context) {
    final v = value;
    return _SnFieldShell(
      label: label,
      icon: Icons.schedule_rounded,
      tone: tone ?? kSnTone,
      text: v == null ? null : fmtHm(v.hour, v.minute),
      placeholder: placeholder,
      onClear: v != null && clearable ? () => onChanged(null) : null,
      onTap: () async {
        final picked = await showSnTimePicker(context, initial: v, tone: tone, label: label);
        if (picked != null) onChanged(picked);
      },
    );
  }
}

class _SnFieldShell extends StatelessWidget {
  const _SnFieldShell({
    required this.icon,
    required this.tone,
    required this.text,
    required this.placeholder,
    required this.onTap,
    this.label,
    this.pill,
    this.onClear,
  });
  final IconData icon;
  final Color tone;
  final String? text;
  final String placeholder;
  final String? label;
  final String? pill;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final field = Material(
      color: theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 50),
          padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
          child: Row(children: [
            Icon(icon, size: 18, color: dark ? snMix(tone, 0.6, Colors.white) : snMix(tone, 0.85, Colors.black)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text ?? placeholder,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: text == null ? FontWeight.w400 : FontWeight.w600,
                  color: text == null ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.onSurface,
                ),
              ),
            ),
            if (pill != null)
              Container(
                margin: const EdgeInsets.only(left: 6),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: snWash(context, tone, dark ? 0.24 : 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(pill!,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: dark ? snMix(tone, 0.45, Colors.white) : snInk(tone),
                    )),
              ),
            if (onClear != null)
              IconButton(
                tooltip: 'Clear',
                onPressed: onClear,
                icon: const Icon(Icons.close_rounded, size: 16),
                color: theme.colorScheme.onSurfaceVariant,
              )
            else
              const SizedBox(width: 8),
          ]),
        ),
      ),
    );
    if (label == null) return field;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: const EdgeInsets.only(left: 2, bottom: 5),
        child: Text(label!,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: dark ? snMix(tone, 0.5, Colors.white) : snMix(tone, 0.7, const Color(0xFF334155)),
            )),
      ),
      field,
    ]);
  }
}
