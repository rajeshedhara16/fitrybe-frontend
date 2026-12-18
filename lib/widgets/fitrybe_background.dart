import 'dart:math';

import 'package:flutter/material.dart';

/// The black, grain and warm glow behind the screens before the feed.
class FitrybeBackground extends StatefulWidget {
  final bool isSubtle;
  const FitrybeBackground({super.key, this.isSubtle = false});

  @override
  State<FitrybeBackground> createState() => _FitrybeBackgroundState();
}

class _FitrybeBackgroundState extends State<FitrybeBackground> {
  late final double _glowWidth;
  late final double _glowHeight;

  double? _top;
  double? _bottom;
  double? _left;
  double? _right;

  late final double _alpha;
  late final double _radialStop;

  @override
  void initState() {
    super.initState();
    final random = Random();

    // 1. Random size & aspect ratio (creates distinct shapes of elliptical fog)
    _glowWidth = 350.0 + random.nextDouble() * 250.0; // 350 to 600
    _glowHeight = 300.0 + random.nextDouble() * 250.0; // 300 to 550

    // 2. Random opacity / stop density
    _alpha = 0.25 + random.nextDouble() * 0.15; // 0.25 to 0.40
    _radialStop = 0.65 + random.nextDouble() * 0.15; // 0.65 to 0.80

    // 3. Random location positioning (placed off-screen or on edges to bleed inward)
    final positionType = random.nextInt(4);
    switch (positionType) {
      case 0: // Bottom edge area
        _bottom = -120.0 + random.nextDouble() * 90.0; // -120 to -30
        _left = -100.0 + random.nextDouble() * 200.0;
        break;
      case 1: // Top edge area
        _top = -120.0 + random.nextDouble() * 90.0; // -120 to -30
        _right = -100.0 + random.nextDouble() * 200.0;
        break;
      case 2: // Left edge area
        _top = 100.0 + random.nextDouble() * 300.0;
        _left = -160.0 + random.nextDouble() * 90.0;
        break;
      case 3: // Right edge area
        _top = 100.0 + random.nextDouble() * 300.0;
        _right = -160.0 + random.nextDouble() * 90.0;
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final primaryAlpha = widget.isSubtle ? 0.10 : 0.35;
    final secondaryAlpha = widget.isSubtle ? 0.08 : 0.28;
    final randomAlpha = widget.isSubtle ? _alpha * 0.35 : _alpha;

    // Always as tall as the screen, whatever room the page has left. Half of the
    // glows hang from the bottom edge, and would ride up with the keyboard.
    return ClipRect(
      child: OverflowBox(
        alignment: Alignment.topCenter,
        minHeight: size.height,
        maxHeight: size.height,
        // Painted once, not again for every frame that something above it moves.
        child: RepaintBoundary(child: _layers(size, primaryAlpha, secondaryAlpha, randomAlpha)),
      ),
    );
  }

  Widget _layers(
    Size size,
    double primaryAlpha,
    double secondaryAlpha,
    double randomAlpha,
  ) {
    return Stack(
      children: [
        // 1. Deep custom color background fill (pure black)
        Positioned.fill(
          child: Container(color: Colors.black),
        ),

        // 2. Grain pattern overlay (custom textured noise overlay)
        Positioned.fill(
          child: CustomPaint(
            painter: _GrainPainter(),
          ),
        ),

        // 3. Dynamic ambient glow orb behind the glass card (primary warm FitRybe tone)
        Positioned(
          top: size.height * 0.26,
          right: -50,
          child: Container(
            width: 320,
            height: 320,
            decoration: BoxDecoration(
              gradient: RadialGradient(
                colors: [
                  Color(0xFFFF5722).withValues(alpha: primaryAlpha),
                  const Color(0xFFFF5722).withValues(alpha: 0.0),
                ],
                stops: const [0.0, 0.75],
              ),
            ),
          ),
        ),

        // 4. Secondary ambient glow orb behind the glass card (vibrant amber / coral)
        Positioned(
          bottom: size.height * 0.18,
          left: -50,
          child: Container(
            width: 280,
            height: 280,
            decoration: BoxDecoration(
              gradient: RadialGradient(
                colors: [
                  Color(0xFFFE6A2B).withValues(alpha: secondaryAlpha),
                  const Color(0xFFFE6A2B).withValues(alpha: 0.0),
                ],
                stops: const [0.0, 0.75],
              ),
            ),
          ),
        ),

        // 5. Randomized Atmospheric Radial Glow
        Positioned(
          top: _top,
          bottom: _bottom,
          left: _left,
          right: _right,
          child: Container(
            width: _glowWidth,
            height: _glowHeight,
            decoration: BoxDecoration(
              gradient: RadialGradient(
                colors: [
                  Color(0xFFFF5722).withValues(alpha: randomAlpha),
                  const Color(0xFFFF5722).withValues(alpha: 0.0),
                ],
                stops: [0.0, _radialStop],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _GrainPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.015)
      ..strokeWidth = 1.0;

    const grid = 6.0;
    for (double y = 0; y < size.height; y += grid) {
      for (double x = 0; x < size.width; x += grid) {
        canvas.drawRect(Rect.fromLTWH(x, y, 1, 1), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
