import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// The pieces a card about an activity is built from, shared so a Clique
/// session and a challenge look like they belong to the same app.

/// The activity's icon on a soft orange tile.
class CardIconTile extends StatelessWidget {
  const CardIconTile(this.icon, {super.key, this.size = 44});

  final IconData icon;
  final double size;

  static const Color _accent = Color(0xFFFF5722);

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: _accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(size * 0.3),
        ),
        child: Icon(icon, color: _accent, size: size * 0.5),
      );
}

/// How something went, in a word, for the corner of a card.
class CardStatusChip extends StatelessWidget {
  const CardStatusChip(this.text, this.color, {super.key, this.icon});

  final String text;
  final Color color;
  final IconData? icon;

  static const Color success = Color(0xFF4ADE80);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, color: color, size: 12),
              const SizedBox(width: 3),
            ],
            Text(
              text,
              style: GoogleFonts.hankenGrotesk(
                color: color,
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
              ),
            ),
          ],
        ),
      );
}
