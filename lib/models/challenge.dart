import 'package:flutter/material.dart';

import '../services/units.dart';
import '../services/when_format.dart';

/// What a challenge counts, and so what its numbers are measured in: metres,
/// seconds, workouts, or days in a row.
enum ChallengeMetric {
  distance('DISTANCE', 'Distance', Icons.route_rounded),
  activeTime('ACTIVE_TIME', 'Active time', Icons.timer_outlined),
  workouts('WORKOUTS', 'Workouts', Icons.fitness_center_rounded),
  streak('STREAK', 'Streak', Icons.local_fire_department_rounded);

  const ChallengeMetric(this.apiName, this.label, this.icon);

  /// What the server calls it.
  final String apiName;
  final String label;
  final IconData icon;

  static ChallengeMetric? fromApi(Object? raw) {
    for (final metric in values) {
      if (metric.apiName == '$raw') return metric;
    }
    return null;
  }
}

enum ChallengeStatus { upcoming, active, ended }

/// A kind of workout a challenge can be limited to.
///
/// The server decides which workouts belong to each (a watch files a swim as
/// "Open Water Swimming", the recorder as "Swimming"; both count). The names
/// have to match its ACTIVITY_FAMILIES, which
/// test/challenge_contract_test.dart checks.
typedef ChallengeActivity = ({String name, IconData icon, bool hasDistance});

const List<ChallengeActivity> challengeActivities = [
  (name: 'Running', icon: Icons.directions_run_rounded, hasDistance: true),
  (name: 'Walking', icon: Icons.directions_walk_rounded, hasDistance: true),
  (name: 'Cycling', icon: Icons.directions_bike_rounded, hasDistance: true),
  (name: 'Hiking', icon: Icons.hiking_rounded, hasDistance: true),
  (name: 'Swimming', icon: Icons.pool_rounded, hasDistance: true),
  (name: 'Gym Workout', icon: Icons.fitness_center_rounded, hasDistance: false),
  (name: 'Yoga', icon: Icons.self_improvement_rounded, hasDistance: false),
  (name: 'Rowing & Paddling', icon: Icons.rowing_rounded, hasDistance: true),
  (name: 'Skating', icon: Icons.roller_skating_rounded, hasDistance: true),
  (name: 'Snow Sports', icon: Icons.downhill_skiing_rounded, hasDistance: true),
  (name: 'Football/Soccer', icon: Icons.sports_soccer_rounded, hasDistance: true),
  (name: 'Basketball', icon: Icons.sports_basketball_rounded, hasDistance: true),
  (name: 'Volleyball', icon: Icons.sports_volleyball_rounded, hasDistance: false),
  (name: 'Tennis', icon: Icons.sports_tennis_rounded, hasDistance: true),
  (name: 'Badminton', icon: Icons.sports_tennis_rounded, hasDistance: false),
  (name: 'Cricket', icon: Icons.sports_cricket_rounded, hasDistance: true),
  (name: 'Rugby', icon: Icons.sports_rugby_rounded, hasDistance: true),
  (name: 'Boxing', icon: Icons.sports_mma_rounded, hasDistance: false),
  (name: 'Martial Arts', icon: Icons.sports_martial_arts_rounded, hasDistance: false),
  (name: 'Rock Climbing', icon: Icons.filter_hdr_rounded, hasDistance: false),
  (name: 'Golf', icon: Icons.sports_golf_rounded, hasDistance: true),
];

/// How the signed-in athlete is doing in a challenge they joined.
class ChallengeEntry {
  const ChallengeEntry({
    required this.value,
    required this.dayOffsets,
    this.completedAt,
    this.currentStreak = 0,
    this.activeToday = false,
    this.rank,
    this.startsAt,
    this.endsAt,
  });

  /// In the challenge's own unit. For a streak, the best run of days.
  final int value;
  final DateTime? completedAt;

  /// Streaks only: the run of days still going, and whether today is in it.
  final int currentStreak;
  final bool activeToday;

  /// Null until there is something to rank.
  final int? rank;

  /// When this athlete's first day begins and last one ends.
  final DateTime? startsAt;
  final DateTime? endsAt;

  /// The timezone the server is judging their days by, one entry per midnight.
  final List<int> dayOffsets;

  bool get isCompleted => completedAt != null;

  static ChallengeEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return ChallengeEntry(
      value: (raw['value'] as num?)?.toInt() ?? 0,
      completedAt: DateTime.tryParse('${raw['completedAt'] ?? ''}')?.toLocal(),
      currentStreak: (raw['currentStreak'] as num?)?.toInt() ?? 0,
      activeToday: raw['activeToday'] == true,
      rank: (raw['rank'] as num?)?.toInt(),
      startsAt: DateTime.tryParse('${raw['startsAt'] ?? ''}')?.toLocal(),
      endsAt: DateTime.tryParse('${raw['endsAt'] ?? ''}')?.toLocal(),
      dayOffsets: [
        for (final o in (raw['dayOffsets'] as List? ?? const []))
          if (o is num) o.toInt(),
      ],
    );
  }
}

/// Something to reach between two dates, on your own effort, next to others.
///
/// Every sentence about a challenge is written here rather than in the screens,
/// so the card, the detail screen and the home slide can never disagree.
class Challenge {
  const Challenge({
    required this.id,
    required this.title,
    required this.metric,
    required this.target,
    required this.startsOn,
    required this.endsOn,
    this.description,
    this.activityType,
    this.isOfficial = false,
    this.trybeId,
    this.trybeName,
    this.participantCount = 0,
    this.canManage = false,
    this.canJoin = false,
    this.isFinal = false,
    this.entry,
  });

  final String id;
  final String title;
  final String? description;
  final ChallengeMetric metric;

  /// Null counts every activity.
  final String? activityType;

  /// Metres, seconds, workouts or days.
  final int target;

  /// First and last day, both included. Plain calendar days: midnight UTC,
  /// with no time of day or timezone meant by it.
  final DateTime startsOn;
  final DateTime endsOn;

  final bool isOfficial;
  final String? trybeId;
  final String? trybeName;
  final int participantCount;
  final bool canManage;
  final bool canJoin;

  /// Results stay open for a couple of days after the end, for watches that
  /// sync late. Once this is true they never change.
  final bool isFinal;

  /// Null when the athlete has not joined.
  final ChallengeEntry? entry;

  bool get isJoined => entry != null;
  bool get isCompleted => entry?.isCompleted ?? false;

  /// Null for a kind of challenge this version of the app has never heard of,
  /// which is left out rather than shown wrongly.
  static Challenge? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final metric = ChallengeMetric.fromApi(raw['metric']);
    final startsOn = DateTime.tryParse('${raw['startsOn']}T00:00:00Z');
    final endsOn = DateTime.tryParse('${raw['endsOn']}T00:00:00Z');
    final target = (raw['target'] as num?)?.toInt() ?? 0;
    if (metric == null || startsOn == null || endsOn == null || target <= 0) {
      return null;
    }
    final description = '${raw['description'] ?? ''}'.trim();
    final trybe = raw['trybe'];
    return Challenge(
      id: '${raw['id']}',
      title: '${raw['title'] ?? 'Challenge'}',
      description: description.isEmpty ? null : description,
      metric: metric,
      activityType: raw['activityType'] as String?,
      target: target,
      startsOn: startsOn,
      endsOn: endsOn,
      isOfficial: raw['isOfficial'] == true,
      trybeId: trybe is Map ? '${trybe['id']}' : null,
      trybeName: trybe is Map ? '${trybe['name']}' : null,
      participantCount: (raw['participantCount'] as num?)?.toInt() ?? 0,
      canManage: raw['canManage'] == true,
      canJoin: raw['canJoin'] == true,
      isFinal: raw['isFinal'] == true,
      entry: ChallengeEntry.fromJson(raw['me']),
    );
  }

  IconData get icon {
    for (final a in challengeActivities) {
      if (a.name == activityType) return a.icon;
    }
    return metric.icon;
  }

  // ── When ──────────────────────────────────────────────────────────────────

  int get totalDays => endsOn.difference(startsOn).inDays + 1;

  DateTime get _startsAt =>
      entry?.startsAt ?? DateTime(startsOn.year, startsOn.month, startsOn.day);
  DateTime get _endsAt =>
      entry?.endsAt ?? DateTime(endsOn.year, endsOn.month, endsOn.day + 1);

  ChallengeStatus statusAt([DateTime? now]) {
    final at = now ?? DateTime.now();
    if (at.isBefore(_startsAt)) return ChallengeStatus.upcoming;
    if (at.isBefore(_endsAt)) return ChallengeStatus.active;
    return ChallengeStatus.ended;
  }

  /// Days from today to the end, today and the last day both included.
  int daysLeft([DateTime? now]) {
    final at = now ?? DateTime.now();
    final today = DateTime.utc(at.year, at.month, at.day);
    return (endsOn.difference(today).inDays + 1).clamp(0, totalDays);
  }

  /// "Starts tomorrow", "12 days left", "Ends today", "Ended Sun 31 Jan".
  String whenText([DateTime? now]) {
    final at = now ?? DateTime.now();
    switch (statusAt(at)) {
      case ChallengeStatus.upcoming:
        final day = _dayNear(startsOn, at);
        return 'Starts ${day == 'Today' || day == 'Tomorrow' ? day.toLowerCase() : day}';
      case ChallengeStatus.active:
        final left = daysLeft(at);
        return left <= 1 ? 'Ends today' : '$left days left';
      case ChallengeStatus.ended:
        final day = _dayNear(endsOn, at);
        return 'Ended ${day == 'Today' || day == 'Yesterday' ? day.toLowerCase() : day}';
    }
  }

  /// "1 Jan – 31 Jan", with years when they are not this one, unless both days
  /// are close enough that the year goes without saying.
  String datesText([DateTime? now]) {
    final at = now ?? DateTime.now();
    final year = _isNear(startsOn, at) && _isNear(endsOn, at) ? null : at.year;
    String one(DateTime d, {required bool withYear}) =>
        '${d.day} ${WhenFormat.month(d)}${withYear ? ' ${d.year}' : ''}';
    if (startsOn == endsOn) {
      return one(startsOn, withYear: year != null && startsOn.year != year);
    }
    final withYear =
        year != null && (startsOn.year != year || endsOn.year != year);
    return '${one(startsOn, withYear: withYear && startsOn.year != endsOn.year)}'
        ' – ${one(endsOn, withYear: withYear)}';
  }

  /// The day in words. Around New Year the year would only take up room, so it
  /// is left off a day less than half a year away.
  static String _dayNear(DateTime date, DateTime now) {
    final day = _asLocalDay(date);
    final text = WhenFormat.day(day, now: now);
    return _isNear(date, now)
        ? text.replaceFirst(RegExp(r' \d{4}$'), '')
        : text;
  }

  static bool _isNear(DateTime date, DateTime now) =>
      _asLocalDay(date).difference(now).inDays.abs() < 180;

  static DateTime _asLocalDay(DateTime d) => DateTime(d.year, d.month, d.day);

  // ── How much ──────────────────────────────────────────────────────────────

  /// What there is to show progress with: for a streak still being built, the
  /// run that is going; otherwise the total, or best run, so far.
  int shownValue([DateTime? now]) {
    final mine = entry;
    if (mine == null) return 0;
    if (metric == ChallengeMetric.streak && !mine.isCompleted &&
        statusAt(now) != ChallengeStatus.ended) {
      return mine.currentStreak;
    }
    return mine.value;
  }

  bool get isOver => statusAt() == ChallengeStatus.ended;

  /// 0 to 1.
  double progress([DateTime? now]) =>
      isCompleted ? 1 : (shownValue(now) / target).clamp(0.0, 1.0).toDouble();

  static String _trim(double value) {
    final text = value.toStringAsFixed(1);
    return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
  }

  static String _grouped(int n) {
    final digits = '$n';
    final out = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
      out.write(digits[i]);
    }
    return '$out';
  }

  /// A figure without its unit.
  ///
  /// Rounded down until the target is met, so 49.97 of 50 km never reads as
  /// "50" while the challenge says it is unfinished.
  String number(num value, {bool roundDown = false}) {
    switch (metric) {
      case ChallengeMetric.distance:
        final shown = Units.distanceFrom(value);
        // The nudge keeps 5.1 km, stored as 5100 m, from flooring to 5.0.
        return _trim(roundDown ? ((shown * 10 + 1e-6).floorToDouble() / 10) : shown);
      case ChallengeMetric.activeTime:
        return _grouped(roundDown ? value ~/ 60 : (value / 60).round());
      case ChallengeMetric.workouts:
      case ChallengeMetric.streak:
        return _grouped(value.round());
    }
  }

  /// The unit that goes after [number] for this many.
  String unitFor(num value) => switch (metric) {
        ChallengeMetric.distance => Units.distanceUnit,
        ChallengeMetric.activeTime => 'min',
        ChallengeMetric.workouts => value == 1 ? 'workout' : 'workouts',
        ChallengeMetric.streak => value == 1 ? 'day' : 'days',
      };

  /// "12.4 km", "340 min", "1 workout", "3 days".
  String amount(num value, {bool roundDown = false}) =>
      '${number(value, roundDown: roundDown)} ${unitFor(value)}';

  /// What there is to do: "Run 50 km", "12 × Yoga", "7-day streak".
  String get goalText {
    final activity = activityType;
    switch (metric) {
      case ChallengeMetric.distance:
        final verb = switch (activity) {
          'Running' => 'Run',
          'Walking' => 'Walk',
          'Cycling' => 'Cycle',
          'Hiking' => 'Hike',
          'Swimming' => 'Swim',
          _ => null,
        };
        if (verb != null) return '$verb ${amount(target)}';
        return activity == null ? '${amount(target)}, any activity' : '${amount(target)} of $activity';
      case ChallengeMetric.activeTime:
        return activity == null ? '${number(target)} active min' : '${amount(target)} of $activity';
      case ChallengeMetric.workouts:
        return activity == null ? amount(target) : '$target × $activity';
      case ChallengeMetric.streak:
        return activity == null
            ? '$target-day streak'
            : '$target-day $activity streak';
    }
  }

  /// "12.4 of 50 km".
  String progressText([DateTime? now]) =>
      '${number(shownValue(now), roundDown: !isCompleted)} of ${amount(target)}';

  // ── How it is going ───────────────────────────────────────────────────────

  /// Whether the athlete has done less than an even share for the days that
  /// are over. Today is left out of it, so nobody is behind on day one.
  bool isBehind([DateTime? now]) {
    final mine = entry;
    if (mine == null || mine.isCompleted) return false;
    if (statusAt(now) != ChallengeStatus.active) return false;
    if (metric == ChallengeMetric.streak) return false;
    final daysDone = totalDays - daysLeft(now);
    return mine.value < target * daysDone / totalDays;
  }

  /// One line on where the athlete stands and what comes next.
  String paceText([DateTime? now]) {
    final mine = entry;
    final status = statusAt(now);
    if (mine == null) {
      return switch (status) {
        ChallengeStatus.upcoming => 'Join now and be ready for day one.',
        ChallengeStatus.active => 'Workouts since ${startsOn.day} ${WhenFormat.month(startsOn)} already count.',
        ChallengeStatus.ended => 'This challenge is over.',
      };
    }
    if (mine.isCompleted) {
      return 'Completed ${_dayInSentence(mine.completedAt!, now)}.';
    }
    if (status == ChallengeStatus.upcoming) return 'You are in. It ${_lowerFirst(whenText(now))}.';
    if (status == ChallengeStatus.ended) {
      return mine.value == 0
          ? 'Nothing counted this time.'
          : 'You reached ${amount(mine.value, roundDown: true)}.';
    }
    if (metric == ChallengeMetric.streak) return _streakText(mine, daysLeft(now));

    final left = daysLeft(now);
    final remaining = target - mine.value;
    final pace = isBehind(now) ? 'Behind pace' : 'On pace';
    if (metric == ChallengeMetric.workouts) {
      final more = '$remaining more';
      if (left <= 1) return '$more today to finish.';
      return '$pace. $more in $left days.';
    }
    // Rounded up, so doing exactly what it says is always enough.
    if (left <= 1) return '${_roundedUp(remaining)} today to finish.';
    return '$pace. ${_roundedUp(remaining / left)} a day to finish.';
  }

  String _roundedUp(num value) {
    if (metric == ChallengeMetric.distance) {
      final shown = Units.distanceFrom(value);
      return '${_trim((shown * 10 - 1e-6).ceilToDouble() / 10)} ${Units.distanceUnit}';
    }
    return '${_grouped((value / 60).ceil())} min';
  }

  String _streakText(ChallengeEntry mine, int left) {
    final needed = target - mine.currentStreak;
    final daysToUse = left - (mine.activeToday ? 1 : 0);
    if (needed > daysToUse) {
      final best = mine.value > mine.currentStreak
          ? ' Your best was ${amount(mine.value)}.'
          : '';
      return 'Not enough days left for $target in a row.$best';
    }
    if (mine.currentStreak == 0) {
      return mine.value > 0
          ? 'Best so far ${amount(mine.value)}. Work out today to start again.'
          : 'Work out today to start your streak.';
    }
    if (!mine.activeToday) return 'Work out today to keep your streak going.';
    return '$needed more ${needed == 1 ? 'day' : 'days'} in a row to finish.';
  }

  static String _dayInSentence(DateTime at, DateTime? now) {
    final day = WhenFormat.day(at, now: now);
    return day == 'Today' || day == 'Yesterday' ? day.toLowerCase() : 'on $day';
  }

  static String _lowerFirst(String text) =>
      text.isEmpty ? text : text[0].toLowerCase() + text.substring(1);

  /// What the feed composer starts with when sharing a finished challenge.
  String get shareCaption {
    final rank = entry?.rank;
    final place = isFinal && rank != null && participantCount > 1
        ? ' Finished #$rank of $participantCount.'
        : '';
    return 'Challenge completed: $title 🏆\n$goalText, done.$place';
  }
}

/// One line of a leaderboard.
class ChallengeStanding {
  const ChallengeStanding({
    required this.value,
    required this.name,
    this.rank,
    this.completed = false,
    this.isMe = false,
    this.isPrivate = false,
    this.userId,
    this.avatarUrl,
  });

  final int? rank;
  final int value;
  final bool completed;
  final bool isMe;

  /// Someone who hides their workouts, or is on the other side of a block.
  /// Their place is shown, and nothing about who they are.
  final bool isPrivate;
  final String? userId;
  final String name;
  final String? avatarUrl;

  factory ChallengeStanding.fromJson(Map raw) {
    final isPrivate = raw['isPrivate'] == true;
    return ChallengeStanding(
      rank: (raw['rank'] as num?)?.toInt(),
      value: (raw['value'] as num?)?.toInt() ?? 0,
      completed: raw['completed'] == true,
      isMe: raw['isMe'] == true,
      isPrivate: isPrivate,
      userId: raw['userId'] as String?,
      name: isPrivate ? 'Private athlete' : '${raw['name'] ?? 'Athlete'}',
      avatarUrl: raw['avatarUrl'] as String?,
    );
  }
}

typedef ChallengeDetail = ({
  Challenge challenge,
  List<ChallengeStanding> standings,
});
