import 'package:flutter_test/flutter_test.dart';
import 'package:fitrybe/services/sleep_nights.dart';

void main() {
  // Sunday 20 December 2026, 6pm.
  final now = DateTime(2026, 12, 20, 18);
  DateTime t(int day, int hour, [int minute = 0]) =>
      DateTime(2026, 12, day, hour, minute);
  SleepSample asleep(DateTime a, DateTime b, [String source = 'watch']) =>
      SleepSample(a, b, SleepKind.asleep, source: source);
  SleepNight slept(int minutes) => SleepNight(minutes, SleepKind.asleep);

  test('a night belongs to the morning it ends on', () {
    final nights = SleepNights.perNight(
        [asleep(t(19, 23), t(20, 7))], now: now);
    expect(nights, {DateTime(2026, 12, 20): slept(480)});
  });

  test('a record synced twice from the same source is counted once', () {
    final nights = SleepNights.perNight([
      asleep(t(18, 23), t(19, 7)),
      asleep(t(18, 23), t(19, 7)),
      asleep(t(19, 1), t(19, 3)),
    ], now: now);
    expect(nights[DateTime(2026, 12, 19)], slept(480));
  });

  test('a watch and a ring on the same night: one source, not both merged', () {
    // Each says about 7 hr, but they disagree on when you woke in the night.
    // Merged, every minute either called asleep would count: 8 hr. Taken
    // from one source, it is that source's 7 hr.
    final nights = SleepNights.perNight([
      asleep(t(18, 23), t(19, 2), 'watch'),
      asleep(t(19, 2, 30), t(19, 6, 30), 'watch'),
      asleep(t(18, 23, 30), t(19, 6, 30), 'ring'),
      asleep(t(19, 6, 30), t(19, 7), 'ring'),
    ], now: now);
    expect(nights[DateTime(2026, 12, 19)], slept(420));
  });

  test('a source with stages wins over another with only time in bed', () {
    final nights = SleepNights.perNight([
      SleepSample(t(18, 22), t(19, 8), SleepKind.inBed, source: 'phone'),
      asleep(t(18, 23), t(19, 6), 'watch'),
    ], now: now);
    expect(nights[DateTime(2026, 12, 19)], slept(420));
  });

  test('between two sources with stages, the more detailed one wins', () {
    final nights = SleepNights.perNight([
      asleep(t(18, 23), t(19, 7), 'sleep app'), // one coarse block, 8 hr
      asleep(t(18, 23, 15), t(19, 1), 'watch'),
      asleep(t(19, 1), t(19, 3)),
      asleep(t(19, 3, 20), t(19, 6, 45), 'watch'),
    ], now: now);
    expect(nights[DateTime(2026, 12, 19)], slept(105 + 120 + 205));
  });

  test('stages with gaps between them add up without the gaps', () {
    final nights = SleepNights.perNight([
      asleep(t(18, 23), t(19, 2)),
      asleep(t(19, 2, 30), t(19, 6)), // half an hour awake in between
    ], now: now);
    expect(nights[DateTime(2026, 12, 19)], slept(390));
  });

  test('stages are preferred over a session, a session over time in bed', () {
    final nights = SleepNights.perNight([
      SleepSample(t(18, 22), t(19, 8), SleepKind.inBed),
      SleepSample(t(18, 22, 30), t(19, 7, 30), SleepKind.session),
      asleep(t(18, 23), t(19, 6)),
    ], now: now);
    expect(nights[DateTime(2026, 12, 19)], slept(420));

    final sessionOnly = SleepNights.perNight([
      SleepSample(t(18, 22), t(19, 8), SleepKind.inBed),
      SleepSample(t(18, 22, 30), t(19, 7, 30), SleepKind.session),
    ], now: now);
    expect(sessionOnly[DateTime(2026, 12, 19)],
        const SleepNight(540, SleepKind.session));

    final bedOnly = SleepNights.perNight([
      SleepSample(t(18, 22), t(19, 6), SleepKind.inBed),
    ], now: now);
    expect(bedOnly[DateTime(2026, 12, 19)], const SleepNight(480, SleepKind.inBed));
  });

  test('an afternoon nap is not a night', () {
    final nights = SleepNights.perNight([
      asleep(t(19, 23), t(20, 6)),
      asleep(t(20, 15), t(20, 16, 30)),
    ], now: now);
    expect(nights[DateTime(2026, 12, 20)], slept(420));
  });

  test('a fragment under two hours is not counted as a night', () {
    final nights = SleepNights.perNight(
        [asleep(t(19, 4), t(19, 5, 30))], now: now);
    expect(nights, isEmpty);
  });

  test('last night is left out until it is over', () {
    final early = DateTime(2026, 12, 20, 4);
    final nights = SleepNights.perNight(
        [asleep(t(19, 23), t(20, 4))], now: early);
    expect(nights.containsKey(DateTime(2026, 12, 20)), isFalse);
  });

  test('only the requested number of nights is looked at', () {
    final nights = SleepNights.perNight([
      for (var d = 1; d <= 20; d++) asleep(t(d, 0), t(d, 7)),
    ], now: now, nights: 14);
    expect(nights.length, 14);
    expect(nights.keys.reduce((a, b) => a.isBefore(b) ? a : b), DateTime(2026, 12, 7));
  });
}
