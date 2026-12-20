import 'package:flutter_test/flutter_test.dart';
import 'package:fitrybe/services/activity_insights.dart';
import 'package:fitrybe/services/sleep_nights.dart';

/// Sunday 20 December 2026, 6pm. The last seven days run Mon 14 – Sun 20,
/// and the seven before them Mon 7 – Sun 13.
final now = DateTime(2026, 12, 20, 18);

Map<String, dynamic> workout(DateTime at,
        {String type = 'Running', num metres = 0, num seconds = 1800}) =>
    {
      'createdAt': at.toUtc().toIso8601String(),
      'type': type,
      'distance': metres,
      'duration': seconds,
    };

DateTime day(int d, [int hour = 7]) => DateTime(2026, 12, d, hour);

List<Insight> insights({
  List<dynamic> activities = const [],
  Map<DateTime, int> steps = const {},
  Map<DateTime, SleepNight> sleep = const {},
  Map<DateTime, double> resting = const {},
  List<dynamic> records = const [],
  List<dynamic> goals = const [],
  DateTime? at,
}) =>
    ActivityInsights.build(
      activities: activities,
      dailySteps: steps,
      nightlySleep: sleep,
      restingHeartRate: resting,
      records: records,
      goals: goals,
      now: at ?? now,
    );

Insight? ofKind(List<Insight> list, InsightKind kind) {
  for (final i in list) {
    if (i.kind == kind) return i;
  }
  return null;
}

void main() {
  test('nothing logged means nothing said', () {
    expect(insights(), isEmpty);
  });

  test('emphasis markers are stripped for plain reading', () {
    const i = Insight(
        kind: InsightKind.streak, title: 't', body: 'a **3 days** b', priority: 1);
    expect(i.plainBody, 'a 3 days b');
  });

  group('workout count', () {
    test('more than the week before', () {
      final list = insights(activities: [
        workout(day(15)), workout(day(16)), workout(day(18)), workout(day(20)),
        workout(day(8)), workout(day(11)),
      ]);
      expect(ofKind(list, InsightKind.workoutsUp)!.plainBody,
          '4 workouts in the last 7 days, up from 2 the week before.');
    });

    test('after a week with none', () {
      final list = insights(activities: [workout(day(15)), workout(day(17))]);
      expect(ofKind(list, InsightKind.workoutsUp)!.plainBody,
          '2 workouts in the last 7 days, up from none the week before.');
    });

    test('the same again is a steady routine, but only from three a week', () {
      final three = [
        workout(day(14)), workout(day(16)), workout(day(19)),
        workout(day(7)), workout(day(9)), workout(day(12)),
      ];
      expect(ofKind(insights(activities: three), InsightKind.steadyRoutine), isNotNull);

      final two = [workout(day(14)), workout(day(16)), workout(day(7)), workout(day(9))];
      expect(ofKind(insights(activities: two), InsightKind.steadyRoutine), isNull);
    });

    test('fewer than the week before', () {
      final list = insights(activities: [
        workout(day(19)),
        workout(day(7)), workout(day(9)), workout(day(11)), workout(day(13)),
      ]);
      expect(ofKind(list, InsightKind.lighterWeek)!.plainBody,
          '1 workout in the last 7 days, down from 4 the week before.');
    });

    test('a workout exactly at the window edge falls in the recent week', () {
      final list = insights(activities: [
        workout(DateTime(2026, 12, 14, 0, 0, 1)),
        workout(day(16)),
      ]);
      expect(ofKind(list, InsightKind.workoutsUp)!.plainBody, startsWith('2 workouts'));
    });
  });

  group('a quiet spell', () {
    test('five or more days since the last workout gets a nudge', () {
      final list = insights(activities: [workout(day(14))]);
      expect(ofKind(list, InsightKind.quiet)!.plainBody,
          'It\'s been 6 days since your last workout. Even a short walk keeps the habit going.');
    });

    test('four days is not yet a gap', () {
      expect(ofKind(insights(activities: [workout(day(16))]), InsightKind.quiet), isNull);
    });

    test('someone gone for months is not nagged', () {
      final list = insights(activities: [workout(DateTime(2026, 9, 1))]);
      expect(ofKind(list, InsightKind.quiet), isNull);
    });
  });

  group('streak', () {
    test('three days in a row, today included', () {
      final list = insights(activities: [workout(day(18)), workout(day(19)), workout(day(20))]);
      expect(ofKind(list, InsightKind.streak)!.plainBody,
          'You\'ve worked out 3 days in a row.');
    });

    test('a streak not yet extended today says so', () {
      final list = insights(activities: [workout(day(17)), workout(day(18)), workout(day(19))]);
      expect(ofKind(list, InsightKind.streak)!.plainBody,
          'You\'ve worked out 3 days in a row. Work out today to keep it going.');
    });

    test('two days is not a streak worth mentioning', () {
      final list = insights(activities: [workout(day(19)), workout(day(20))]);
      expect(ofKind(list, InsightKind.streak), isNull);
    });
  });

  group('personal best', () {
    final runRecord = {'type': 'Running', 'sessions': 3, 'longestDistanceKm': 12.4};

    test('the longest run ever, from this week', () {
      final list = insights(
        activities: [
          workout(day(19), metres: 12400),
          workout(day(10), metres: 10000),
          workout(DateTime(2026, 11, 2), metres: 8000),
        ],
        records: [runRecord],
      );
      expect(ofKind(list, InsightKind.personalBest)!.plainBody,
          'Your longest running session yet: 12.4 km yesterday.');
    });

    test('equalling an old best is not a new one', () {
      final list = insights(
        activities: [workout(day(19), metres: 12400), workout(day(2), metres: 12400)],
        records: [runRecord],
      );
      expect(ofKind(list, InsightKind.personalBest), isNull);
    });

    test('a first ever session is not a personal best', () {
      final list = insights(
        activities: [workout(day(19), metres: 5000)],
        records: [{'type': 'Running', 'sessions': 1, 'longestDistanceKm': 5.0}],
      );
      expect(ofKind(list, InsightKind.personalBest), isNull);
    });

    test('an older best beyond the list still counts, through the records', () {
      // The server's record is 15 km from years ago; this week's 12.4 is not it.
      final list = insights(
        activities: [workout(day(19), metres: 12400)],
        records: [{'type': 'Running', 'sessions': 40, 'longestDistanceKm': 15.0}],
      );
      expect(ofKind(list, InsightKind.personalBest), isNull);
    });

    test('yoga is measured by time, said on the day of the week', () {
      final list = insights(
        activities: [
          workout(day(16), type: 'Yoga', seconds: 3900),
          workout(day(9), type: 'Yoga', seconds: 1800),
        ],
        records: [{'type': 'Yoga', 'sessions': 2, 'longestDurationSecs': 3900}],
      );
      expect(ofKind(list, InsightKind.personalBest)!.plainBody,
          'Your longest yoga session yet: 1 hr 5 min on Wednesday.');
    });

    test('a best from more than a week ago is old news', () {
      final list = insights(
        activities: [workout(day(10), metres: 12400), workout(day(2), metres: 5000)],
        records: [runRecord],
      );
      expect(ofKind(list, InsightKind.personalBest), isNull);
    });
  });

  group('steps', () {
    Map<DateTime, int> steps({required int recent, required int previous, int days = 7}) => {
          for (var i = 1; i <= days; i++) DateTime(2026, 12, 20 - i): recent,
          for (var i = 8; i < 8 + days; i++) DateTime(2026, 12, 20 - i): previous,
          // Today is half over and must not count.
          DateTime(2026, 12, 20): 120,
        };

    test('moving more than the week before', () {
      final list = insights(steps: steps(recent: 7200, previous: 6000));
      expect(ofKind(list, InsightKind.stepsUp)!.plainBody,
          'You averaged 7,200 steps a day over the past week, 20% more than the week before.');
    });

    test('moving less', () {
      final list = insights(steps: steps(recent: 5280, previous: 6000));
      expect(ofKind(list, InsightKind.stepsDown)!.plainBody,
          'You averaged 5,280 steps a day over the past week, 12% fewer than the week before.');
    });

    test('a small change is not a trend', () {
      final list = insights(steps: steps(recent: 6300, previous: 6000));
      expect(ofKind(list, InsightKind.stepsUp), isNull);
      expect(ofKind(list, InsightKind.stepsDown), isNull);
    });

    test('too few days of data to compare says nothing', () {
      expect(insights(steps: steps(recent: 9000, previous: 6000, days: 3)), isEmpty);
    });

    test('days with no data are left out, not counted as zero', () {
      final data = steps(recent: 7200, previous: 6000)
        ..remove(DateTime(2026, 12, 19))
        ..remove(DateTime(2026, 12, 18));
      expect(ofKind(insights(steps: data), InsightKind.stepsUp)!.plainBody,
          contains('7,200 steps'));
    });
  });

  group('sleep', () {
    // Nights keyed by the morning they ended; the last seven end today.
    Map<DateTime, SleepNight> nights({
      required int recent,
      int? previous,
      int days = 7,
      SleepKind kind = SleepKind.asleep,
      SleepKind? previousKind,
    }) =>
        {
          for (var i = 0; i < days; i++) DateTime(2026, 12, 20 - i): SleepNight(recent, kind),
          if (previous != null)
            for (var i = 7; i < 7 + days; i++)
              DateTime(2026, 12, 20 - i): SleepNight(previous, previousKind ?? kind),
        };

    test('less sleep than the week before is a recovery opportunity', () {
      final list = insights(sleep: nights(recent: 410, previous: 455));
      final i = ofKind(list, InsightKind.sleepLess)!;
      expect(i.title, 'Recovery opportunity');
      expect(i.plainBody,
          'You\'ve averaged 6 hr 50 min of sleep a night this past week, 45 min less than the week before.');
    });

    test('more sleep than the week before', () {
      final list = insights(sleep: nights(recent: 480, previous: 440));
      expect(ofKind(list, InsightKind.sleepMore)!.plainBody,
          'You\'ve averaged 8 hr of sleep a night this past week, 40 min more than the week before.');
    });

    test('a quarter of an hour either way is ordinary variation', () {
      final list = insights(sleep: nights(recent: 430, previous: 445));
      expect(list.where((i) => i.kind.name.startsWith('sleep')), isEmpty);
    });

    test('a short week with nothing to compare still gets a word', () {
      final list = insights(sleep: nights(recent: 340));
      expect(ofKind(list, InsightKind.sleepShort)!.plainBody,
          'You\'ve averaged 5 hr 40 min of sleep a night this past week. Most adults do best with 7 hours of sleep or more.');
    });

    test('too few nights recorded says nothing', () {
      expect(insights(sleep: nights(recent: 300, previous: 480, days: 3)), isEmpty);
    });

    test('a week with the watch is not compared with a week without it', () {
      // Watch off last week (time in bed, 8 hr), on this week (asleep, 7 hr):
      // not an hour's less sleep, just a different measurement.
      final list = insights(
        sleep: nights(recent: 420, previous: 480, previousKind: SleepKind.inBed),
      );
      expect(list.where((i) => i.kind.name.startsWith('sleep')), isEmpty);
    });

    test('a mixed week uses the nights recorded the usual way', () {
      // Five nights asleep 7 hr plus two in bed 9 hr this week, against a
      // week asleep 8 hr: compares 7 hr with 8 hr, not a blend.
      final sleep = nights(recent: 420, previous: 480);
      sleep[DateTime(2026, 12, 19)] = const SleepNight(540, SleepKind.inBed);
      sleep[DateTime(2026, 12, 18)] = const SleepNight(540, SleepKind.inBed);
      expect(ofKind(insights(sleep: sleep), InsightKind.sleepLess)!.plainBody,
          'You\'ve averaged 7 hr of sleep a night this past week, 1 hr less than the week before.');
    });

    test('time in bed is called time in bed, not sleep', () {
      final list = insights(
        sleep: nights(recent: 500, previous: 460, kind: SleepKind.inBed),
      );
      final i = ofKind(list, InsightKind.sleepMore)!;
      expect(i.title, 'More time in bed');
      expect(i.plainBody,
          'You\'ve averaged 8 hr 20 min in bed a night this past week, 40 min more than the week before.');
    });
  });

  group('resting heart rate', () {
    Map<DateTime, double> days({required double recent, required double previous, int count = 14}) => {
          for (var i = 0; i < count; i++) DateTime(2026, 12, 20 - i): recent,
          for (var i = 14; i < 14 + count; i++) DateTime(2026, 12, 20 - i): previous,
        };

    test('lower than the two weeks before', () {
      final list = insights(resting: days(recent: 58.2, previous: 61.4));
      final i = ofKind(list, InsightKind.restingDown)!;
      expect(i.title, 'Heart rate trend');
      expect(i.plainBody,
          'Your resting heart rate averaged 58 bpm over the past 2 weeks, 3 bpm lower than the 2 weeks before.');
    });

    test('higher, with a plain reason it can happen', () {
      final list = insights(resting: days(recent: 64, previous: 60));
      expect(ofKind(list, InsightKind.restingUp)!.plainBody,
          'Your resting heart rate averaged 64 bpm over the past 2 weeks, 4 bpm higher than the 2 weeks before. It often rises with hard training, short sleep or stress.');
    });

    test('a beat either way is noise', () {
      expect(insights(resting: days(recent: 60.6, previous: 60)), isEmpty);
    });

    test('a watch worn only now and then is not enough to compare', () {
      expect(insights(resting: days(recent: 55, previous: 62, count: 4)), isEmpty);
    });
  });

  group('goals', () {
    final wednesday = DateTime(2026, 12, 16, 18);

    test('a weekly distance goal reached, with days to spare', () {
      final list = insights(
        at: wednesday,
        activities: [workout(day(14), metres: 11000), workout(day(16), metres: 10000)],
        goals: [
          {'metric': 'Distance', 'activity': 'Running', 'frequency': 'Weekly', 'targetValue': 20, 'unit': 'km'},
        ],
      );
      expect(ofKind(list, InsightKind.goalReached)!.plainBody,
          'You hit your weekly running goal of 20.0 km with 4 days to spare.');
    });

    test('a workout goal nearly there', () {
      final list = insights(
        at: wednesday,
        activities: [workout(day(14)), workout(day(15)), workout(day(16))],
        goals: [
          {'metric': 'Workouts', 'activity': '', 'frequency': 'Weekly', 'targetValue': 4},
        ],
      );
      final goal = ofKind(list, InsightKind.goalPace)!;
      expect(goal.title, 'Goal in reach');
      expect(goal.plainBody, '1 more workout to go on your weekly workout goal, with 5 days left.');
    });

    test('on the last day of the week it says so', () {
      final list = insights(
        activities: [workout(day(15), metres: 5000)],
        goals: [
          {'metric': 'Distance', 'activity': '', 'frequency': 'Weekly', 'targetValue': 20, 'unit': 'km'},
        ],
      );
      expect(ofKind(list, InsightKind.goalPace)!.plainBody,
          '15.0 km to go on your weekly distance goal, and today is the last day.');
    });

    test('daily goals are left to the goal cards', () {
      final list = insights(
        activities: [workout(day(20))],
        goals: [{'metric': 'Workouts', 'frequency': 'Daily', 'targetValue': 2}],
      );
      expect(ofKind(list, InsightKind.goalPace), isNull);
    });
  });

  group('volume', () {
    test('more distance than the week before', () {
      final list = insights(activities: [
        workout(day(15), metres: 15000), workout(day(18), metres: 15000),
        workout(day(8), metres: 10000), workout(day(11), metres: 10000),
      ]);
      expect(ofKind(list, InsightKind.volumeUp)!.plainBody,
          '30.0 km in the last 7 days, 50% more than the week before.');
    });

    test('big jumps are worded as multiples, not huge percentages', () {
      final twice = insights(activities: [
        workout(day(15), metres: 25000), workout(day(8), metres: 10000), workout(day(9), metres: 2000),
      ]);
      expect(ofKind(twice, InsightKind.volumeUp)!.plainBody,
          '25.0 km in the last 7 days, more than double the week before.');

      final fivefold = insights(activities: [
        workout(day(15), metres: 44400), workout(day(8), metres: 8000),
      ]);
      expect(ofKind(fivefold, InsightKind.volumeUp)!.plainBody,
          '44.4 km in the last 7 days, over 5 times the week before.');
    });

    test('time instead of distance for activities that go nowhere', () {
      final list = insights(activities: [
        workout(day(15), type: 'Yoga', seconds: 3600),
        workout(day(18), type: 'Yoga', seconds: 3600),
        workout(day(8), type: 'Yoga', seconds: 3600),
        workout(day(11), type: 'Yoga', seconds: 1800),
      ]);
      expect(ofKind(list, InsightKind.volumeUp)!.plainBody,
          '2 hr of training in the last 7 days, 33% more than the week before.');
    });
  });

  test('a clear time-of-day habit is named', () {
    final list = insights(activities: [
      for (final d in [2, 4, 6, 9, 11, 13, 16]) workout(day(d, 6)),
      workout(day(18, 19)),
    ]);
    expect(ofKind(list, InsightKind.morning)!.plainBody,
        '7 of your last 8 workouts started in the morning.');
  });

  test('a mixed week with nothing notable still gets a summary', () {
    final list = insights(activities: [
      workout(day(17), metres: 5000),
      workout(day(10), metres: 5000),
    ]);
    expect(list, hasLength(1));
    expect(list.single.kind, InsightKind.weekSummary);
    expect(list.single.plainBody, '1 workout and 5.0 km in the last 7 days.');
  });

  test('at most four, strongest first', () {
    final list = insights(
      activities: [
        for (final d in [15, 16, 17, 18, 19, 20]) workout(day(d), metres: 6000),
        workout(day(9), metres: 4000),
      ],
      records: [{'type': 'Running', 'sessions': 7, 'longestDistanceKm': 6.0}],
      steps: {
        for (var i = 1; i <= 7; i++) DateTime(2026, 12, 20 - i): 9000,
        for (var i = 8; i <= 14; i++) DateTime(2026, 12, 20 - i): 6000,
      },
    );
    expect(list.length, ActivityInsights.maxShown);
    final priorities = list.map((i) => i.priority).toList();
    expect(priorities, [...priorities]..sort((a, b) => b.compareTo(a)));
    expect(list.first.kind, InsightKind.streak,
        reason: 'six 6 km runs tie each other, so none is a new best');
  });
}
