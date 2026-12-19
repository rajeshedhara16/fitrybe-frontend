import 'health_service.dart';

/// Today's figures for the Activity tab, from two sources that see different
/// things.
///
/// The phone's health store (Health Connect, Apple Health) sees the whole day
/// of walking about, but not a workout recorded in Fitrybe, since the app
/// never writes there. Fitrybe's own list sees those workouts, and watch
/// workouts once imported. Each figure takes whichever source saw more,
/// rather than adding them: a run with the phone in a pocket shows up in both,
/// and adding would count it twice. Taking the larger can under-count a day
/// that mixes, say, a long ride with a walk, but it never claims more than
/// happened.
class TodayTotals {
  final int workouts;
  final int calories;
  final double distanceKm;
  final int activeMinutes;

  const TodayTotals({
    required this.workouts,
    required this.calories,
    required this.distanceKm,
    required this.activeMinutes,
  });

  static TodayTotals combine({
    required HealthDataSummary health,
    required List<dynamic> activities,
    DateTime? now,
  }) {
    final today = now ?? DateTime.now();
    var count = 0;
    num metres = 0, seconds = 0, kcal = 0;
    for (final a in activities) {
      if (a is! Map) continue;
      final at = DateTime.tryParse('${a['createdAt'] ?? ''}')?.toLocal();
      if (at == null ||
          at.year != today.year ||
          at.month != today.month ||
          at.day != today.day) {
        continue;
      }
      count++;
      metres += (a['distance'] as num?) ?? 0;
      seconds += (a['duration'] as num?) ?? 0;
      kcal += (a['calories'] as num?) ?? 0;
    }

    int maxInt(int a, int b) => a > b ? a : b;
    return TodayTotals(
      workouts: maxInt(health.workoutsCount, count),
      calories: maxInt(health.calories, kcal.round()),
      distanceKm: health.distanceKm > metres / 1000
          ? health.distanceKm
          : metres / 1000,
      activeMinutes: maxInt(health.activeMinutes, (seconds / 60).round()),
    );
  }
}
