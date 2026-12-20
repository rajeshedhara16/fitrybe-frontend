import '../models/activity_kinds.dart';
import 'sleep_nights.dart';
import 'goal_progress.dart';
import 'units.dart';
import 'when_format.dart';

/// What an insight is about. The screen picks an icon and colour from it.
enum InsightKind {
  personalBest,
  goalReached,
  streak,
  quiet,
  workoutsUp,
  goalPace,
  stepsUp,
  volumeUp,
  steadyRoutine,
  lighterWeek,
  stepsDown,
  sleepLess,
  sleepMore,
  sleepShort,
  restingDown,
  restingUp,
  morning,
  afternoon,
  evening,
  night,
  weekSummary,
}

/// One observation about the athlete's training, worded for the screen.
///
/// [body] marks the figures to emphasise with `**double asterisks**`, so the
/// sentence and its emphasis are written in one place.
class Insight {
  final InsightKind kind;
  final String title;
  final String body;

  /// Higher shows first. Only the strongest few are shown.
  final int priority;

  const Insight({
    required this.kind,
    required this.title,
    required this.body,
    required this.priority,
  });

  /// The body without emphasis markers.
  String get plainBody => body.replaceAll('**', '');

  @override
  String toString() => '$title: $plainBody';
}

/// Turns workouts, daily steps and goals into a few plain observations, the
/// way a health app's summary reads: "You averaged 8,240 steps a day, 18% more
/// than the week before."
///
/// No AI and nothing guessed: every insight is a comparison of numbers the
/// app already holds, and one is only made when the difference is big enough
/// to mean something. Weeks here are rolling seven-day windows, so a Monday
/// morning never compares an empty "this week" with a full last one.
class ActivityInsights {
  const ActivityInsights._();

  /// How many insights the screen shows at most.
  static const maxShown = 4;

  /// A change smaller than this, either way, is noise rather than a trend.
  static const _meaningfulChange = 0.10;

  /// Days of step data each week needs before two weeks are compared.
  static const _minStepDays = 4;

  /// [activities] are the server's activity rows (createdAt, type, distance in
  /// metres, duration in seconds). [dailySteps] maps local midnight to that
  /// day's steps; days without data are simply absent. [records] are the
  /// server's all-time bests per type, and [goals] the athlete's goals.
  static List<Insight> build({
    required List<dynamic> activities,
    Map<DateTime, int> dailySteps = const {},
    Map<DateTime, SleepNight> nightlySleep = const {},
    Map<DateTime, double> restingHeartRate = const {},
    List<dynamic> records = const [],
    List<dynamic> goals = const [],
    DateTime? now,
  }) {
    final clock = now ?? DateTime.now();
    final today = DateTime(clock.year, clock.month, clock.day);
    final workouts = _parse(activities);

    final found = <Insight>[
      ?_personalBest(workouts, records, today),
      ?_goal(goals, activities, clock, today),
      ?_streak(workouts, clock, today),
      ?_quiet(workouts, today),
      ?_workoutCount(workouts, today),
      ?_steps(dailySteps, today),
      ?_sleep(nightlySleep, today),
      ?_restingHeart(restingHeartRate, today),
      ?_volume(workouts, today),
      ?_rhythm(workouts, today),
    ];

    // Nothing stood out, but the athlete did train: say what the week was,
    // rather than leave the section empty.
    if (found.isEmpty) {
      final summary = _weekSummary(workouts, today);
      if (summary != null) found.add(summary);
    }

    found.sort((a, b) => b.priority.compareTo(a.priority));
    return found.take(maxShown).toList();
  }

  // ── Workouts ──────────────────────────────────────────────────────────────

  static List<_Workout> _parse(List<dynamic> activities) {
    final out = <_Workout>[];
    for (final raw in activities) {
      if (raw is! Map) continue;
      final at = DateTime.tryParse('${raw['createdAt'] ?? ''}')?.toLocal();
      if (at == null) continue;
      out.add(_Workout(
        at: at,
        type: '${raw['type'] ?? ''}'.trim(),
        metres: ((raw['distance'] as num?) ?? 0).toDouble(),
        seconds: ((raw['duration'] as num?) ?? 0).toInt(),
      ));
    }
    out.sort((a, b) => b.at.compareTo(a.at)); // newest first
    return out;
  }

  /// Local midnight [days] before [today]. Built from calendar fields rather
  /// than subtracting hours, so a clock change cannot shift a day boundary.
  static DateTime _daysBefore(DateTime today, int days) =>
      DateTime(today.year, today.month, today.day - days);

  /// The last seven days including today, and the seven before them.
  static ({List<_Workout> recent, List<_Workout> previous}) _weeks(
      List<_Workout> workouts, DateTime today) {
    final recentStart = _daysBefore(today, 6);
    final previousStart = _daysBefore(today, 13);
    return (
      recent: workouts.where((w) => !w.at.isBefore(recentStart)).toList(),
      previous: workouts
          .where((w) => !w.at.isBefore(previousStart) && w.at.isBefore(recentStart))
          .toList(),
    );
  }

  static Insight? _workoutCount(List<_Workout> workouts, DateTime today) {
    final weeks = _weeks(workouts, today);
    final now = weeks.recent.length;
    final before = weeks.previous.length;
    if (now == 0) return null; // the quiet insight covers this

    if (now > before && now >= 2) {
      return Insight(
        kind: InsightKind.workoutsUp,
        title: 'Building consistency',
        body: '**${_count(now, 'workout')}** in the last 7 days, '
            '${before == 0 ? 'up from **none**' : 'up from **$before**'} '
            'the week before.',
        priority: 80,
      );
    }
    if (now == before && now >= 3) {
      return Insight(
        kind: InsightKind.steadyRoutine,
        title: 'Steady routine',
        body: '**${_count(now, 'workout')}** in each of the last two weeks. '
            'Consistency is what builds fitness.',
        priority: 60,
      );
    }
    if (now < before && before >= 2) {
      return Insight(
        kind: InsightKind.lighterWeek,
        title: 'A lighter week',
        body: '**${_count(now, 'workout')}** in the last 7 days, '
            'down from **$before** the week before.',
        priority: 55,
      );
    }
    return null;
  }

  /// More ground covered, or more time spent, than the week before. Distance
  /// when both weeks have some; time otherwise, which is what a yoga or gym
  /// week is measured in.
  static Insight? _volume(List<_Workout> workouts, DateTime today) {
    final weeks = _weeks(workouts, today);
    double km(List<_Workout> ws) => ws.fold(0.0, (t, w) => t + w.metres) / 1000;
    int secs(List<_Workout> ws) => ws.fold(0, (t, w) => t + w.seconds);

    final kmNow = km(weeks.recent), kmBefore = km(weeks.previous);
    if (kmNow >= 1 && kmBefore >= 1) {
      final change = (kmNow - kmBefore) / kmBefore;
      if (change < _meaningfulChange) return null;
      return Insight(
        kind: InsightKind.volumeUp,
        title: 'Covering more ground',
        body: '**${Units.distanceKm(kmNow, decimals: 1)}** in the last 7 days, '
            '${_moreThan(change)} the week before.',
        priority: 65,
      );
    }

    final secsNow = secs(weeks.recent), secsBefore = secs(weeks.previous);
    if (secsNow >= 30 * 60 && secsBefore >= 30 * 60) {
      final change = (secsNow - secsBefore) / secsBefore;
      if (change < _meaningfulChange) return null;
      return Insight(
        kind: InsightKind.volumeUp,
        title: 'More time training',
        body: '**${_duration(secsNow)}** of training in the last 7 days, '
            '${_moreThan(change)} the week before.',
        priority: 65,
      );
    }
    return null;
  }

  static Insight? _streak(List<_Workout> workouts, DateTime clock, DateTime today) {
    final days = {for (final w in workouts) DateTime(w.at.year, w.at.month, w.at.day)};
    final streak = GoalProgress.currentStreak(days, now: clock);
    if (streak < 3) return null;
    final doneToday = days.contains(today);
    return Insight(
      kind: InsightKind.streak,
      title: 'On a roll',
      body: 'You\'ve worked out **$streak days in a row**.'
          '${doneToday ? '' : ' Work out today to keep it going.'}',
      priority: 90,
    );
  }

  /// A nudge after a gap, only for someone who was training recently: a new
  /// account, or someone gone for months, gets nothing rather than a nag.
  static Insight? _quiet(List<_Workout> workouts, DateTime today) {
    if (workouts.isEmpty) return null;
    final last = workouts.first.at;
    final lastDay = DateTime(last.year, last.month, last.day);
    final gap = _daysBetween(lastDay, today);
    if (gap < 5 || gap > 60) return null;
    return Insight(
      kind: InsightKind.quiet,
      title: 'Time to get moving',
      body: 'It\'s been **$gap days** since your last workout. '
          'Even a short walk keeps the habit going.',
      priority: 85,
    );
  }

  /// A workout in the last seven days that beat everything before it of the
  /// same kind: the longest distance for a run or ride, the longest time for
  /// anything else. A tie is not a new best, and nor is a first ever session.
  static Insight? _personalBest(
      List<_Workout> workouts, List<dynamic> records, DateTime today) {
    final since = _daysBefore(today, 6);
    for (final w in workouts) {
      if (w.at.isBefore(since)) break; // newest first: the rest are older
      if (w.type.isEmpty) continue;

      final record = records.whereType<Map>().where(
          (r) => '${r['type'] ?? ''}'.trim().toLowerCase() == w.type.toLowerCase());
      if (record.isEmpty) continue;
      final sessions = ((record.first['sessions'] as num?) ?? 0).toInt();
      if (sessions < 2) continue;

      final byDistance = ActivityKinds.tracksDistance(w.type) && w.metres > 0;
      final value = byDistance ? w.metres / 1000 : w.seconds.toDouble();
      if (value <= 0) continue;
      final best = byDistance
          ? ((record.first['longestDistanceKm'] as num?) ?? 0).toDouble()
          : ((record.first['longestDurationSecs'] as num?) ?? 0).toDouble();
      // The server rounds kilometres to two places.
      final matchesBest = byDistance ? value >= best - 0.005 : value >= best - 1;
      if (!matchesBest) continue;

      final beatsEveryOther = workouts.every((other) =>
          identical(other, w) ||
          other.type.toLowerCase() != w.type.toLowerCase() ||
          (byDistance ? other.metres / 1000 : other.seconds.toDouble()) < value);
      if (!beatsEveryOther) continue;

      final figure = byDistance
          ? Units.distanceKm(value, decimals: 1)
          : _duration(w.seconds);
      return Insight(
        kind: InsightKind.personalBest,
        title: 'New personal best',
        body: 'Your longest ${w.type.toLowerCase()} session yet: **$figure** '
            '${_whenSaid(w.at, today)}.',
        priority: 100,
      );
    }
    return null;
  }

  /// When most recent workouts happen, once there are enough to say.
  static Insight? _rhythm(List<_Workout> workouts, DateTime today) {
    final since = _daysBefore(today, 29);
    final recent = workouts.where((w) => !w.at.isBefore(since)).take(10).toList();
    if (recent.length < 6) return null;

    final counts = <InsightKind, int>{};
    for (final w in recent) {
      final h = w.at.hour;
      final part = h >= 5 && h < 12
          ? InsightKind.morning
          : h >= 12 && h < 17
              ? InsightKind.afternoon
              : h >= 17 && h < 22
                  ? InsightKind.evening
                  : InsightKind.night;
      counts[part] = (counts[part] ?? 0) + 1;
    }
    final top = counts.entries.reduce((a, b) => a.value >= b.value ? a : b);
    if (top.value / recent.length < 0.6) return null;

    final (title, timeOfDay) = switch (top.key) {
      InsightKind.morning => ('Morning athlete', 'in the morning'),
      InsightKind.afternoon => ('Afternoon athlete', 'in the afternoon'),
      InsightKind.evening => ('Evening athlete', 'in the evening'),
      _ => ('Night owl', 'late at night'),
    };
    return Insight(
      kind: top.key,
      title: title,
      body: '**${top.value} of your last ${recent.length}** workouts '
          'started $timeOfDay.',
      priority: 30,
    );
  }

  static Insight? _weekSummary(List<_Workout> workouts, DateTime today) {
    final recent = _weeks(workouts, today).recent;
    if (recent.isEmpty) return null;
    final km = recent.fold(0.0, (t, w) => t + w.metres) / 1000;
    final secs = recent.fold(0, (t, w) => t + w.seconds);
    final second = km >= 0.1
        ? '**${Units.distanceKm(km, decimals: 1)}**'
        : '**${_duration(secs)}** of training';
    return Insight(
      kind: InsightKind.weekSummary,
      title: 'Your week',
      body: '**${_count(recent.length, 'workout')}** and $second '
          'in the last 7 days.',
      priority: 10,
    );
  }

  // ── Steps ─────────────────────────────────────────────────────────────────

  /// Average daily steps over the last seven complete days against the seven
  /// before. Today is left out: half a day's steps would always read as a
  /// drop. Days without data are left out of the average rather than counted
  /// as zero, so a day the phone sat in a drawer does not drag it down.
  static Insight? _steps(Map<DateTime, int> dailySteps, DateTime today) {
    if (dailySteps.isEmpty) return null;
    final byDay = {
      for (final e in dailySteps.entries)
        DateTime(e.key.year, e.key.month, e.key.day): e.value,
    };

    ({int days, double average}) window(int from, int to) {
      var days = 0, total = 0;
      for (var i = from; i <= to; i++) {
        final steps = byDay[_daysBefore(today, i)] ?? 0;
        if (steps > 0) {
          days++;
          total += steps;
        }
      }
      return (days: days, average: days == 0 ? 0 : total / days);
    }

    final recent = window(1, 7);
    final previous = window(8, 14);
    if (recent.days < _minStepDays || previous.days < _minStepDays) return null;
    if (previous.average < 1000) return null;

    final change = (recent.average - previous.average) / previous.average;
    if (change.abs() < _meaningfulChange) return null;
    final average = _thousands(recent.average.round());

    if (change > 0) {
      return Insight(
        kind: InsightKind.stepsUp,
        title: 'You\'re moving more',
        body: 'You averaged **$average steps** a day over the past week, '
            '${_moreThan(change)} the week before.',
        priority: 70,
      );
    }
    return Insight(
      kind: InsightKind.stepsDown,
      title: 'A quieter week on foot',
      body: 'You averaged **$average steps** a day over the past week, '
          '**${_percent(-change)} fewer** than the week before.',
      priority: 50,
    );
  }

  // ── Sleep ─────────────────────────────────────────────────────────────────

  /// Average sleep over the last seven nights (ending this morning) against
  /// the seven before. A change under 20 minutes is ordinary night-to-night
  /// variation, not a trend. With nothing to compare, a week averaging under
  /// six hours is still worth a word.
  ///
  /// Only like is compared with like. Time in bed (an iPhone without a watch)
  /// runs half an hour to an hour longer than time asleep, so a week with the
  /// watch on against a week without it would show a change that never
  /// happened. The week's usual kind of record is used, and the week before
  /// is compared only if it has enough nights of that same kind.
  static Insight? _sleep(Map<DateTime, SleepNight> nights, DateTime today) {
    if (nights.isEmpty) return null;
    final byDay = {
      for (final e in nights.entries)
        DateTime(e.key.year, e.key.month, e.key.day): e.value,
    };
    List<SleepNight> window(int from, int to) => [
          for (var i = from; i <= to; i++) ?byDay[_daysBefore(today, i)],
        ];

    final thisWeek = window(0, 6);
    if (thisWeek.isEmpty) return null;
    // The kind most nights this week were recorded as; on a tie, the better
    // evidence (actual sleep over time in bed).
    final counts = <SleepKind, int>{};
    for (final n in thisWeek) {
      counts[n.kind] = (counts[n.kind] ?? 0) + 1;
    }
    final kind = SleepKind.values.reduce(
        (best, k) => (counts[k] ?? 0) > (counts[best] ?? 0) ? k : best);

    double? averageOf(List<SleepNight> week) {
      final same = [for (final n in week) if (n.kind == kind) n.minutes];
      if (same.length < 4) return null;
      return same.reduce((a, b) => a + b) / same.length;
    }

    final recent = averageOf(thisWeek);
    if (recent == null) return null;
    final previous = averageOf(window(7, 13));
    final average = _duration((recent * 60).round());
    // Say what was measured: time asleep, or only time in bed.
    final measured = kind == SleepKind.asleep
        ? '**$average** of sleep a night'
        : '**$average** in bed a night';

    if (previous != null) {
      final diff = recent - previous;
      if (diff <= -20) {
        return Insight(
          kind: InsightKind.sleepLess,
          title: 'Recovery opportunity',
          body: 'You\'ve averaged $measured this past week, '
              '**${_duration((-diff * 60).round())} less** than the week before.',
          priority: 72,
        );
      }
      if (diff >= 20) {
        return Insight(
          kind: InsightKind.sleepMore,
          title: kind == SleepKind.asleep ? 'Sleeping more' : 'More time in bed',
          body: 'You\'ve averaged $measured this past week, '
              '**${_duration((diff * 60).round())} more** than the week before.',
          priority: 52,
        );
      }
    }
    // Under six hours in bed is short sleep too: sleep is never longer than
    // the time in bed around it.
    if (recent < 6 * 60) {
      return Insight(
        kind: InsightKind.sleepShort,
        title: 'Short on sleep',
        body: 'You\'ve averaged $measured this past week. '
            'Most adults do best with 7 hours of sleep or more.',
        priority: 68,
      );
    }
    return null;
  }

  // ── Resting heart rate ────────────────────────────────────────────────────

  /// Average resting heart rate over the last two weeks against the two
  /// before. Two weeks, not one, because it moves slowly and a single rough
  /// night can lift a day's figure. Under 2 bpm either way is noise.
  static Insight? _restingHeart(Map<DateTime, double> days, DateTime today) {
    if (days.isEmpty) return null;
    final recent = _average(days, today, 0, 13, minDays: 6);
    final previous = _average(days, today, 14, 27, minDays: 6);
    if (recent == null || previous == null) return null;

    final diff = (recent - previous).round();
    if (diff.abs() < 2) return null;
    final bpm = recent.round();

    if (diff < 0) {
      return Insight(
        kind: InsightKind.restingDown,
        title: 'Heart rate trend',
        body: 'Your resting heart rate averaged **$bpm bpm** over the past '
            '2 weeks, **${-diff} bpm lower** than the 2 weeks before.',
        priority: 66,
      );
    }
    return Insight(
      kind: InsightKind.restingUp,
      title: 'Resting heart rate up',
      body: 'Your resting heart rate averaged **$bpm bpm** over the past '
          '2 weeks, **$diff bpm higher** than the 2 weeks before. It often '
          'rises with hard training, short sleep or stress.',
      priority: 64,
    );
  }

  /// The average of [byDay] over the days [from] to [to] before [today]
  /// (0 is today), or null when fewer than [minDays] of them have data.
  static double? _average(
      Map<DateTime, num> byDay, DateTime today, int from, int to,
      {required int minDays}) {
    final normalised = {
      for (final e in byDay.entries)
        DateTime(e.key.year, e.key.month, e.key.day): e.value,
    };
    var days = 0;
    num total = 0;
    for (var i = from; i <= to; i++) {
      final value = normalised[_daysBefore(today, i)];
      if (value == null || value <= 0) continue;
      days++;
      total += value;
    }
    return days < minDays ? null : total / days;
  }

  // ── Goals ─────────────────────────────────────────────────────────────────

  /// The one goal most worth mentioning: one just reached, otherwise the
  /// unfinished one closest to done. Daily goals are left to the goal cards,
  /// since a sentence about today changes every hour.
  static Insight? _goal(
      List<dynamic> goals, List<dynamic> activities, DateTime clock, DateTime today) {
    Insight? reached;
    Insight? closest;
    var closestShare = -1.0;

    for (final raw in goals) {
      if (raw is! Map) continue;
      final goal = Map<String, dynamic>.from(raw);
      final frequency =
          '${goal['frequency'] ?? goal['period'] ?? 'Weekly'}'.toLowerCase();
      if (frequency != 'weekly' && frequency != 'monthly') continue;
      final target = GoalProgress.targetOf(goal);
      if (target == null) continue;

      final achieved = GoalProgress.achievedInPeriod(goal, activities, now: clock);
      final start = GoalProgress.periodStart(goal, now: clock);
      final end = frequency == 'monthly'
          ? DateTime(start.year, start.month + 1, 1)
          : DateTime(start.year, start.month, start.day + 7);
      final daysLeft = _daysBetween(today, end); // today counts as one
      final name = '$frequency ${_goalSubject(goal)} goal';
      final metric = '${goal['metric'] ?? 'Distance'}';

      if (achieved >= target) {
        final spare = daysLeft - 1;
        reached ??= Insight(
          kind: InsightKind.goalReached,
          title: 'Goal reached',
          body: 'You hit your **$name** of **${_goalAmount(metric, target)}**'
              '${spare > 0 ? ' with **${_count(spare, 'day')}** to spare' : ''}.',
          priority: 95,
        );
        continue;
      }

      final share = achieved / target;
      if (share <= closestShare) continue;
      closestShare = share;
      final left = target - achieved;
      closest = Insight(
        kind: InsightKind.goalPace,
        title: share >= 0.6 ? 'Goal in reach' : 'Keep it going',
        body: '**${_goalAmount(metric, left, remaining: true)}** to go on your '
            '**$name**, '
            '${daysLeft <= 1 ? 'and today is the last day.' : 'with **${_count(daysLeft, 'day')}** left.'}',
        priority: share >= 0.6 ? 75 : 58,
      );
    }
    return reached ?? closest;
  }

  static String _goalSubject(Map<String, dynamic> goal) {
    final activity = '${goal['activity'] ?? ''}'.trim();
    if (activity.isNotEmpty) return activity.toLowerCase();
    return switch ('${goal['metric'] ?? ''}') {
      'Distance' => 'distance',
      'Duration' => 'training time',
      'Calories' => 'calorie',
      _ => 'workout',
    };
  }

  /// A goal amount in its own unit. Distance is held in kilometres and shown
  /// in the athlete's unit; duration in minutes.
  static String _goalAmount(String metric, double value, {bool remaining = false}) {
    switch (metric) {
      case 'Distance':
        return Units.distanceKm(value, decimals: 1);
      case 'Duration':
        return _duration((value * 60).ceil());
      case 'Calories':
        return '${_thousands(value.ceil())} kcal';
      default:
        final n = value.ceil();
        return remaining ? _count(n, 'more workout') : _count(n, 'workout');
    }
  }

  // ── Wording ───────────────────────────────────────────────────────────────

  static int _daysBetween(DateTime from, DateTime to) =>
      DateTime.utc(to.year, to.month, to.day)
          .difference(DateTime.utc(from.year, from.month, from.day))
          .inDays;

  static String _whenSaid(DateTime at, DateTime today) {
    final gap = _daysBetween(DateTime(at.year, at.month, at.day), today);
    if (gap <= 0) return 'today';
    if (gap == 1) return 'yesterday';
    return 'on ${_weekdayNames[at.weekday - 1]}';
  }

  static const _weekdayNames = [
    'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday',
  ];

  static String _count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

  static String _percent(double fraction) => '${(fraction * 100).round()}%';

  /// How much bigger, worded the way a person would say it: "18% more than",
  /// but "more than double" rather than "140% more", and "over 5 times"
  /// rather than "455% more". Followed by "the week before".
  static String _moreThan(double change) {
    final ratio = 1 + change;
    if (ratio < 2) return '**${_percent(change)} more** than';
    if (ratio < 3) return '**more than double**';
    return 'over **${ratio.floor()} times**';
  }

  static String _duration(int seconds) {
    if (seconds < 60) return '$seconds s';
    return WhenFormat.duration(Duration(seconds: seconds));
  }

  static String _thousands(int n) {
    final digits = n.abs().toString();
    final out = StringBuffer(n < 0 ? '-' : '');
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
      out.write(digits[i]);
    }
    return out.toString();
  }
}

class _Workout {
  final DateTime at;
  final String type;
  final double metres;
  final int seconds;
  const _Workout({
    required this.at,
    required this.type,
    required this.metres,
    required this.seconds,
  });
}
