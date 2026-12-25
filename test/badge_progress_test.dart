import 'package:flutter_test/flutter_test.dart';
import 'package:fitrybe/models/achievement_model.dart';
import 'package:fitrybe/services/badge_progress.dart';

/// A workout saved at a local time in June 2026.
Map<String, dynamic> _workout(
  int day,
  int hour, {
  String type = 'Running',
  double km = 0,
  double? pace,
  int kcal = 0,
}) => {
  'type': type,
  'distance': km * 1000,
  'avgPace': pace,
  'calories': kcal,
  'createdAt': DateTime(2026, 6, day, hour).toUtc().toIso8601String(),
};

Map<String, double> _measure(
  List<Map<String, dynamic>> activities, {
  List<Map<String, dynamic>> records = const [],
  Map<String, dynamic> summary = const {},
  List<dynamic> goals = const [],
  Map<String, dynamic> groups = const {},
  int today = 20,
}) => BadgeProgress.measure(
  analytics: {
    'summary': summary,
    'records': records,
    'recentActivities': activities.reversed.toList(),
  },
  goals: goals,
  groups: groups,
  now: DateTime(2026, 6, today, 22),
);

void main() {
  test('every measured badge exists, and only untracked ones are missing', () {
    final ids = AchievementData.badges.map((b) => b.id).toSet();
    final measured = _measure([]).keys.toSet();
    expect(measured.difference(ids), isEmpty);
    expect(ids.difference(measured), {
      'full_house',
      'explorer',
      'wanderer',
      'new_territory',
    });
  });

  test('a new account has earned nothing', () {
    final measured = BadgeProgress.measure();
    for (final badge in AchievementData.badges) {
      expect(badge.meets(measured[badge.id] ?? 0), isFalse, reason: badge.id);
    }
  });

  test('one-go distance badges ignore the total', () {
    final p = _measure(
      [],
      summary: {'totalWorkouts': 40, 'totalDistanceKm': 120},
      records: [
        {'type': 'Running', 'longestDistanceKm': 4.2, 'totalDistanceKm': 100},
        {
          'type': 'Hiking',
          'longestDistanceKm': 6,
          'totalDistanceKm': 20,
          'longestDurationSecs': 5400,
        },
      ],
    );
    expect(p['first_5k'], 6);
    expect(p['ten_k'], 6);
    expect(p['marathoner'], 6);
    expect(p['hundred_k'], 120);
    expect(p['trailblazer'], 20);
    expect(p['long_haul'], 90);
    expect(p['century_club'], 40);
  });

  test('early and late badges look at the clock', () {
    final p = _measure([
      _workout(1, 5),
      _workout(2, 6),
      _workout(3, 7),
      _workout(4, 12),
      _workout(5, 20),
      _workout(6, 21),
      _workout(7, 23),
      _workout(8, 1),
    ]);
    expect(p['early_bird'], 2);
    expect(p['night_owl'], 3);
  });

  test('group badges come from the server, not from workouts', () {
    final workouts = [for (var d = 1; d <= 20; d++) _workout(d, 12)];
    final alone = _measure(workouts);
    expect(alone['team_player'], 0);
    expect(alone['dynamic_duo'], 0);
    expect(alone['strong_partner'], 0);
    final p = _measure(
      workouts,
      groups: {'sessions': 7, 'mostWithOnePartner': 5},
    );
    expect(p['team_player'], 7);
    expect(p['dynamic_duo'], 5);
    expect(p['strong_partner'], 5);
  });

  test('Perfect Week needs the daily goal, from when it was set', () {
    Map<String, dynamic> goal(int day, {String frequency = 'Daily'}) => {
      'activity': 'Running',
      'metric': 'Distance',
      'targetValue': 3,
      'unit': 'Km',
      'frequency': frequency,
      'createdAt': DateTime(2026, 6, day, 15).toUtc().toIso8601String(),
    };
    final days = [for (var d = 8; d <= 20; d++) _workout(d, 12, km: 3)];
    double week(List<Map<String, dynamic>> goals, [List? w]) =>
        _measure(w?.cast() ?? days, goals: goals)['perfect_week']!;
    expect(week([]), 0);
    expect(week([goal(1, frequency: 'Weekly')]), 0);
    expect(week([goal(1)]), 13);
    // Set today: the days before do not count, today does.
    expect(week([goal(20)]), 1);
    // A day short of the goal breaks it.
    expect(
      week(
        [goal(1)],
        [
          for (var d = 8; d <= 20; d++) _workout(d, 12, km: d == 17 ? 1 : 3),
        ],
      ),
      3,
    );
  });

  group('Personal Best', () {
    double best(List<Map<String, dynamic>> w) => _measure(w)['personal_best']!;

    test('the first go is not a best, a faster one is', () {
      final first = _workout(1, 12, km: 5, pace: 6);
      expect(best([first]), 0);
      expect(best([first, _workout(2, 12, km: 5, pace: 6.1)]), 0);
      expect(best([first, _workout(2, 12, km: 4.95, pace: 5.8)]), 1);
    });

    test('a short sprint does not beat a long run', () {
      expect(
        best([
          _workout(1, 12, km: 10, pace: 6),
          _workout(2, 12, km: 1.5, pace: 4),
        ]),
        0,
      );
    });

    test('a ride does not beat a run', () {
      expect(
        best([
          _workout(1, 12, km: 5, pace: 6),
          _workout(2, 12, km: 20, pace: 2.5, type: 'Cycling'),
        ]),
        0,
      );
    });
  });

  test('Speed Demon takes the best run of 5 km or more', () {
    final p = _measure([
      _workout(1, 12, km: 5.2, pace: 5.45),
      _workout(2, 12, km: 6, pace: 5.6),
      _workout(3, 12, km: 2, pace: 4),
      _workout(4, 12, km: 30, pace: 2, type: 'Cycling'),
    ]);
    expect(p['speed_demon'], 5.45);
  });
}
