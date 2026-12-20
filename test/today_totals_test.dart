import 'package:flutter_test/flutter_test.dart';
import 'package:fitrybe/services/today_totals.dart';

void main() {
  final now = DateTime(2026, 12, 20, 18);
  Map<String, dynamic> workout(DateTime at, {num m = 0, num s = 0, num kcal = 0}) => {
        'createdAt': at.toUtc().toIso8601String(),
        'distance': m,
        'duration': s,
        'calories': kcal,
      };

  test('adds up today\'s workouts', () {
    final t = TodayTotals.fromActivities([
      workout(DateTime(2026, 12, 20, 7), m: 5200, s: 1800, kcal: 410),
      workout(DateTime(2026, 12, 20, 17), s: 3600, kcal: 220), // yoga
    ], now: now);
    expect(t.workouts, 2);
    expect(t.distanceKm, closeTo(5.2, 1e-9));
    expect(t.activeMinutes, 90);
    expect(t.calories, 630);
  });

  test('yesterday\'s workouts are not today\'s', () {
    final t = TodayTotals.fromActivities([
      workout(DateTime(2026, 12, 19, 23, 30), m: 8000, s: 2400, kcal: 500),
    ], now: now);
    expect(t.workouts, 0);
    expect(t.distanceKm, 0);
    expect(t.calories, 0);
  });

  test('no workouts means zero, not the day\'s walking', () {
    final t = TodayTotals.fromActivities(const [], now: now);
    expect(t.workouts, 0);
    expect(t.distanceKm, 0);
    expect(t.activeMinutes, 0);
  });
}
