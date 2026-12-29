import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../screens/subscription_screen.dart';

const Color proAccent = Color(0xFFFF5722);

/// Opens the Fitrybe Pro screen: the plans, or the subscription for someone who
/// has one. Whatever it unlocks updates by itself.
Future<void> openPro(BuildContext context) {
  HapticFeedback.lightImpact();
  return Navigator.push(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => const SubscriptionScreen(),
    ),
  );
}

/// Beside something that comes with Pro.
class ProButton extends StatelessWidget {
  const ProButton({super.key});

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: () => openPro(context),
        style: TextButton.styleFrom(
          backgroundColor: proAccent.withValues(alpha: 0.14),
          foregroundColor: proAccent,
          minimumSize: const Size(0, 32),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          shape: const StadiumBorder(),
          textStyle: GoogleFonts.hankenGrotesk(
              fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
        child: const Text('Unlock'),
      );
}

/// Marks something shown but not free.
class ProTag extends StatelessWidget {
  const ProTag({super.key});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(8, 5, 11, 5),
        decoration: const ShapeDecoration(
          color: Colors.black87,
          shape: StadiumBorder(),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.lock_rounded, color: Colors.white, size: 13),
            const SizedBox(width: 5),
            Text(
              'Pro',
              style: GoogleFonts.hankenGrotesk(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      );
}
