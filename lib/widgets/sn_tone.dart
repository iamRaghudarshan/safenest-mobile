/// Colour arithmetic shared by the SafeNest kit (`sn_*.dart`).
///
/// The web designs lean on CSS `color-mix(in srgb, X p%, Y)` everywhere — a
/// wash of the page's colour over white, a darker shade of it for text. These
/// are the same mixes, so a phone widget and its web original agree on every
/// shade without a second palette.
library;

import 'package:flutter/material.dart';

import '../theme.dart';

/// The app's blue: the tone every kit widget uses when the caller names none
/// (web: `--poso-600`, the accent a picker falls back to off a module page).
const Color kSnTone = kBrand;

/// `color-mix(in srgb, c pct%, other)`.
Color snMix(Color c, double pct, Color other) => Color.lerp(other, c, pct)!;

/// A wash of [c] over the current surface — white in light mode, the card
/// colour in dark mode — so tinted fills never glow in a dark theme.
Color snWash(BuildContext context, Color c, double pct) =>
    snMix(c, pct, Theme.of(context).colorScheme.surface);

/// [c] darkened for text on a light wash (web `color-mix(c 85%, #000)`).
Color snInk(Color c) => snMix(c, 0.85, Colors.black);

/// The three-stop header gradient the calendar, time picker and banners share.
LinearGradient snToneGradient(Color tone) => LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [snMix(tone, 0.8, Colors.black), tone, snMix(tone, 0.6, Colors.white)],
      stops: const [0, 0.55, 1],
    );

/// The soft white circles that sit behind every coloured header on the web
/// (`::after { border-radius: 50%; background: rgba(255,255,255,.14) }`).
class SnHeaderCircle extends StatelessWidget {
  const SnHeaderCircle({super.key, this.size = 120, this.opacity = 0.14});
  final double size;
  final double opacity;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: opacity),
          ),
        ),
      );
}
