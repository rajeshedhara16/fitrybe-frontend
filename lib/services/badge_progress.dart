import 'goal_progress.dart';

/// Works out how far along each badge is, from what was really logged.
///
/// Keyed by badge id, because a badge's unit does not say what it measures:
/// "5 km in one go" and "100 km in total" are both kilometres. A badge that is
/// missing here measures something nobody records yet (routes, areas, a whole
/// Trybe active on one day) and stays locked rather than guessing.
class BadgeProgress {
  const BadgeProgress._();

  static Map<String, double> measure({
    Map<String, dynamic> analytics = const {},
    List<dynamic> goals = const [],
    List<dynamic> trybes = const [],
    Map<String, dynamic> challenges = const {},
    Map<String, dynamic> groups = const {},
    DateTime? now,
  }) {
    final summary = _map(analytics['summary']);
    final records = _maps(analytics['records']);
    final activities = _maps(analytics['recentActivities']);

    final workouts = _num(summary['totalWorkouts']);
    final totalKm = _num(summary['totalDistanceKm']);
    final longestKm = _most(records, 'longestDistanceKm');
    final trailKm = records
        .where((r) => _isTrail('${r['type'] ?? ''}'))
        .fold(0.0, (sum, r) => sum + _num(r['totalDistanceKm']));
    final streak = GoalProgress.currentStreak(
      GoalProgress.activeDays(activities),
      now: now,
    ).toDouble();
    final hours = [
      for (final a in activities)
        ?DateTime.tryParse('${a['createdAt'] ?? ''}')?.toLocal().hour,
    ];
    final partnerSessions = _num(groups['mostWithOnePartner']);

    return {
      for (final id in const [
        'first_step', 'getting_started', 'on_the_move', 'unstoppable',
        'century_club',
      ])
        id: workouts,

      for (final id in const ['first_5k', 'ten_k', 'marathoner']) id: longestKm,
      for (final id in const ['hundred_k', 'road_warrior', 'thousand_km'])
        id: totalKm,
      'trailblazer': trailKm,

      for (final id in const ['streak_3', 'streak_7', 'streak_30', 'streak_100'])
        id: streak,
      'perfect_week': _dailyGoalStreak(goals, activities, now),

      'personal_best': _hasPersonalBest(activities) ? 1 : 0,
      'speed_demon': _bestRunPace(activities),
      'long_haul': _most(records, 'longestDurationSecs') / 60,
      // The small hours belong to the night before, not to an early start.
      'early_bird': hours.where((h) => h >= 4 && h < 7).length.toDouble(),
      'night_owl': hours.where((h) => h >= 21 || h < 4).length.toDouble(),

      'first_trybe': trybes.length.toDouble(),
      'team_player': _num(groups['sessions']),
      'dynamic_duo': partnerSessions,
      'strong_partner': partnerSessions,
      'crew_goals': _num(challenges['largestGroupCompleted']),
      // The biggest Trybe this athlete started, by people in it.
      'rally_leader': _most(
        _maps(trybes).where((t) => t['myRole'] == 'CREATOR'),
        'memberCount',
      ),

      'challenger': _num(challenges['joined']),
      'challenge_acc': _num(challenges['completed']),
      'challenge_mach': _num(challenges['completed']),
      'podium_finish': _num(challenges['podiums']),
      'champion': _num(challenges['wins']),
    };
  }

  static double _num(Object? raw) => raw is num ? raw.toDouble() : 0;

  static Map<String, dynamic> _map(Object? raw) =>
      raw is Map ? Map<String, dynamic>.from(raw) : const {};

  static List<Map<String, dynamic>> _maps(Object? raw) => [
        if (raw is List)
          for (final item in raw)
            if (item is Map) Map<String, dynamic>.from(item),
      ];

  static double _most(Iterable<Map<String, dynamic>> rows, String key) =>
      rows.fold(0.0, (most, row) {
        final value = _num(row[key]);
        return value > most ? value : most;
      });

  static bool _isTrail(String type) {
    final key = type.toLowerCase();
    return key.contains('trail') || key == 'hiking' || key == 'hike' ||
        key == 'nature walk';
  }

  /// Days in a row the daily goal was met. Days before the goal was set do not
  /// count: setting an easy one today must not fill in last week.
  static double _dailyGoalStreak(
    List<dynamic> goals,
    List<Map<String, dynamic>> activities,
    DateTime? now,
  ) {
    var best = 0;
    for (final goal in _maps(goals)) {
      final period = '${goal['frequency'] ?? goal['period'] ?? ''}';
      if (period.toLowerCase() != 'daily') continue;
      final set = DateTime.tryParse('${goal['createdAt'] ?? ''}')?.toLocal();
      final from = set == null ? null : DateTime(set.year, set.month, set.day);
      final counted = [
        for (final a in activities)
          if (from == null ||
              !(DateTime.tryParse('${a['createdAt'] ?? ''}')
                      ?.toLocal()
                      .isBefore(from) ??
                  true))
            a,
      ];
      final streak = GoalProgress.periodStreak(goal, counted, now: now);
      if (streak > best) best = streak;
    }
    return best.toDouble();
  }

  /// Fastest average pace, in minutes per kilometre, over a run of at least
  /// 5 km. 0 when there is none. Runs only: any bike ride would beat it.
  static double _bestRunPace(List<Map<String, dynamic>> activities) {
    var best = 0.0;
    for (final a in activities) {
      final pace = _num(a['avgPace']);
      final isRun = '${a['type'] ?? ''}'.toLowerCase().contains('run');
      if (!isRun || _num(a['distance']) < 5000 || pace <= 0) continue;
      if (best == 0 || pace < best) best = pace;
    }
    return best;
  }

  /// Whether any workout beat every earlier one of its kind that went about as
  /// far. A quick kilometre after a slow ten is not a personal best.
  static bool _hasPersonalBest(List<Map<String, dynamic>> activities) {
    final earlier = <String, List<({double metres, double pace})>>{};
    final inOrder = [
      for (final a in activities)
        if (DateTime.tryParse('${a['createdAt'] ?? ''}') case final at?)
          (at: at, activity: a),
    ]..sort((a, b) => a.at.compareTo(b.at));

    for (final (at: _, :activity) in inOrder) {
      final metres = _num(activity['distance']);
      final pace = _num(activity['avgPace']);
      if (metres < 1000 || pace <= 0) continue;
      final before = earlier.putIfAbsent(
          '${activity['type'] ?? ''}'.trim().toLowerCase(), () => []);

      // The longest earlier distance this one covers. GPS never measures the
      // same route twice alike, so within 2% is the same distance.
      final distance = before
          .where((b) => b.metres <= metres * 1.02)
          .fold(0.0, (most, b) => b.metres > most ? b.metres : most);
      if (distance > 0 &&
          before.where((b) => b.metres >= distance).every((b) => pace < b.pace)) {
        return true;
      }
      before.add((metres: metres, pace: pace));
    }
    return false;
  }
}
