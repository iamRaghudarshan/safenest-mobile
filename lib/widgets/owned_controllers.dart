/// Text controllers that belong to a dialog or sheet, and die with it.
///
/// THE BUG THIS REPLACES. The quick prompts — new album, rename, name a place,
/// change the address — made a TextEditingController in the calling method and
/// never disposed it. Disposing it right after `await showDialog` is no fix:
/// the dialog's exit animation is still running at that point with the
/// TextField attached, and a disposed controller then throws. Owning the
/// controllers in the route's own State means they are disposed when the route
/// is actually gone, animation and all.
///
/// Read the text INSIDE the builder and pop it as the result; nothing outside
/// may hold on to the controllers.
library;

import 'package:flutter/widgets.dart';

class OwnedControllers extends StatefulWidget {
  const OwnedControllers({
    super.key,
    this.initial = const [''],
    required this.builder,
  });

  /// One controller per entry, starting with that text.
  final List<String> initial;
  final Widget Function(BuildContext context, List<TextEditingController> c)
      builder;

  @override
  State<OwnedControllers> createState() => _OwnedControllersState();
}

class _OwnedControllersState extends State<OwnedControllers> {
  late final List<TextEditingController> _c = [
    for (final t in widget.initial) TextEditingController(text: t),
  ];

  @override
  void dispose() {
    for (final c in _c) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _c);
}
