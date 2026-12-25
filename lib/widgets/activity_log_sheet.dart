import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/trybe_activity_options.dart';
import '../screens/recorded_workout_screen.dart';
import '../services/units.dart';
import '../services/when_format.dart';
import '../services/workout_log.dart';
import '../services/workout_outbox.dart';

/// The recorder's history: workouts still on the phone first, then the saved
/// ones. Tapping one opens it.
Future<void> showActivityLog(BuildContext context, WorkoutLog log) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ActivityLogSheet(log: log),
    );

class ActivityLogSheet extends StatelessWidget {
  const ActivityLogSheet({super.key, required this.log});

  final WorkoutLog log;

  static const Color _accent = Color(0xFFFF5722);

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 36, sigmaY: 36),
        child: Container(
          height: MediaQuery.sizeOf(context).height * 0.82,
          color: const Color(0xFF2A2A2E).withValues(alpha: 0.55),
          child: ListenableBuilder(
            listenable:
                Listenable.merge([log, WorkoutOutbox(), Units.notifier]),
            builder: (context, _) => _build(context),
          ),
        ),
      ),
    );
  }

  Widget _build(BuildContext context) {
    final waiting = WorkoutOutbox().waiting;
    final rows = [
      for (final w in waiting) (workout: w.payload, pending: w),
      for (final a in log.saved)
        (workout: a, pending: null as PendingWorkout?),
    ];
    final full = log.saved.length >= WorkoutLog.pageSize;

    return Column(
      children: [
        const SizedBox(height: 12),
        Container(
          width: 48,
          height: 5,
          decoration: BoxDecoration(
            color: Colors.white24,
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Activity Log',
                  style: GoogleFonts.hankenGrotesk(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (rows.isNotEmpty)
                Text(
                  full
                      ? 'Last ${WorkoutLog.pageSize}'
                      : rows.length == 1
                          ? '1 session'
                          : '${rows.length} sessions',
                  style: GoogleFonts.hankenGrotesk(
                    color: Colors.white38,
                    fontSize: 12,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Expanded(
          child: rows.isEmpty
              ? _buildEmpty()
              : ListView.separated(
                  padding: EdgeInsets.fromLTRB(
                      20, 0, 20, 24 + MediaQuery.paddingOf(context).bottom),
                  physics: const BouncingScrollPhysics(),
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, i) =>
                      _buildRow(context, rows[i].workout, rows[i].pending),
                ),
        ),
      ],
    );
  }

  Widget _buildEmpty() {
    if (log.isLoading) {
      return const Center(child: CircularProgressIndicator(color: _accent));
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              log.failed ? Icons.cloud_off_rounded : Icons.history_rounded,
              color: Colors.white24,
              size: 56,
            ),
            const SizedBox(height: 16),
            Text(
              log.failed ? "Couldn't load your workouts" : 'No sessions yet',
              textAlign: TextAlign.center,
              style: GoogleFonts.hankenGrotesk(
                color: Colors.white54,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            if (log.failed)
              TextButton(
                onPressed: log.load,
                child: Text(
                  'Try again',
                  style: GoogleFonts.hankenGrotesk(
                    color: _accent,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRow(
    BuildContext context,
    Map<String, dynamic> workout,
    PendingWorkout? pending,
  ) {
    final at = workoutTime(workout);
    final metres = (workout['distance'] as num?) ?? 0;
    final heartRate = (workout['avgHeartRate'] as num?)?.toInt() ?? 0;
    final type = '${workout['type'] ?? 'Workout'}';

    return Material(
      color: const Color(0xFF1A1A1E),
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                RecordedWorkoutScreen(workout: workout, pendingId: pending?.id),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: _accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(activityIconFor(type), color: _accent, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${workout['title'] ?? type}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.hankenGrotesk(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${WhenFormat.day(at)} · ${WhenFormat.time(at)}',
                          style: GoogleFonts.hankenGrotesk(
                            color: Colors.white38,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 92),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        WhenFormat.stopwatch(
                            ((workout['duration'] as num?) ?? 0).toInt()),
                        style: GoogleFonts.anybody(
                          color: Colors.white70,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 6,
                children: [
                  if (metres > 0)
                    _chip(Icons.map_outlined,
                        Units.distance(metres).toUpperCase()),
                  _chip(Icons.local_fire_department_outlined,
                      '${(workout['calories'] as num?)?.toInt() ?? 0} KCAL'),
                  if (heartRate > 0)
                    _chip(Icons.favorite_outline_rounded, '$heartRate BPM'),
                  if (pending != null)
                    _chip(
                      Icons.cloud_upload_outlined,
                      pending.refusal == null
                          ? 'WAITING TO UPLOAD'
                          : 'NOT UPLOADED',
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(IconData icon, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: _accent, size: 13),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.hankenGrotesk(
              color: Colors.white54,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    );
  }
}
