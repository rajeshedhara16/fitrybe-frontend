import 'package:flutter_test/flutter_test.dart';
import 'package:fitrybe/models/challenge.dart';
import 'package:fitrybe/services/challenge_service.dart';
import 'package:fitrybe/services/units.dart';
import 'package:fitrybe/widgets/challenge_sheet.dart';

/// A 30-day challenge, 1 to 30 June 2026, in whatever timezone the tests run.
Challenge make({
  ChallengeMetric metric = ChallengeMetric.distance,
  int target = 50000,
  String? activity = 'Running',
  int? value,
  int streak = 0,
  bool activeToday = false,
  DateTime? completedAt,
  int? rank,
  bool isFinal = false,
  int people = 12,
  String id = 'a',
  DateTime? endsOn,
}) {
  return Challenge(
    id: id,
    title: 'June Run',
    metric: metric,
    activityType: activity,
    target: target,
    startsOn: DateTime.utc(2026, 6, 1),
    endsOn: endsOn ?? DateTime.utc(2026, 6, 30),
    isFinal: isFinal,
    participantCount: people,
    entry: value == null
        ? null
        : ChallengeEntry(
            value: value,
            currentStreak: streak,
            activeToday: activeToday,
            completedAt: completedAt,
            rank: rank,
            dayOffsets: const [],
          ),
  );
}

void main() {
  tearDown(() => Units.adopt('METRIC'));
  final june11 = DateTime(2026, 6, 11, 9);

  group('when', () {
    test('runs from the first midnight to the end of the last day', () {
      final c = make();
      expect(
        c.statusAt(DateTime(2026, 5, 31, 23, 59)),
        ChallengeStatus.upcoming,
      );
      expect(c.statusAt(DateTime(2026, 6, 1)), ChallengeStatus.active);
      expect(c.statusAt(DateTime(2026, 6, 30, 23, 59)), ChallengeStatus.active);
      expect(c.statusAt(DateTime(2026, 7, 1)), ChallengeStatus.ended);
    });

    test('says so in words', () {
      final c = make();
      expect(c.whenText(DateTime(2026, 5, 31, 20)), 'Starts tomorrow');
      expect(c.whenText(DateTime(2026, 5, 20)), 'Starts Mon 1 Jun');
      expect(c.whenText(DateTime(2026, 6, 1, 8)), '30 days left');
      expect(c.whenText(DateTime(2026, 6, 29, 8)), '2 days left');
      expect(c.whenText(DateTime(2026, 6, 30, 23)), 'Ends today');
      expect(c.whenText(DateTime(2026, 7, 1, 1)), 'Ended yesterday');
      expect(c.whenText(DateTime(2026, 7, 9)), 'Ended Tue 30 Jun');
      final january = make(endsOn: DateTime.utc(2026, 12, 31));
      expect(january.whenText(DateTime(2027, 1, 9)), 'Ended Thu 31 Dec');
      expect(january.whenText(DateTime(2027, 9, 9)), 'Ended Thu 31 Dec 2026');
      expect(c.datesText(june11), '1 Jun – 30 Jun');
      expect(c.datesText(DateTime(2027, 1, 1)), '1 Jun – 30 Jun 2026');
      final overNewYear = make(endsOn: DateTime.utc(2027, 1, 6));
      expect(overNewYear.datesText(DateTime(2026, 9, 1)), '1 Jun – 6 Jan');
      expect(
        overNewYear.datesText(DateTime(2027, 6, 1)),
        '1 Jun 2026 – 6 Jan 2027',
      );
    });
  });

  group('how much', () {
    test('never shows the target as reached before it is', () {
      expect(make(value: 49970).progressText(june11), '49.9 of 50 km');
      expect(
        make(value: 50000, completedAt: june11).progressText(june11),
        '50 of 50 km',
      );
      expect(
        make(
          metric: ChallengeMetric.activeTime,
          target: 36000,
          value: 35990,
          activity: null,
        ).progressText(june11),
        '599 of 600 min',
      );
    });

    test('a round tenth is not floored to the one below', () {
      for (var tenths = 1; tenths < 500; tenths++) {
        final shown = make(
          value: tenths * 100,
        ).number(tenths * 100, roundDown: true);
        expect(double.parse(shown), closeTo(tenths / 10, 1e-9));
      }
    });

    test('follows the unit setting', () {
      Units.adopt('IMPERIAL');
      expect(make().goalText, 'Run 31.1 mi');
      expect(
        make(value: 50000, completedAt: june11).progressText(june11),
        '31.1 of 31.1 mi',
      );
    });

    test('names the goal for every kind', () {
      expect(make(activity: null).goalText, '50 km, any activity');
      expect(make(activity: 'Skating').goalText, '50 km of Skating');
      expect(
        make(
          metric: ChallengeMetric.activeTime,
          target: 60000,
          activity: null,
        ).goalText,
        '1,000 active min',
      );
      expect(
        make(
          metric: ChallengeMetric.workouts,
          target: 12,
          activity: null,
        ).goalText,
        '12 workouts',
      );
      expect(
        make(
          metric: ChallengeMetric.workouts,
          target: 12,
          activity: 'Yoga',
        ).goalText,
        '12 × Yoga',
      );
      expect(
        make(
          metric: ChallengeMetric.streak,
          target: 7,
          activity: null,
        ).goalText,
        '7-day streak',
      );
    });
  });

  group('how it is going', () {
    test('nobody is behind on the first day', () {
      final c = make(value: 0);
      expect(c.isBehind(DateTime(2026, 6, 1, 23)), isFalse);
      expect(c.isBehind(DateTime(2026, 6, 2, 1)), isTrue);
    });

    test('pace is judged on the days that are over', () {
      // Ten of thirty days gone: a third of 50 km.
      expect(make(value: 16667).isBehind(june11), isFalse);
      expect(make(value: 16600).isBehind(june11), isTrue);
      expect(
        make(value: 20000).paceText(june11),
        'On pace. 1.5 km a day to finish.',
      );
      expect(
        make(value: 5000).paceText(june11),
        'Behind pace. 2.3 km a day to finish.',
      );
      expect(
        make(value: 45050).paceText(DateTime(2026, 6, 30)),
        '5 km today to finish.',
      );
    });

    test('doing exactly what it says is always enough', () {
      for (var value = 0; value < 50000; value += 137) {
        for (var day = 1; day <= 30; day++) {
          final now = DateTime(2026, 6, day, 12);
          final c = make(value: value);
          final perDay = double.parse(
            RegExp(r'([\d.]+) km').firstMatch(c.paceText(now))!.group(1)!,
          );
          expect(
            value + perDay * 1000 * c.daysLeft(now),
            greaterThanOrEqualTo(50000 - 0.01),
          );
        }
      }
    });

    test('counts workouts down', () {
      final c = make(
        metric: ChallengeMetric.workouts,
        target: 12,
        activity: null,
        value: 5,
      );
      expect(c.paceText(june11), 'On pace. 7 more in 20 days.');
      expect(c.paceText(DateTime(2026, 6, 30)), '7 more today to finish.');
    });

    test('a streak says what to do next', () {
      Challenge s(int best, int now, {bool today = false}) => make(
        metric: ChallengeMetric.streak,
        target: 7,
        activity: null,
        value: best,
        streak: now,
        activeToday: today,
      );
      expect(s(0, 0).paceText(june11), 'Work out today to start your streak.');
      expect(
        s(4, 0).paceText(june11),
        'Best so far 4 days. Work out today to start again.',
      );
      expect(
        s(3, 3).paceText(june11),
        'Work out today to keep your streak going.',
      );
      expect(
        s(3, 3, today: true).paceText(june11),
        '4 more days in a row to finish.',
      );
      expect(
        s(6, 6, today: true).paceText(june11),
        '1 more day in a row to finish.',
      );
      // On the 24th there are 7 days left, so a fresh start just fits.
      expect(
        s(0, 0).paceText(DateTime(2026, 6, 24)),
        'Work out today to start your streak.',
      );
      expect(
        s(2, 0).paceText(DateTime(2026, 6, 25)),
        'Not enough days left for 7 in a row. Your best was 2 days.',
      );
      // The ring follows the run that is going, not an old best.
      expect(s(4, 1).progressText(june11), '1 of 7 days');
      expect(s(4, 0).progressText(DateTime(2026, 7, 5)), '4 of 7 days');
    });

    test('the end is said plainly', () {
      final after = DateTime(2026, 7, 5);
      expect(make(value: 0).paceText(after), 'Nothing counted this time.');
      expect(make(value: 32040).paceText(after), 'You reached 32 km.');
      expect(
        make(value: 51000, completedAt: DateTime(2026, 6, 20)).paceText(after),
        'Completed on Sat 20 Jun.',
      );
      expect(make().paceText(after), 'This challenge is over.');
      expect(
        make(value: 0).paceText(DateTime(2026, 5, 31)),
        'You are in. It starts tomorrow.',
      );
    });

    test('sharing names a place only once it is final', () {
      final open = make(value: 51000, completedAt: june11, rank: 2);
      expect(open.shareCaption, isNot(contains('#2')));
      final done = make(
        value: 51000,
        completedAt: june11,
        rank: 2,
        isFinal: true,
      );
      expect(done.shareCaption, contains('Finished #2 of 12.'));
    });
  });

  group('days', () {
    test('one offset for every midnight, the last one included', () {
      final offsets = ChallengeService.dayOffsetsFor(
        DateTime.utc(2026, 6, 1),
        DateTime.utc(2026, 6, 7),
        localMidnight: (y, m, d) =>
            DateTime.utc(y, m, d).subtract(const Duration(minutes: 330)),
      );
      expect(offsets, List.filled(8, 330));
    });

    test('a clock change shows up from the day after it', () {
      // US clocks go back at 2 am on 1 November 2026.
      final offsets = ChallengeService.dayOffsetsFor(
        DateTime.utc(2026, 10, 31),
        DateTime.utc(2026, 11, 2),
        localMidnight: (y, m, d) {
          final day = DateTime.utc(y, m, d);
          return day.add(
            Duration(hours: day.isAfter(DateTime.utc(2026, 11, 1)) ? 5 : 4),
          );
        },
      );
      expect(offsets, [-240, -240, -300, -300]);
    });

    test('works with the clock these tests run on', () {
      final start = DateTime(2026, 1, 1), end = DateTime(2026, 12, 31);
      final offsets = ChallengeService.dayOffsetsFor(start, end);
      expect(offsets, hasLength(366));
      for (var i = 0; i < offsets.length; i++) {
        expect(
          DateTime.utc(2026, 1, 1 + i).subtract(Duration(minutes: offsets[i])),
          DateTime(2026, 1, 1 + i).toUtc(),
        );
      }
    });

    test('only the days still to come count as a timezone change', () {
      Challenge with_(List<int> offsets) => Challenge(
        id: 'a',
        title: '',
        metric: ChallengeMetric.streak,
        target: 2,
        startsOn: DateTime.utc(2026, 6, 1),
        endsOn: DateTime.utc(2026, 6, 3),
        entry: ChallengeEntry(value: 0, dayOffsets: offsets),
      );
      final now = DateTime.utc(2026, 6, 2, 12);
      const here = [0, 0, 0, 0];
      expect(
        ChallengeService.timezoneChanged(
          with_([330, 330, 0, 0]),
          here,
          now: now,
        ),
        isFalse,
      );
      expect(
        ChallengeService.timezoneChanged(
          with_([330, 330, 330, 330]),
          here,
          now: now,
        ),
        isTrue,
      );
    });
  });

  test('home follows the unfinished challenge that ends first', () {
    final list = [
      make(id: 'not joined', endsOn: DateTime.utc(2026, 6, 12)),
      make(
        id: 'done',
        value: 60000,
        completedAt: june11,
        endsOn: DateTime.utc(2026, 6, 13),
      ),
      make(id: 'later', value: 1000),
      make(id: 'sooner', value: 1000, endsOn: DateTime.utc(2026, 6, 20)),
      make(id: 'over', value: 1000, endsOn: DateTime.utc(2026, 6, 5)),
    ];
    expect(ChallengeService.highlight(list, now: june11)?.id, 'sooner');
    expect(ChallengeService.highlight([list.first], now: june11), isNull);
  });

  group('typing a goal', () {
    ({int? target, String? error}) read(
      String text,
      ChallengeMetric metric, [
      int days = 30,
    ]) => ChallengeSheet.readTarget(text, metric: metric, days: days);

    test('is stored in the challenge’s own unit', () {
      expect(read('50', ChallengeMetric.distance).target, 50000);
      expect(read('7,5', ChallengeMetric.distance).target, 7500);
      expect(read('1,000', ChallengeMetric.distance).target, 1000000);
      expect(read('600', ChallengeMetric.activeTime).target, 36000);
      expect(read('12', ChallengeMetric.workouts).target, 12);
      Units.adopt('IMPERIAL');
      expect(read('10', ChallengeMetric.distance).target, 16093);
    });

    test('is refused when it cannot be met or read', () {
      for (final text in ['', '0', '.', '1.2.3']) {
        expect(
          read(text, ChallengeMetric.distance).error,
          isNotNull,
          reason: '"$text"',
        );
      }
      expect(read('99999', ChallengeMetric.distance).error, isNotNull);
      expect(
        read('8', ChallengeMetric.streak, 7).error,
        contains('does not fit'),
      );
      expect(read('7', ChallengeMetric.streak, 7).target, 7);
      expect(read('1', ChallengeMetric.streak).error, isNotNull);
      expect(read('1441', ChallengeMetric.activeTime, 1).error, isNotNull);
    });
  });

  test('a reply missing what matters is left out, not half drawn', () {
    expect(Challenge.fromJson(null), isNull);
    expect(
      Challenge.fromJson({
        'id': 'x',
        'metric': 'JUMPS',
        'startsOn': '2026-06-01',
        'endsOn': '2026-06-02',
        'target': 5,
      }),
      isNull,
    );
    final c = Challenge.fromJson({
      'id': 'x',
      'metric': 'STREAK',
      'startsOn': '2026-06-01',
      'endsOn': '2026-06-02',
      'target': 2,
    })!;
    expect(c.entry, isNull);
    expect(c.totalDays, 2);
  });
}
