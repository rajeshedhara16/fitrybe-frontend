import 'package:flutter_test/flutter_test.dart';
import 'package:fitrybe/services/activity_totals.dart';

void main() {
  final now = DateTime(2026, 12, 20, 18);
  Map<String, dynamic> workout(DateTime at, {num m = 0, num s = 0, num kcal = 0}) => {
        'createdAt': at.toUtc().toIso8601String(),
        'distance': m,
        'duration': s,
        'calories': kcal,
      };

  group('a day', () {
    test('adds up today\'s activities', () {
      final t = ActivityTotals.forDay([
        workout(DateTime(2026, 12, 20, 7), m: 5200, s: 1800, kcal: 410),
        workout(DateTime(2026, 12, 20, 17), s: 3600, kcal: 220), // yoga
      ], now: now);
      expect(t.workouts, 2);
      expect(t.distanceKm, closeTo(5.2, 1e-9));
      expect(t.activeMinutes, 90);
      expect(t.calories, 630);
    });

    test('yesterday\'s activities are not today\'s', () {
      final t = ActivityTotals.forDay([
        workout(DateTime(2026, 12, 19, 23, 30), m: 8000, s: 2400, kcal: 500),
      ], now: now);
      expect(t.workouts, 0);
      expect(t.distanceKm, 0);
      expect(t.calories, 0);
    });

    test('no activities means zero, not the day\'s walking', () {
      final t = ActivityTotals.forDay(const [], now: now);
      expect(t.workouts, 0);
      expect(t.distanceKm, 0);
      expect(t.activeMinutes, 0);
    });
  });

  group('a month', () {
    final list = [
      workout(DateTime(2026, 11, 30, 23, 59), m: 3000, s: 900, kcal: 200),
      workout(DateTime(2026, 12, 1, 0, 0), m: 5000, s: 1800, kcal: 400),
      workout(DateTime(2026, 12, 31, 23, 59), m: 10000, s: 3600, kcal: 700),
      workout(DateTime(2027, 1, 1, 0, 0), m: 7000, s: 2400, kcal: 500),
    ];

    test('counts every day of the month, first to last minute', () {
      final t = ActivityTotals.forMonth(list, year: 2026, month: 12);
      expect(t.workouts, 2);
      expect(t.distanceKm, closeTo(15, 1e-9));
      expect(t.activeMinutes, 90);
      expect(t.calories, 1100);
    });

    test('a month with nothing is all zeros', () {
      final t = ActivityTotals.forMonth(list, year: 2026, month: 10);
      expect(t.workouts, 0);
      expect(t.activeMinutes, 0);
    });

    test('December rolls over into January', () {
      expect(ActivityTotals.forMonth(list, year: 2027, month: 1).workouts, 1);
    });
  });
}
