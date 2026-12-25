import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:latlong2/latlong.dart';

import '../models/trybe_activity_options.dart';
import '../services/api_service.dart';
import '../services/units.dart';
import '../services/when_format.dart';
import '../services/workout_outbox.dart';
import '../widgets/workout_map.dart';
import 'create_post_screen.dart';

/// When a workout in the log happened. One still on the phone has only its
/// end; a saved one is filed under the time it finished.
DateTime workoutTime(Map<String, dynamic> workout) =>
    DateTime.tryParse('${workout['createdAt'] ?? workout['endTime'] ?? ''}')
        ?.toLocal() ??
    DateTime.now();

/// One of the athlete's own recorded workouts: its route, its figures, and
/// sharing or deleting it.
class RecordedWorkoutScreen extends StatefulWidget {
  const RecordedWorkoutScreen({
    super.key,
    required this.workout,
    this.pendingId,
  });

  final Map<String, dynamic> workout;

  /// Set while the workout is still only on this phone.
  final String? pendingId;

  @override
  State<RecordedWorkoutScreen> createState() => _RecordedWorkoutScreenState();
}

class _RecordedWorkoutScreenState extends State<RecordedWorkoutScreen> {
  static const Color _accent = Color(0xFFFF5722);

  late Map<String, dynamic> _workout = widget.workout;
  bool _isLoadingRoute = false;
  bool _isDeleting = false;

  String? get _id => _workout['id'] as String?;

  @override
  void initState() {
    super.initState();
    WorkoutOutbox().addListener(_onOutbox);
    _loadRoute();
  }

  @override
  void dispose() {
    WorkoutOutbox().removeListener(_onOutbox);
    super.dispose();
  }

  /// It may finish uploading while it is being looked at.
  void _onOutbox() {
    final pendingId = widget.pendingId;
    if (!mounted || pendingId == null) return;
    final saved = WorkoutOutbox().uploaded(pendingId);
    setState(() {
      if (saved != null && _id == null) _workout = {..._workout, ...saved};
    });
  }

  /// The log leaves routes out, being thousands of points each.
  Future<void> _loadRoute() async {
    final id = _id;
    if (id == null || ((_workout['distance'] as num?) ?? 0) <= 0) return;
    _isLoadingRoute = true;
    final full = await ApiService.getActivity(id);
    if (!mounted) return;
    setState(() {
      _isLoadingRoute = false;
      if (full != null) _workout = {..._workout, ...full};
    });
  }

  List<LatLng> get _route {
    final raw = _workout['routeData'];
    if (raw is! List) return const [];
    return [
      for (final p in raw)
        if (p is Map && p['lat'] is num && p['lng'] is num)
          LatLng((p['lat'] as num).toDouble(), (p['lng'] as num).toDouble()),
    ];
  }

  Future<void> _share() async {
    HapticFeedback.mediumImpact();
    final posted = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => CreatePostScreen(activity: _workout)),
    );
    if (posted == true && mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    HapticFeedback.mediumImpact();
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1B1B1E),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'Delete this workout?',
          style: GoogleFonts.hankenGrotesk(
            color: Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: 17,
          ),
        ),
        content: Text(
          'It is taken off your stats, goals and challenges. This cannot be undone.',
          style: GoogleFonts.hankenGrotesk(
            color: Colors.white70,
            fontSize: 13.5,
            height: 1.4,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Keep it',
                style: GoogleFonts.hankenGrotesk(
                    color: Colors.white54, fontWeight: FontWeight.bold)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Delete',
                style: GoogleFonts.hankenGrotesk(
                    color: Colors.redAccent, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;

    setState(() => _isDeleting = true);
    var deleted = false;
    try {
      final id = _id;
      if (id == null) {
        await WorkoutOutbox().remove(widget.pendingId!);
        deleted = true;
      } else {
        deleted = await ApiService.deleteActivity(id);
      }
    } catch (e) {
      debugPrint('Delete workout error: $e');
    }
    if (!mounted) return;
    if (deleted) {
      Navigator.pop(context);
      return;
    }
    setState(() => _isDeleting = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF1F1F22),
        content: Text(
          "Couldn't delete it. Check your connection and try again.",
          style: GoogleFonts.hankenGrotesk(color: Colors.white70),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final route = _route;
    final at = workoutTime(_workout);
    final type = '${_workout['type'] ?? 'Workout'}';
    final metres = (_workout['distance'] as num?) ?? 0;
    final seconds = ((_workout['duration'] as num?) ?? 0).toInt();
    final heartRate = (_workout['avgHeartRate'] as num?)?.toInt() ?? 0;
    final isPending = _id == null;
    final refusal = widget.pendingId == null
        ? null
        : WorkoutOutbox().find(widget.pendingId!)?.refusal;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text(
          '${_workout['title'] ?? type}',
          style: GoogleFonts.hankenGrotesk(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Delete workout',
            onPressed: _isDeleting ? null : _delete,
            icon: const Icon(Icons.delete_outline_rounded,
                color: Colors.white70, size: 22),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                children: [
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(activityIconFor(type), color: _accent, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          [
                            // Most are simply called after their activity.
                            if ('${_workout['title'] ?? type}' != type) type,
                            WhenFormat.day(at),
                            WhenFormat.time(at),
                          ].join(' · '),
                          style: GoogleFonts.hankenGrotesk(
                              color: Colors.white54, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                  if (route.length > 1 || _isLoadingRoute) ...[
                    const SizedBox(height: 16),
                    _buildRoute(route),
                  ],
                  const SizedBox(height: 20),
                  _figure('Time', WhenFormat.stopwatch(seconds)),
                  if (metres > 0) ...[
                    _figure('Distance', Units.distance(metres)),
                    _figure(
                      'Average pace',
                      '${Units.paceClock(seconds / 60 / (metres / 1000))} ${Units.paceUnit}',
                    ),
                  ],
                  _figure('Calories',
                      '${(_workout['calories'] as num?)?.toInt() ?? 0} kcal'),
                  if (heartRate > 0)
                    _figure('Average heart rate', '$heartRate bpm'),
                  if (isPending) ...[
                    const SizedBox(height: 16),
                    Text(
                      refusal == null
                          ? "Saved on this phone. It uploads by itself when you're back online, and can be shared then."
                          : 'Saved on this phone, but Fitrybe could not accept it: $refusal',
                      style: GoogleFonts.hankenGrotesk(
                        color: Colors.white54,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                ],
              ),
            ),
            if (!isPending)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton.icon(
                    onPressed: _isDeleting ? null : _share,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _accent,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: const StadiumBorder(),
                    ),
                    icon: const Icon(Icons.ios_share_rounded, size: 18),
                    label: Text(
                      'Share as post',
                      style: GoogleFonts.hankenGrotesk(
                          fontSize: 15, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRoute(List<LatLng> route) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: Container(
        height: 260,
        color: const Color(0xFF141417),
        child: route.length < 2
            ? const Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white38),
                ),
              )
            : Stack(
                children: [
                  FlutterMap(
                    options: MapOptions(
                      backgroundColor: const Color(0xFF141417),
                      initialCameraFit: CameraFit.coordinates(
                        coordinates: route,
                        padding: const EdgeInsets.all(32),
                        maxZoom: 17,
                      ),
                      interactionOptions: const InteractionOptions(
                        // Dragging is left out so the page still scrolls.
                        flags: InteractiveFlag.pinchZoom |
                            InteractiveFlag.pinchMove |
                            InteractiveFlag.doubleTapZoom,
                      ),
                    ),
                    children: [
                      ...MapTiles.layers(context),
                      ...routeLayers(route, markEnd: true),
                    ],
                  ),
                  const Positioned(right: 8, bottom: 6, child: MapCredit()),
                ],
              ),
      ),
    );
  }

  Widget _figure(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: GoogleFonts.hankenGrotesk(
                  color: Colors.white54, fontSize: 14),
            ),
          ),
          Text(
            value,
            style: GoogleFonts.hankenGrotesk(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
