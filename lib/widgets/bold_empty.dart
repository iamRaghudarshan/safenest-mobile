/// The drawing at the top of an empty screen in Bold+.
///
/// From the canvas's "Empty screen and saved toast": two cards in the
/// module's colour, a white sheet with lines on it, a round + badge, and a few
/// dots of the other module colours — so an empty screen looks like a place
/// waiting for its first thing rather than like something that failed to load.
/// Drawn from shapes, not an image: it recolours itself per module and costs
/// nothing in the download.
library;

import 'package:flutter/material.dart';

import '../theme.dart';

class BoldEmptyArt extends StatelessWidget {
  const BoldEmptyArt({super.key, required this.colour, required this.icon});

  final Color colour;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final soft = Color.lerp(colour, Colors.white, 0.82)!;
    final mid = Color.lerp(colour, Colors.white, 0.55)!;
    return SizedBox(
      width: 200,
      height: 170,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 30,
            top: 22,
            child: Container(
              width: 140,
              height: 140,
              decoration: BoxDecoration(color: soft, shape: BoxShape.circle),
            ),
          ),
          Positioned(
            left: 46,
            top: 30,
            child: Transform.rotate(
              angle: -0.17,
              child: Container(
                width: 92,
                height: 116,
                decoration: BoxDecoration(
                  color: mid,
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
          Positioned(
            left: 62,
            top: 22,
            child: Transform.rotate(
              angle: 0.1,
              child: Container(
                width: 92,
                height: 116,
                padding: const EdgeInsets.fromLTRB(13, 16, 13, 0),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: colour.withValues(alpha: 0.25),
                      blurRadius: 18,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, color: colour, size: 22),
                    const SizedBox(height: 10),
                    for (final w in [0.9, 0.75, 0.55]) ...[
                      FractionallySizedBox(
                        widthFactor: w,
                        child: Container(
                          height: 6,
                          decoration: BoxDecoration(
                            color: const Color(0xFFE2E8F0),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 146,
            top: 0,
            child: Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                gradient: boldFill(colour),
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: colour.withValues(alpha: 0.35),
                    blurRadius: 12,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: const Icon(Icons.add, color: Colors.white),
            ),
          ),
          _dot(20, 14, 10, const Color(0xFF2563EB)),
          _dot(178, 124, 13, const Color(0xFF15803D), square: true),
          _dot(10, 118, 12, const Color(0xFF6D28D9)),
        ],
      ),
    );
  }

  Widget _dot(double l, double t, double s, Color c, {bool square = false}) =>
      Positioned(
        left: l,
        top: t,
        child: Transform.rotate(
          angle: square ? 0.35 : 0,
          child: Container(
            width: s,
            height: s,
            decoration: BoxDecoration(
              color: c,
              borderRadius: BorderRadius.circular(square ? 3 : s),
            ),
          ),
        ),
      );
}
