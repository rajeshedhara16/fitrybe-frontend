/// Activity figures over a span of days: activities recorded in Fitrybe, plus
/// watch workouts once imported from Apple Health or Health Connect.
///
/// Deliberately not the phone's health totals. Those count the whole day of
/// walking about: distance from steps, and the active energy of every errand.
/// Fitrybe is about activities, so every figure here comes from them alone.
class ActivityTotals {
  final int workouts;
  final int calories;
  final double distanceKm;
  final int activeMinutes;

  const ActivityTotals({
    required this.workouts,
    required this.calories,
    required this.distanceKm,
    required this.activeMinutes,
  });

  /// Today's activities, by the phone's local day.
  static ActivityTotals forDay(List<dynamic> activities, {DateTime? now}) {
    final day = now ?? DateTime.now();
    final start = DateTime(day.year, day.month, day.day);
    return _between(activities, start, DateTime(day.year, day.month, day.day + 1));
  }

  /// One calendar month's activities, by the phone's local time.
  static ActivityTotals forMonth(
    List<dynamic> activities, {
    required int year,
    required int month,
  }) =>
      _between(activities, DateTime(year, month), DateTime(year, month + 1));

  static ActivityTotals _between(
      List<dynamic> activities, DateTime start, DateTime end) {
    var count = 0;
    num metres = 0, seconds = 0, kcal = 0;
    for (final a in activities) {
      if (a is! Map) continue;
      final at = DateTime.tryParse('${a['createdAt'] ?? ''}')?.toLocal();
      if (at == null || at.isBefore(start) || !at.isBefore(end)) continue;
      count++;
      metres += (a['distance'] as num?) ?? 0;
      seconds += (a['duration'] as num?) ?? 0;
      kcal += (a['calories'] as num?) ?? 0;
    }
    return ActivityTotals(
      workouts: count,
      calories: kcal.round(),
      distanceKm: metres / 1000,
      activeMinutes: (seconds / 60).round(),
    );
  }
}
