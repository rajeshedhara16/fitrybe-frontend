/// What a sleep record from the health store says, best evidence first.
enum SleepKind {
  /// Actually asleep: a stage (light/core, deep, REM) or plain "asleep".
  asleep,

  /// A whole sleep session with no stages inside it (Health Connect).
  session,

  /// Time in bed, not necessarily asleep (an iPhone without a watch). Usually
  /// half an hour to an hour more than the sleep inside it.
  inBed,
}

class SleepSample {
  final DateTime start;
  final DateTime end;
  final SleepKind kind;

  /// The app or device that recorded it: a watch, a ring, the phone.
  final String source;

  const SleepSample(this.start, this.end, this.kind, {this.source = ''});
}

/// One night's sleep, from one source.
class SleepNight {
  final int minutes;

  /// What [minutes] measures. Time in bed is not time asleep, so nights of
  /// different kinds are never compared with each other.
  final SleepKind kind;

  const SleepNight(this.minutes, this.kind);

  @override
  bool operator ==(Object other) =>
      other is SleepNight && other.minutes == minutes && other.kind == kind;

  @override
  int get hashCode => Object.hash(minutes, kind);

  @override
  String toString() => 'SleepNight($minutes min, ${kind.name})';
}

/// Turns raw sleep records into one figure per night.
///
/// Health stores hold sleep in pieces, often from several sources at once: a
/// watch, the phone and a ring can all record the same night, and they never
/// quite agree on when you were awake. Merging them would count a minute as
/// asleep if any one of them thought so, which overstates sleep. So, like
/// Apple Health, each night is taken from a single source: the one with the
/// best evidence (stages over a bare session over time in bed), then the most
/// detailed record. Within that source, repeated or overlapping pieces are
/// counted once.
///
/// A night belongs to the day it ends on, the morning you wake up, and covers
/// 6pm the evening before to 2pm that day, so an afternoon nap is not counted
/// as a night's sleep.
class SleepNights {
  const SleepNights._();

  /// Shorter than this is a nap, a half-synced night, or a phone checked at
  /// 3am, not a night's sleep worth averaging.
  static const minimumNight = Duration(hours: 2);

  /// The last [nights] nights, keyed by the local midnight of the morning each
  /// ended. Last night is only included once it is over (after 11am), so a
  /// 4am glance at the app does not record a short night. Nights with no
  /// data, or too little, are left out.
  static Map<DateTime, SleepNight> perNight(
    List<SleepSample> samples, {
    required DateTime now,
    int nights = 14,
  }) {
    final today = DateTime(now.year, now.month, now.day);
    final result = <DateTime, SleepNight>{};

    for (var i = 0; i < nights; i++) {
      final morning = DateTime(today.year, today.month, today.day - i);
      if (i == 0 && now.hour < 11) continue;

      final from = DateTime(morning.year, morning.month, morning.day - 1, 18);
      final to = DateTime(morning.year, morning.month, morning.day, 14);

      final bySource = <String, List<SleepSample>>{};
      for (final s in samples) {
        if (!s.end.isAfter(from) || !s.start.isBefore(to)) continue;
        bySource.putIfAbsent(s.source, () => []).add(s);
      }

      _Candidate? best;
      for (final pieces in bySource.values) {
        final candidate = _bestEvidence(pieces, from, to);
        if (candidate != null && (best == null || candidate.beats(best))) {
          best = candidate;
        }
      }
      if (best != null && best.minutes >= minimumNight.inMinutes) {
        result[morning] = SleepNight(best.minutes, best.kind);
      }
    }
    return result;
  }

  /// One source's night, from its best kind of record.
  static _Candidate? _bestEvidence(
      List<SleepSample> pieces, DateTime from, DateTime to) {
    for (final kind in SleepKind.values) {
      final ofKind = pieces.where((s) => s.kind == kind).toList();
      final minutes = _unionMinutes(ofKind, from, to);
      if (minutes > 0) return _Candidate(kind, minutes, ofKind.length);
    }
    return null;
  }

  /// Total minutes covered by [samples] inside [from, to), overlaps once.
  static int _unionMinutes(
      Iterable<SleepSample> samples, DateTime from, DateTime to) {
    final spans = <(DateTime, DateTime)>[];
    for (final s in samples) {
      final start = s.start.isBefore(from) ? from : s.start;
      final end = s.end.isAfter(to) ? to : s.end;
      if (end.isAfter(start)) spans.add((start, end));
    }
    if (spans.isEmpty) return 0;
    spans.sort((a, b) => a.$1.compareTo(b.$1));

    var total = Duration.zero;
    var (curStart, curEnd) = spans.first;
    for (final (start, end) in spans.skip(1)) {
      if (!start.isAfter(curEnd)) {
        if (end.isAfter(curEnd)) curEnd = end;
      } else {
        total += curEnd.difference(curStart);
        (curStart, curEnd) = (start, end);
      }
    }
    total += curEnd.difference(curStart);
    return total.inMinutes;
  }
}

class _Candidate {
  final SleepKind kind;
  final int minutes;

  /// How many records it is built from: more pieces means a more detailed
  /// recording (a watch's stages) rather than one coarse block.
  final int pieces;

  const _Candidate(this.kind, this.minutes, this.pieces);

  /// Better evidence wins; then the more detailed record; then, as a last
  /// resort for an exact tie, the shorter night, so a tie never inflates.
  bool beats(_Candidate other) {
    if (kind != other.kind) return kind.index < other.kind.index;
    if (pieces != other.pieces) return pieces > other.pieces;
    return minutes < other.minutes;
  }
}
