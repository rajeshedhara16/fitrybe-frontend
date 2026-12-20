/// Today's workout figures: activities recorded in Fitrybe, plus watch
/// workouts once imported from Apple Health or Health Connect.
///
/// Deliberately not the phone's health totals. Those count the whole day of
/// walking about: distance from steps, and the active energy of every errand.
/// Next to a workout count, that reads as workout distance and calories that
/// never happened, so cards labelled as activity figures use workouts only.
/// Steps have their own place.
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

  static TodayTotals fromActivities(List<dynamic> activities, {DateTime? now}) {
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
    return TodayTotals(
      workouts: count,
      calories: kcal.round(),
      distanceKm: metres / 1000,
      activeMinutes: (seconds / 60).round(),
    );
  }
}
