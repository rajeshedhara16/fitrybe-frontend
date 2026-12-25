import 'package:flutter/foundation.dart';

import '../models/challenge.dart';
import 'achievement_service.dart';
import 'api_service.dart';

/// Reads and changes challenges, and tells every screen showing one when
/// something about them changed.
class ChallengeService {
  ChallengeService._();

  /// Goes up by one whenever a challenge is joined, left, made, edited or
  /// deleted. The value means nothing on its own. Saved workouts are announced
  /// by ActivityEvents instead, which screens showing progress listen to too.
  static final ValueNotifier<int> changed = ValueNotifier<int>(0);

  /// Minutes from UTC at each local midnight of a challenge, including the one
  /// it ends on. One per day, so a clock change in the middle is right.
  ///
  /// Measured from the instant the day really begins here rather than read off
  /// the clock then: in the few places whose clocks change at midnight itself,
  /// the two are an hour apart.
  static List<int> dayOffsetsFor(
    DateTime startsOn,
    DateTime endsOn, {
    DateTime Function(int year, int month, int day)? localMidnight,
  }) {
    final midnight = localMidnight ?? (y, m, d) => DateTime(y, m, d);
    final days = DateTime.utc(endsOn.year, endsOn.month, endsOn.day)
            .difference(DateTime.utc(startsOn.year, startsOn.month, startsOn.day))
            .inDays +
        1;
    return [
      for (var i = 0; i <= days; i++)
        DateTime.utc(startsOn.year, startsOn.month, startsOn.day + i)
            .difference(
                midnight(startsOn.year, startsOn.month, startsOn.day + i).toUtc())
            .inMinutes,
    ];
  }

  /// Everything the athlete can join, is in, or has finished; or one Trybe's
  /// challenges with [trybeId]. Throws [ApiException] on failure.
  static Future<List<Challenge>> load({String? trybeId}) async {
    final raw = await ApiService.getChallenges(trybeId: trybeId);
    final challenges = [
      for (final entry in raw) ?Challenge.fromJson(entry),
    ];
    _followTimezone(challenges);
    return challenges;
  }

  /// The one worth putting on the home screen: joined, running, not finished
  /// yet, and the closest to ending. Null when there is none.
  static Challenge? highlight(List<Challenge> challenges, {DateTime? now}) {
    Challenge? pick;
    for (final c in challenges) {
      if (!c.isJoined || c.isCompleted) continue;
      if (c.statusAt(now) != ChallengeStatus.active) continue;
      if (pick == null || c.endsOn.isBefore(pick.endsOn)) pick = c;
    }
    return pick;
  }

  static ChallengeDetail _detail(Map<String, dynamic> body) {
    final challenge = Challenge.fromJson(body['challenge']);
    if (challenge == null) {
      throw ApiException(0, 'Update Fitrybe to open this challenge.');
    }
    return (
      challenge: challenge,
      standings: [
        for (final row in (body['leaderboard'] as List? ?? const []))
          if (row is Map) ChallengeStanding.fromJson(row),
      ],
    );
  }

  static Future<ChallengeDetail> detail(String id) async =>
      _detail(await ApiService.getChallenge(id));

  static Future<ChallengeDetail> join(Challenge challenge) async {
    final result = _detail(await ApiService.joinChallenge(
      challenge.id,
      dayOffsetsFor(challenge.startsOn, challenge.endsOn),
    ));
    changed.value++;
    // Joining a first challenge earns a badge, and so can finishing one with
    // workouts already done. Not waited for: the screen does not need it.
    AchievementService().sync();
    return result;
  }

  static Future<ChallengeDetail> leave(String id) async {
    final result = _detail(await ApiService.leaveChallenge(id));
    changed.value++;
    return result;
  }

  /// [startsOn] and [endsOn] are calendar days; the time of day is ignored.
  static Future<Challenge> create({
    required String trybeId,
    required String title,
    String? description,
    required ChallengeMetric metric,
    String? activityType,
    required int target,
    required DateTime startsOn,
    required DateTime endsOn,
  }) async {
    final result = _detail(await ApiService.createChallenge({
      'trybeId': trybeId,
      'title': title,
      'description': ?description,
      'metric': metric.apiName,
      'activityType': ?activityType,
      'target': target,
      'startsOn': dateText(startsOn),
      'endsOn': dateText(endsOn),
      'dayOffsets': dayOffsetsFor(startsOn, endsOn),
    }));
    changed.value++;
    AchievementService().sync();
    return result.challenge;
  }

  static Future<Challenge> update(
    String id, {
    required String title,
    required String description,
  }) async {
    final result = _detail(await ApiService.updateChallenge(
        id, {'title': title, 'description': description}));
    changed.value++;
    return result.challenge;
  }

  static Future<void> delete(String id) async {
    await ApiService.deleteChallenge(id);
    changed.value++;
  }

  /// "2026-12-31".
  static String dateText(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  // ── Travelling ────────────────────────────────────────────────────────────

  /// Whether the days still to come would begin at a different moment here
  /// than the server thinks. Days already begun stay as they were lived.
  static bool timezoneChanged(Challenge challenge, List<int> here, {DateTime? now}) {
    final stored = challenge.entry?.dayOffsets ?? const [];
    if (stored.length != here.length) return false;
    final at = now ?? DateTime.now();
    for (var i = 0; i < stored.length; i++) {
      final begins = challenge.startsOn
          .add(Duration(days: i))
          .subtract(Duration(minutes: stored[i]));
      if (begins.isAfter(at) && stored[i] != here[i]) return true;
    }
    return false;
  }

  /// Moves already asked for. One the server turned down is not asked again.
  static final Set<String> _moving = {};

  /// Moves joined challenges to the timezone the phone is in now, so "today"
  /// keeps meaning today after a flight. Quietly tried again next time if it
  /// fails.
  static Future<void> _followTimezone(List<Challenge> challenges) async {
    for (final challenge in challenges) {
      if (!challenge.isJoined || challenge.isOver) continue;
      final here = dayOffsetsFor(challenge.startsOn, challenge.endsOn);
      if (!timezoneChanged(challenge, here) || !_moving.add('${challenge.id} $here')) continue;
      try {
        await ApiService.setChallengeTimezone(challenge.id, here);
        changed.value++;
      } catch (e) {
        debugPrint('Challenge timezone update failed: $e');
        _moving.remove('${challenge.id} $here');
      }
    }
  }
}
