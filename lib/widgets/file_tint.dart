/// Colours for the Sheets and Docs screens, matching the web's fileTint.ts
/// (design approved 16 Dec 2026).
///
/// A file takes its colour from its FOLDER, so everything in "BTW DOCS" is one
/// colour on every screen, web and phone alike; starter tiles take theirs by
/// place. The hash is the web's, character for character, so a folder is the
/// same colour on both.
library;

import 'package:flutter/material.dart';

const fileTints = <Color>[
  Color(0xFF059669), Color(0xFF2563EB), Color(0xFFEA580C),
  Color(0xFF7C3AED), Color(0xFFDB2777), Color(0xFF0D9488),
];

Color tintFor(String folder) {
  final key = folder.isEmpty ? 'My files' : folder;
  var h = 0;
  for (final c in key.codeUnits) {
    h = (h * 31 + c) & 0xFFFFFFFF;
  }
  return fileTints[h % fileTints.length];
}

Color tintAt(int i) => fileTints[i.abs() % fileTints.length];

/// A darker shade of [c] for text on a light tint of it.
Color tintInk(Color c) => Color.lerp(c, Colors.black, 0.22)!;

/// A light wash of [c] over [base], for a row or card background.
Color tintWash(Color c, Color base, [double a = 0.08]) => Color.alphaBlend(c.withValues(alpha: a), base);

const starterGlyph = <String, String>{
  'budget': '₹', 'expenses': '≡', 'timesheet': '◷', 'portfolio': '↗', 'todo': '✓',
  'letter': '✉', 'resume': '◉', 'meeting': '☰', 'report': '▤', 'leave': '✎',
};

/// One "Start new" tile: a 52px coloured square with a glyph, label below.
class StarterTile extends StatelessWidget {
  const StarterTile({super.key, required this.colour, required this.glyph, required this.label, this.onTap});
  final Color colour;
  final String glyph;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          width: 76,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 52,
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: onTap == null ? colour.withValues(alpha: 0.5) : colour,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(glyph,
                  style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
            ),
            const SizedBox(height: 6),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}
