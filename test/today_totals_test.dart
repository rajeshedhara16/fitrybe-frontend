import 'package:flutter_test/flutter_test.dart';
import 'package:fitrybe/services/health_service.dart';
import 'package:fitrybe/services/today_totals.dart';

HealthDataSummary health({int kcal = 0, double km = 0, int mins = 0, int workouts = 0}) =>
    HealthDataSummary(
      todaySteps: 0,
      todayCalories: kcal,
      todayDistanceKm: km,
      todayHeartRate: 0,
      todayActiveMinutes: mins,
      todayWorkoutsCount: workouts,
      weeklySteps: 0,
      weeklyCalories: 0,
      weeklyDistanceKm: 0,
      weeklyWorkoutsCount: 0,
    );

void main() {
  final now = DateTime(2026, 12, 20, 18);
  Map<String, dynamic> workout(DateTime at, {num m = 0, num s = 0, num kcal = 0}) => {
        'createdAt': at.toUtc().toIso8601String(),
        'distance': m,
        'duration': s,
        'calories': kcal,
      };

  test('a Fitrybe run counts even with no health access at all', () {
    final t = TodayTotals.combine(
      health: health(),
      activities: [workout(DateTime(2026, 12, 20, 7), m: 5000, s: 1800, kcal: 350)],
      now: now,
    );
    expect(t.workouts, 1);
    expect(t.distanceKm, 5.0);
    expect(t.calories, 350);
    expect(t.activeMinutes, 30);
  });

  test('a run the phone also saw is not counted twice', () {
    final t = TodayTotals.combine(
      health: health(km: 8, kcal: 500, mins: 60),
      activities: [workout(DateTime(2026, 12, 20, 7), m: 5000, s: 1800, kcal: 350)],
      now: now,
    );
    expect(t.distanceKm, 8, reason: 'the day of walking already includes the run');
    expect(t.calories, 500);
    expect(t.activeMinutes, 60);
  });

  test('only today counts', () {
    final t = TodayTotals.combine(
      health: health(),
      activities: [
        workout(DateTime(2026, 12, 19, 23, 30), m: 9000, s: 3000, kcal: 600),
        'not a workout',
      ],
      now: now,
    );
    expect(t.workouts, 0);
    expect(t.distanceKm, 0);
  });

  test('the watch\'s workout count wins when it saw more', () {
    final t = TodayTotals.combine(health: health(workouts: 3), activities: const [], now: now);
    expect(t.workouts, 3);
  });
}
