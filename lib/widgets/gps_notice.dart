import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/location_tracker.dart';

/// One line saying why distance is not moving, with a way to put it right
/// when that is a phone setting.
class GpsNotice extends StatelessWidget {
  const GpsNotice({super.key, required this.message, this.denial});

  final String message;
  final LocationDenial? denial;

  static const Color _accent = Color(0xFFFF5722);

  @override
  Widget build(BuildContext context) {
    final reason = denial;
    return Row(
      children: [
        Icon(
          reason == null
              ? Icons.gps_not_fixed_rounded
              : Icons.location_off_rounded,
          color: _accent,
          size: 16,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message,
            style: GoogleFonts.hankenGrotesk(
              color: Colors.white70,
              fontSize: 12,
              height: 1.3,
            ),
          ),
        ),
        if (reason != null)
          TextButton(
            onPressed: () => LocationTracker.openSettingsFor(reason),
            style: TextButton.styleFrom(
              foregroundColor: _accent,
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            child: Text(
              'Settings',
              style: GoogleFonts.hankenGrotesk(
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
      ],
    );
  }
}
