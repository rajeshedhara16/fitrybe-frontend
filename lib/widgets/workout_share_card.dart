import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/activity_kinds.dart';
import '../models/trybe_activity_options.dart';
import '../services/units.dart';

/// How the figures are laid out on a shared image.
enum ShareDesign {
  classic,
  route,
  bold,
  corner;

  /// Comes with Fitrybe Pro.
  bool get isPro => this == bold || this == corner;
}

/// The shape of a shared image. Drawn at a third of its real size, so a story
/// comes out 1080 by 1920.
enum ShareFormat {
  story('Story', Size(360, 640)),
  square('Square', Size(360, 360));

  const ShareFormat(this.label, this.size);

  final String label;
  final Size size;

  static const pixelRatio = 3.0;
}

/// What is behind the figures.
enum ShareBackdrop {
  photo('Your photo'),
  black('Black'),
  orange('Orange'),
  none('No background');

  const ShareBackdrop(this.label);

  final String label;
}

typedef ShareFigure = ({String label, String value, String unit});

/// A workout, ready to be drawn on an image.
class ShareWorkout {
  const ShareWorkout({
    required this.title,
    required this.type,
    required this.figures,
    required this.route,
  });

  /// From a workout as the API or the outbox has it.
  factory ShareWorkout.from(Map<String, dynamic> workout) {
    final type = '${workout['type'] ?? 'Workout'}';
    final title = '${workout['title'] ?? ''}'.trim();
    return ShareWorkout(
      title: title.isEmpty ? type : title,
      type: type,
      figures: _figuresOf(workout, type),
      route: _routeOf(workout['routeData']),
    );
  }

  final String title;
  final String type;

  /// The most telling one first. Never empty: a workout always has a time.
  final List<ShareFigure> figures;

  /// The shape of the route, one unit being its longer side. Only the shape:
  /// nothing on the image says where in the world it was.
  final List<Offset> route;

  bool get hasRoute => route.length > 1;

  static List<ShareFigure> _figuresOf(
      Map<String, dynamic> workout, String type) {
    final seconds = ((workout['duration'] as num?) ?? 0).toInt();
    final metres = ((workout['distance'] as num?) ?? 0).toDouble();
    final calories = ((workout['calories'] as num?) ?? 0).round();
    final heartRate = ((workout['avgHeartRate'] as num?) ?? 0).round();

    final time = (label: 'Time', value: timeText(seconds), unit: '');
    if (metres > 0 && ActivityKinds.tracksDistance(type)) {
      final pace = seconds / 60 / (metres / 1000);
      return [
        (
          label: 'Distance',
          value: Units.distanceFrom(metres).toStringAsFixed(2),
          unit: Units.distanceUnit,
        ),
        // Slower than this is standing about, and says nothing.
        if (pace > 0 && pace < 60)
          (
            label: 'Pace',
            value: Units.pace(pace).split(' ').first,
            unit: Units.paceUnit,
          ),
        time,
      ];
    }
    return [
      time,
      if (calories > 0) (label: 'Calories', value: '$calories', unit: 'kcal'),
      if (heartRate > 0)
        (label: 'Heart rate', value: '$heartRate', unit: 'bpm'),
    ];
  }

  /// "37s", "41m 37s" or "1h 05m".
  static String timeText(int seconds) {
    String two(int n) => n.toString().padLeft(2, '0');
    final h = seconds ~/ 3600, m = seconds ~/ 60 % 60, s = seconds % 60;
    if (h > 0) return '${h}h ${two(m)}m';
    if (m > 0) return '${m}m ${two(s)}s';
    return '${s}s';
  }

  static List<Offset> _routeOf(Object? raw) {
    if (raw is! List) return const [];
    final points = [
      for (final p in raw)
        if (p is Map && p['lat'] is num && p['lng'] is num)
          (lat: (p['lat'] as num).toDouble(), lng: (p['lng'] as num).toDouble()),
    ];
    if (points.length < 2) return const [];

    // Degrees of longitude shrink away from the equator. Without this a loop
    // in London would come out half as wide again as it was.
    final shrink = math.cos(points.first.lat * math.pi / 180);
    final flat = [for (final p in points) Offset(p.lng * shrink, -p.lat)];
    var box = flat.first & Size.zero;
    for (final p in flat) {
      box = box.expandToInclude(p & Size.zero);
    }
    // About 30 metres. Anything smaller is the GPS wandering on the spot.
    if (box.longestSide < 0.00027) return const [];

    final shape = <Offset>[];
    for (final p in flat) {
      final at = (p - box.topLeft) / box.longestSide;
      // Points closer than can be seen only slow the drawing down.
      if (shape.isEmpty || (at - shape.last).distance > 0.002) shape.add(at);
    }
    return shape;
  }
}

/// A workout drawn as an image to share outside Fitrybe.
class WorkoutShareCard extends StatelessWidget {
  const WorkoutShareCard({
    super.key,
    required this.workout,
    required this.design,
    required this.format,
    required this.backdrop,
    this.photo,
  });

  final ShareWorkout workout;
  final ShareDesign design;
  final ShareFormat format;
  final ShareBackdrop backdrop;
  final ImageProvider? photo;

  static const Color orange = Color(0xFFFF5722);

  Color get _accent => backdrop == ShareBackdrop.orange ? Colors.white : orange;

  /// Whether what is behind the figures could be as bright as they are.
  bool get _needsShadow =>
      backdrop == ShareBackdrop.photo || backdrop == ShareBackdrop.none;

  List<Shadow>? get _shadows => _needsShadow
      ? [Shadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: 10)]
      : null;

  bool get _isStory => format == ShareFormat.story;

  @override
  Widget build(BuildContext context) {
    // The image is the same for everyone, so the phone's text size is not
    // applied to it.
    return MediaQuery.withNoTextScaling(
      child: SizedBox.fromSize(
        size: format.size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ..._background(),
            Padding(
              // Instagram and WhatsApp put their own buttons over the top and
              // bottom of a story.
              padding: _isStory
                  ? const EdgeInsets.fromLTRB(32, 84, 32, 92)
                  : const EdgeInsets.all(26),
              child: switch (design) {
                ShareDesign.classic => _classic(),
                ShareDesign.route => _route(),
                ShareDesign.bold => _bold(),
                ShareDesign.corner => _corner(),
              },
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _background() => switch (backdrop) {
        ShareBackdrop.photo => [
            const ColoredBox(color: Colors.black),
            if (photo != null)
              Image(image: photo!, fit: BoxFit.cover, gaplessPlayback: true),
            // Enough for white to read on a bright sky.
            ColoredBox(color: Colors.black.withValues(alpha: 0.16)),
          ],
        ShareBackdrop.black => const [ColoredBox(color: Colors.black)],
        ShareBackdrop.orange => const [ColoredBox(color: orange)],
        ShareBackdrop.none => const [],
      };

  // ── Designs ──────────────────────────────────────────────────────────────

  /// Everything down the middle.
  Widget _classic() {
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final f in workout.figures) ...[
              _figure(f, size: 34, align: CrossAxisAlignment.center),
              const SizedBox(height: 16),
            ],
            const SizedBox(height: 6),
            if (workout.hasRoute)
              SizedBox(width: 150, height: 110, child: _line(4.5))
            else
              Icon(activityIconFor(workout.type),
                  color: _accent, size: 52, shadows: _shadows),
            const SizedBox(height: 24),
            _wordmark(20),
          ],
        ),
      ),
    );
  }

  /// The route as large as it goes, with the figures under it.
  Widget _route() {
    return Column(
      children: [
        _wordmark(18),
        const SizedBox(height: 22),
        Expanded(child: SizedBox(width: double.infinity, child: _line(6))),
        const SizedBox(height: 22),
        _figureRow(workout.figures, 25),
      ],
    );
  }

  /// One figure across the whole width.
  Widget _bold() {
    final first = workout.figures.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _wordmark(18),
        const Spacer(),
        _name(17),
        SizedBox(
          width: double.infinity,
          child: FittedBox(
            alignment: Alignment.centerLeft,
            child: Text.rich(
              TextSpan(
                text: first.value,
                children: [
                  if (first.unit.isNotEmpty)
                    TextSpan(
                      text: ' ${first.unit}',
                      style: const TextStyle(fontSize: 34),
                    ),
                ],
              ),
              maxLines: 1,
              style: _number(96),
            ),
          ),
        ),
        if (workout.figures.length > 1) ...[
          const SizedBox(height: 10),
          _figureRow(workout.figures.skip(1).toList(), 27),
        ],
      ],
    );
  }

  /// Small and low, so the photo is what is looked at.
  Widget _corner() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Spacer(),
        if (workout.hasRoute) ...[
          SizedBox(
            width: 84,
            height: 84,
            child: _line(3.5, alignment: Alignment.bottomLeft),
          ),
          const SizedBox(height: 16),
        ],
        _name(16),
        const SizedBox(height: 8),
        _figureRow(workout.figures, 20),
        const SizedBox(height: 18),
        _wordmark(14),
      ],
    );
  }

  // ── Pieces ───────────────────────────────────────────────────────────────

  TextStyle _number(double size) => GoogleFonts.anybody(
        color: Colors.white,
        fontSize: size,
        height: 1.15,
        fontWeight: FontWeight.w800,
        shadows: _shadows,
      );

  Widget _name(double size) => Row(
        children: [
          Icon(activityIconFor(workout.type),
              color: _accent, size: size * 1.3, shadows: _shadows),
          SizedBox(width: size * 0.45),
          Flexible(
            child: Text(
              workout.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.hankenGrotesk(
                color: Colors.white,
                fontSize: size,
                fontWeight: FontWeight.w700,
                shadows: _shadows,
              ),
            ),
          ),
        ],
      );

  Widget _figure(
    ShareFigure figure, {
    required double size,
    CrossAxisAlignment align = CrossAxisAlignment.start,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: align,
      children: [
        Text(
          figure.label,
          style: GoogleFonts.hankenGrotesk(
            color: Colors.white.withValues(alpha: 0.9),
            fontSize: math.max(12, size * 0.44),
            fontWeight: FontWeight.w600,
            shadows: _shadows,
          ),
        ),
        Text(
          figure.unit.isEmpty ? figure.value : '${figure.value} ${figure.unit}',
          maxLines: 1,
          style: _number(size),
        ),
      ],
    );
  }

  Widget _figureRow(List<ShareFigure> figures, double size) => SizedBox(
        width: double.infinity,
        // Shrunk together rather than one by one, so they stay one size.
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: design == ShareDesign.route
              ? Alignment.center
              : Alignment.centerLeft,
          child: Row(
            children: [
              for (final (i, f) in figures.indexed) ...[
                if (i > 0) SizedBox(width: size),
                _figure(f, size: size),
              ],
            ],
          ),
        ),
      );

  Widget _line(double width, {Alignment alignment = Alignment.center}) =>
      CustomPaint(
        painter: _RoutePainter(
          route: workout.route,
          color: _accent,
          width: width,
          alignment: alignment,
          hasShadow: _needsShadow,
        ),
      );

  Widget _wordmark(double height) => SvgPicture.asset(
        'assets/images/fitrybe-wordmark-white.svg',
        height: height,
      );
}

class _RoutePainter extends CustomPainter {
  const _RoutePainter({
    required this.route,
    required this.color,
    required this.width,
    required this.alignment,
    required this.hasShadow,
  });

  final List<Offset> route;
  final Color color;
  final double width;
  final Alignment alignment;
  final bool hasShadow;

  @override
  void paint(Canvas canvas, Size size) {
    if (route.length < 2) return;
    var shape = Size.zero;
    for (final p in route) {
      shape = Size(math.max(shape.width, p.dx), math.max(shape.height, p.dy));
    }
    // Half the line's width stays inside on every side.
    final room = (Offset.zero & size).deflate(width / 2);
    final scale = math.min(
      shape.width == 0 ? double.infinity : room.width / shape.width,
      shape.height == 0 ? double.infinity : room.height / shape.height,
    );
    final box = alignment.inscribe(shape * scale, room);

    final path = Path();
    for (final (i, p) in route.indexed) {
      final at = box.topLeft + p * scale;
      i == 0 ? path.moveTo(at.dx, at.dy) : path.lineTo(at.dx, at.dy);
    }
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (hasShadow) {
      canvas.drawPath(
        path,
        paint
          ..color = Colors.black.withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
    }
    canvas.drawPath(
      path,
      paint
        ..color = color
        ..maskFilter = null,
    );
  }

  @override
  bool shouldRepaint(_RoutePainter old) =>
      old.route != route ||
      old.color != color ||
      old.width != width ||
      old.alignment != alignment ||
      old.hasShadow != hasShadow;
}
