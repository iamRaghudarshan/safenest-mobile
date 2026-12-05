/// The floating selection bar — the phone half of the web's `.selbar` with
/// `SelAct` actions (ui.tsx).
///
/// A dark pill that floats above the content once something is selected:
/// close, the count in words, an optional "All", then labelled actions — an
/// icon with its word under it, so nobody has to guess what a symbol means.
/// Destructive actions are tinted red. On a phone the word sits UNDER the
/// icon (the web puts it beside), which is what lets five actions fit a
/// 360dp screen with every target still 44dp+.
///
/// This is separate from `selection_bar.dart`'s [SelectionBar], which is the
/// photo grid's docked bar with a fixed set of photo actions; this one is
/// generic and is what new screens should use.
///
/// Place it at the bottom of a Stack (`Positioned(left: 0, right: 0,
/// bottom: 0, child: SnSelectionBar(...))`) or as a Scaffold's
/// `bottomNavigationBar`; it adds its own safe-area and margin. [visible]
/// slides it in and out.
library;

import 'package:flutter/material.dart';

class SnSelAction {
  const SnSelAction({required this.icon, required this.label, this.onTap, this.danger = false});
  final IconData icon;
  final String label;

  /// Null disables the action.
  final VoidCallback? onTap;
  final bool danger;
}

class SnSelectionBar extends StatelessWidget {
  const SnSelectionBar({
    super.key,
    required this.count,
    required this.onClose,
    required this.actions,
    this.onSelectAll,
    this.busy = false,
    this.visible = true,
    this.countLabel,
  });

  final int count;
  final VoidCallback onClose;
  final List<SnSelAction> actions;

  /// Shows an "All" button beside the count when set.
  final VoidCallback? onSelectAll;

  /// Disables every action and shows a thin progress line.
  final bool busy;
  final bool visible;

  /// Overrides "3 selected".
  final String? countLabel;

  static const _bg = Color(0xFF0F172A);

  @override
  Widget build(BuildContext context) {
    final bar = SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Material(
              color: _bg,
              elevation: 12,
              shadowColor: Colors.black54,
              borderRadius: BorderRadius.circular(20),
              clipBehavior: Clip.antiAlias,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (busy)
                  const LinearProgressIndicator(
                    minHeight: 2,
                    backgroundColor: Colors.transparent,
                    color: Colors.white70,
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
                  child: Row(children: [
                    IconButton(
                      tooltip: 'Clear selection',
                      onPressed: onClose,
                      icon: const Icon(Icons.close_rounded, size: 20),
                      color: const Color(0xFFE2E8F0),
                      style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
                    ),
                    Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(
                        countLabel ?? '$count selected',
                        style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                      if (onSelectAll != null)
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: busy ? null : onSelectAll,
                          child: const Padding(
                            padding: EdgeInsets.symmetric(vertical: 2),
                            child: Text(
                              'Select all',
                              style: TextStyle(
                                color: Color(0xFF93C5FD),
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                    ]),
                    if (actions.isNotEmpty)
                      Container(
                        width: 1,
                        height: 26,
                        margin: const EdgeInsets.symmetric(horizontal: 8),
                        color: Colors.white.withValues(alpha: 0.18),
                      ),
                    Expanded(
                      child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                        for (final a in actions)
                          Flexible(child: _SelActButton(action: a, enabled: !busy && a.onTap != null)),
                      ]),
                    ),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
    return AnimatedSlide(
      offset: visible ? Offset.zero : const Offset(0, 1.6),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        child: IgnorePointer(ignoring: !visible, child: bar),
      ),
    );
  }
}

class _SelActButton extends StatelessWidget {
  const _SelActButton({required this.action, required this.enabled});
  final SnSelAction action;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final base = action.danger ? const Color(0xFFFCA5A5) : const Color(0xFFE2E8F0);
    final c = enabled ? base : base.withValues(alpha: 0.4);
    return Semantics(
      button: true,
      enabled: enabled,
      label: action.label,
      excludeSemantics: true,
      child: InkWell(
        onTap: enabled ? action.onTap : null,
        borderRadius: BorderRadius.circular(12),
        splashColor: action.danger ? const Color(0x55EF4444) : Colors.white24,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 52, minHeight: 50),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
            child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(action.icon, size: 20, color: c),
              const SizedBox(height: 3),
              Text(
                action.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
