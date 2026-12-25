import 'package:flutter_test/flutter_test.dart';
import 'package:fitrybe/models/achievement_model.dart';
import 'package:fitrybe/services/achievement_service.dart';
import 'package:fitrybe/services/units.dart';
import 'package:fitrybe/services/when_format.dart';
import 'package:fitrybe/services/workout_figure.dart';

void main() {
  tearDown(() => Units.adopt('METRIC'));

  test('a post shows distance in the reader\'s own unit', () {
    expect(workoutFigure({'distance': 5000}).value, '5.0 km');
    // Short ones are metres too, not 80 km.
    expect(workoutFigure({'distance': 80}).value, '0.1 km');
    Units.adopt('IMPERIAL');
    expect(workoutFigure({'distance': 5000}).value, '3.1 mi');
  });

  test('a post about a workout with no distance shows its time', () {
    for (final distance in [null, 0]) {
      final figure = workoutFigure({'distance': distance, 'duration': 2700});
      expect(figure, (label: 'TIME', value: '45 min'));
    }
  });

  test('posts say how long ago they were made', () {
    final now = DateTime.utc(2026, 12, 25, 12);
    String ago(Duration d) =>
        WhenFormat.ago(now.subtract(d).toIso8601String(), now: now);
    expect(ago(const Duration(seconds: 20)), 'Just now');
    expect(ago(const Duration(minutes: 5)), '5m ago');
    expect(ago(const Duration(hours: 3)), '3h ago');
    expect(ago(const Duration(days: 2)), '2d ago');
    expect(WhenFormat.ago(null), '');
  });

  test('no badge ships with progress or a date of its own', () {
    for (final badge in AchievementData.badges) {
      expect(badge.unlocked, isFalse, reason: badge.id);
      expect(badge.pct, 0, reason: badge.id);
    }
    expect(AchievementService().unlockedCount, 0);
  });

  test('Speed Demon follows the best real pace, where lower is better', () {
    final badge = AchievementData.badges.firstWhere(
      (b) => b.id == 'speed_demon',
    );
    expect(badge.meets(0), isFalse);
    expect(badge.meets(5.4), isFalse);
    // Under 5:00, so 5:00 itself is not enough and must not read 100%.
    expect(badge.meets(5), isFalse);
    expect(badge.copyWith(cur: 5).pct, 99);
    expect(badge.meets(4.9), isTrue);
    expect(badge.copyWith(cur: 4.9).pct, 100);
    expect(badge.copyWith(cur: 10).pct, 50);
  });
}
