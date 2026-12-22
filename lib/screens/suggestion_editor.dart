/// Preview a suggestion and change it before anything is saved.
///
/// REPORTED: "it should give on click preview and edit option like Google
/// Photos". "Make it" saved a collage nobody had seen, built from photos
/// nobody had chosen. Here the preview is live — a collage in the same
/// near-square grid the server draws, a highlight stepping at the chosen
/// speed — every usable photo of the day can be tapped in or out, and nothing
/// exists until Save.
///
/// The same sheet as the web's (`SuggestionEditor.tsx`), with the same rules;
/// [SuggestionDraft] is those rules with no widget attached, so they are
/// pinned by a test instead of by tapping.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api.dart';
import '../theme.dart';
import '../widgets/photo_tile.dart';

/// What each kind can hold, and how many "the best" means for it. The server
/// enforces the same numbers (creations.py); these only keep Save honest.
class SuggestionLimits {
  const SuggestionLimits(this.min, this.max, this.best, this.word);
  final int min;
  final int max;
  final int best;
  final String word;

  static const collage = SuggestionLimits(2, 12, 9, 'collage');
  static const reel = SuggestionLimits(3, 40, 20, 'highlight');

  static SuggestionLimits of(String kind) => kind == 'reel' ? reel : collage;
}

/// How long a highlight holds each photo.
const suggestionSpeeds = <(int, String)>[
  (1500, 'Slow'),
  (900, 'Normal'),
  (600, 'Fast'),
];

/// "A collage from 29 November 2026 with Prabha" → "29 November 2026 with
/// Prabha". The kind is chosen in the editor, so the title should not name one.
String shortSuggestionTitle(String t) => t.replaceFirst(
    RegExp(r'^A (collage|moving highlight) from ', caseSensitive: false), '');

/// True when the server sent what the editor needs. An older server sends no
/// `thumbs`, and the card keeps its one-tap "Make it" for that case.
bool canEditSuggestion(Map<String, dynamic> s) {
  final kind = '${s['kind']}';
  final thumbs = s['thumbs'];
  return (kind == 'collage' || kind == 'reel') &&
      thumbs is Map &&
      thumbs.isNotEmpty;
}

List<int> _ints(Object? v) => [
      for (final x in (v is List ? v : const []))
        if (x is num) x.toInt()
    ];

/// The editor's choices, with no widget attached.
class SuggestionDraft {
  SuggestionDraft.from(Map<String, dynamic> s)
      : pool = _ints(s['pool']).isNotEmpty
            ? _ints(s['pool'])
            : _ints(s['photo_ids']),
        ranked = _ints(s['ranked']),
        kind = '${s['kind']}' == 'reel' ? 'reel' : 'collage',
        picked = _ints(s['photo_ids']).toSet();

  /// Every photo of the day worth offering, in the order taken.
  final List<int> pool;

  /// The same photos, best first. Empty from an older server.
  final List<int> ranked;

  String kind;
  int ms = 900;
  Set<int> picked;

  SuggestionLimits get lim => SuggestionLimits.of(kind);

  /// Always in the order taken, whatever order they were tapped in.
  List<int> get chosen => [
        for (final id in pool)
          if (picked.contains(id)) id
      ];

  bool get tooFew => chosen.length < lim.min;

  bool canSave(String title) =>
      !tooFew && chosen.length <= lim.max && title.trim().isNotEmpty;

  void best() => picked =
      (ranked.isNotEmpty ? ranked : pool).take(lim.best).toSet();

  /// Twenty photos do not fit a collage: fall back to the best nine rather
  /// than leaving Save disabled over a number nobody chose.
  void switchKind(String k) {
    kind = k == 'reel' ? 'reel' : 'collage';
    if (chosen.length > lim.max) best();
  }

  /// False when the photo was not added because the creation is full.
  bool toggle(int id) {
    if (picked.contains(id)) {
      picked = {...picked}..remove(id);
      return true;
    }
    if (chosen.length >= lim.max) return false;
    picked = {...picked, id};
    return true;
  }

  Map<String, dynamic> body(String title, String key) => {
        'kind': kind,
        'photo_ids': chosen,
        'title': title.trim(),
        'key': key,
        'ms': ms,
      };
}

/// How the sheet was left. Null (a swipe, Cancel, ✕) means "not now", which
/// answers nothing and keeps the suggestion.
class SuggestionAnswer {
  const SuggestionAnswer.saved(this.kind) : declined = false;
  const SuggestionAnswer.declined()
      : kind = '',
        declined = true;

  /// What was made, when something was: `collage` or `reel`.
  final String kind;
  final bool declined;
}

Future<SuggestionAnswer?> showSuggestionEditor(
  BuildContext context, {
  required Map<String, dynamic> suggestion,
  required String base,
  required Future<void> Function(Map<String, dynamic> body) onSave,
}) =>
    showModalBottomSheet<SuggestionAnswer>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) =>
          SuggestionEditor(suggestion: suggestion, base: base, onSave: onSave),
    );

class SuggestionEditor extends StatefulWidget {
  const SuggestionEditor({
    super.key,
    required this.suggestion,
    required this.base,
    required this.onSave,
  });

  final Map<String, dynamic> suggestion;

  /// The server's address, for the thumbnails (they arrive relative).
  final String base;

  /// Sends the creation. Handed in so the sheet can be drawn and driven by a
  /// test, where a real socket never answers.
  final Future<void> Function(Map<String, dynamic> body) onSave;

  @override
  State<SuggestionEditor> createState() => _SuggestionEditorState();
}

class _SuggestionEditorState extends State<SuggestionEditor> {
  late final SuggestionDraft _d = SuggestionDraft.from(widget.suggestion);
  late final TextEditingController _title = TextEditingController(
      text: shortSuggestionTitle('${widget.suggestion['title'] ?? ''}'));
  bool _busy = false;

  /// Said in place of the count: "a collage holds up to 12", or why a save
  /// failed. A snackbar would be drawn BEHIND this sheet.
  String? _note;

  String _thumb(int id) {
    final u = (widget.suggestion['thumbs'] as Map?)?['$id'];
    return u == null ? '' : absoluteMedia('$u', widget.base);
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _change(VoidCallback f) => setState(() {
        f();
        _note = null;
      });

  void _toggle(int id) => setState(() {
        _note = _d.toggle(id)
            ? null
            : 'A ${_d.lim.word} holds up to ${_d.lim.max} photos';
      });

  Future<void> _save() async {
    if (_busy || !_d.canSave(_title.text)) return;
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      await widget.onSave(
          _d.body(_title.text, '${widget.suggestion['key']}'));
      if (mounted) Navigator.of(context).pop(SuggestionAnswer.saved(_d.kind));
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _note = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _note = 'Could not save. Check the connection and try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final faint = cs.onSurfaceVariant;
    final urls = [
      for (final id in _d.chosen)
        if (_thumb(id).isNotEmpty) _thumb(id)
    ];
    final warn = _note != null || _d.tooFew;

    return Padding(
      // The title is typed into, so the sheet rides above the keyboard.
      padding:
          EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 6, 4),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('sge-title'),
                      controller: _title,
                      maxLength: 120,
                      maxLines: 1,
                      textInputAction: TextInputAction.done,
                      textCapitalization: TextCapitalization.sentences,
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w700),
                      decoration: const InputDecoration(
                        isDense: true,
                        filled: false,
                        counterText: '',
                        hintText: 'Give it a name',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: EdgeInsets.symmetric(vertical: 8),
                      ),
                    ),
                  ),
                  Icon(Icons.edit_outlined, size: 15, color: faint),
                  IconButton(
                    tooltip: 'Close',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close, size: 19),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: cs.outlineVariant),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _Preview(kind: _d.kind, urls: urls, ms: _d.ms),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      // Wrap, not Row: both controls fit one line on a 390pt
                      // phone and not on a 320pt one.
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          _Seg(
                            label: 'Type',
                            value: _d.kind,
                            options: const [
                              ('collage', 'Collage', Key('sge-kind-collage')),
                              ('reel', 'Highlight', Key('sge-kind-reel')),
                            ],
                            onChanged: (k) => _change(() => _d.switchKind(k)),
                          ),
                          if (_d.kind == 'reel')
                            _Seg(
                              label: 'Speed',
                              value: '${_d.ms}',
                              options: [
                                for (final (ms, name) in suggestionSpeeds)
                                  ('$ms', name, Key('sge-speed-$ms')),
                              ],
                              onChanged: (v) =>
                                  _change(() => _d.ms = int.parse(v)),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _note ??
                                (_d.tooFew
                                    ? 'Pick at least ${_d.lim.min} photos'
                                    : '${_d.chosen.length} of '
                                        '${_d.pool.length} photos'),
                            key: const Key('sge-count'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: warn ? cs.error : faint),
                          ),
                        ),
                        TextButton(
                          key: const Key('sge-best'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 32),
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            textStyle: const TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                          onPressed: () => _change(_d.best),
                          child: const Text('Best only'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    SizedBox(
                      height: 54,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _d.pool.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 5),
                        itemBuilder: (_, i) {
                          final id = _d.pool[i];
                          return _Thumb(
                            key: Key('sge-photo-$id'),
                            url: _thumb(id),
                            on: _d.picked.contains(id),
                            onTap: () => _toggle(id),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: cs.outlineVariant),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 8, 14, 8),
              child: Row(
                children: [
                  // Takes what the other two leave, and gives way first: the
                  // row is within a few points of a 390pt phone's width.
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        key: const Key('sge-no'),
                        style: compactButtonStyle.copyWith(
                          foregroundColor: WidgetStatePropertyAll(faint),
                          padding: const WidgetStatePropertyAll(
                              EdgeInsets.symmetric(horizontal: 10)),
                          textStyle: const WidgetStatePropertyAll(TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600)),
                        ),
                        onPressed: _busy
                            ? null
                            : () => Navigator.of(context)
                                .pop(const SuggestionAnswer.declined()),
                        child: const Text('No thanks',
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ),
                  OutlinedButton(
                    style: compactButtonStyle,
                    onPressed:
                        _busy ? null : () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('sge-save'),
                    style: compactButtonStyle,
                    onPressed:
                        !_busy && _d.canSave(_title.text) ? _save : null,
                    // A spinner, not "Saving…": a wider label overflowed the
                    // row for the one frame it was on screen.
                    child: _busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Text('Save'),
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

/// The creation as it will come out, from thumbnails.
///
/// The collage uses the server's own rule for the grid — columns are the
/// ceiling of the square root, and a short last row is centred — so the
/// preview and the saved file agree about the layout.
class _Preview extends StatefulWidget {
  const _Preview({required this.kind, required this.urls, required this.ms});
  final String kind;
  final List<String> urls;
  final int ms;

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  Timer? _timer;
  int _tick = 0;

  bool get _moving => widget.kind == 'reel' && widget.urls.length > 1;

  void _restart() {
    _timer?.cancel();
    _timer = null;
    _tick = 0;
    if (!_moving) return;
    _timer = Timer.periodic(Duration(milliseconds: widget.ms), (_) {
      if (mounted) setState(() => _tick++);
    });
  }

  @override
  void initState() {
    super.initState();
    _restart();
  }

  @override
  void didUpdateWidget(_Preview old) {
    super.didUpdateWidget(old);
    if (old.kind != widget.kind ||
        old.ms != widget.ms ||
        old.urls.length != widget.urls.length) {
      _restart();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  static const _side = 228.0;

  Widget _photo(String url, {double? size}) => Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (context, _, _) => Container(
          width: size,
          height: size,
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final urls = widget.urls;
    final Widget inner;
    Color mount = const Color(0xFF11142A);

    if (urls.isEmpty) {
      inner = const Center(
        child: Text('No photos chosen',
            style: TextStyle(
                color: Color(0xFFAAB0CC),
                fontSize: 13,
                fontWeight: FontWeight.w600)),
      );
    } else if (widget.kind == 'collage') {
      // As wide as its grid makes it (3x2 is not square), so it sits on a
      // quiet mount rather than in a dark frame with bars.
      mount = cs.onSurface.withValues(alpha: 0.05);
      const gap = 3.0, pad = 6.0, inset = 10.0;
      final cols = math.max(1, math.sqrt(urls.length).ceil());
      final cell =
          (_side - inset * 2 - pad * 2 - (cols - 1) * gap) / cols;
      inner = Center(
        child: Container(
          padding: const EdgeInsets.all(pad),
          decoration: BoxDecoration(
            color: const Color(0xFFFAF9F6),
            borderRadius: BorderRadius.circular(6),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x24000000),
                  blurRadius: 10,
                  offset: Offset(0, 2))
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var r = 0; r * cols < urls.length; r++)
                Padding(
                  padding: EdgeInsets.only(top: r == 0 ? 0 : gap),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = r * cols;
                          i < math.min(urls.length, (r + 1) * cols);
                          i++)
                        Padding(
                          padding:
                              EdgeInsets.only(left: i == r * cols ? 0 : gap),
                          child: _photo(urls[i], size: cell),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    } else {
      final cur = _tick % urls.length;
      inner = Stack(
        fit: StackFit.expand,
        children: [
          _photo(urls[cur]),
          Positioned(
            left: 8,
            right: 8,
            top: 8,
            child: Row(
              children: [
                for (var i = 0; i < urls.length; i++)
                  Expanded(
                    child: Container(
                      height: 2,
                      margin: EdgeInsets.only(left: i == 0 ? 0 : 2),
                      decoration: BoxDecoration(
                        color: i <= cur
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    }

    return Center(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Container(
          key: Key('sge-preview-${widget.kind}'),
          width: _side,
          height: _side,
          color: mount,
          child: inner,
        ),
      ),
    );
  }
}

/// A small two- or three-way switch. Material's SegmentedButton is 48 tall
/// and as wide as it likes, which is most of this sheet.
class _Seg extends StatelessWidget {
  const _Seg({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final String value;
  final List<(String, String, Key)> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      label: label,
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: cs.onSurface.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (v, name, key) in options)
              Semantics(
                button: true,
                selected: v == value,
                child: GestureDetector(
                  key: key,
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(v),
                  child: Container(
                    height: 30,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    decoration: v == value
                        ? BoxDecoration(
                            color: cs.surface,
                            borderRadius: BorderRadius.circular(7),
                            boxShadow: const [
                              BoxShadow(
                                  color: Color(0x24000000),
                                  blurRadius: 2,
                                  offset: Offset(0, 1))
                            ],
                          )
                        : null,
                    child: Text(name,
                        style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: v == value
                                ? cs.onSurface
                                : cs.onSurfaceVariant)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb(
      {super.key, required this.url, required this.on, required this.onTap});
  final String url;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: on,
      label: on ? 'Remove this photo' : 'Add this photo',
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: 54,
          height: 54,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Opacity(
                opacity: on ? 1 : 0.4,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: url.isEmpty
                      ? ColoredBox(color: cs.surfaceContainerHighest)
                      : Image.network(
                          url,
                          fit: BoxFit.cover,
                          cacheWidth: 162,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => ColoredBox(
                              color: cs.surfaceContainerHighest),
                        ),
                ),
              ),
              if (on)
                Positioned(
                  right: 3,
                  top: 3,
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      color: cs.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.2),
                    ),
                    child:
                        const Icon(Icons.check, size: 10, color: Colors.white),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
