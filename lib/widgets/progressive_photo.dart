/// A photo that appears at once and sharpens when the real file arrives.
///
/// The thumbnail is drawn first — it is usually already on the phone, saved
/// by the grid — and the full photo fades in over it the moment its first
/// frame is decoded. Until then the thumbnail stays, so a slow original reads
/// as "a soft picture getting sharper", never as a spinner on black. If the
/// original fails, the thumbnail simply stays rather than a broken-image glyph
/// replacing a picture that was already showing.
library;

import 'package:flutter/material.dart';

class ProgressivePhoto extends StatelessWidget {
  const ProgressivePhoto({super.key, required this.thumb, required this.full});

  final ImageProvider? thumb;
  final ImageProvider full;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        if (thumb != null)
          Image(
            key: const ValueKey('progressive-thumb'),
            image: thumb!,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        Image(
          key: const ValueKey('progressive-full'),
          image: full,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          frameBuilder: (context, child, frame, sync) {
            if (sync) return child; // already decoded: no fade
            return AnimatedOpacity(
              opacity: frame == null ? 0 : 1,
              duration: const Duration(milliseconds: 220),
              child: child,
            );
          },
          errorBuilder: (context, _, _) => thumb != null
              ? const SizedBox.shrink()
              : const Center(
                  child: Icon(Icons.broken_image_outlined,
                      color: Colors.white54, size: 40)),
          loadingBuilder: thumb != null
              ? null
              : (context, child, progress) => progress == null
                  ? child
                  : const Center(child: CircularProgressIndicator()),
        ),
      ],
    );
  }
}
