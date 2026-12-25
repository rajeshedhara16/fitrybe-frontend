import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fitrybe/models/challenge.dart';
import 'package:fitrybe/services/badge_progress.dart';
import 'package:fitrybe/widgets/challenge_sheet.dart';

/// The app offers activities and kinds of challenge by names only the server
/// gives meaning to. Nothing but this checks that the two still agree. Skipped
/// when the backend is not checked out beside the app.
void main() {
  final rules = File('../fitrybe-backend/src/services/challengeProgress.js');
  final validators = File(
    '../fitrybe-backend/src/validators/challengeValidators.js',
  );
  final skip = rules.existsSync() && validators.existsSync()
      ? null
      : 'fitrybe-backend is not checked out beside this';

  test('the activities offered are the ones the server counts', () {
    final source = rules.readAsStringSync();
    final families = RegExp(
      r'const ACTIVITY_FAMILIES = \{(.*?)\n\};',
      dotAll: true,
    ).firstMatch(source)!.group(1)!;
    final caps = RegExp(
      r'const MAX_AVERAGE_KMH = \{(.*?)\n\};',
      dotAll: true,
    ).firstMatch(source)!.group(1)!;
    final withDistance = RegExp(
      r"^\s*(?:'([^']+)'|(\w+)):",
      multiLine: true,
    ).allMatches(caps).map((m) => m.group(1) ?? m.group(2)!).toSet();

    final server = <String, bool>{};
    for (final m in RegExp(
      r"^  (?:'([^']+)'|(\w+)): \[(.*?)\]",
      multiLine: true,
      dotAll: true,
    ).allMatches(families)) {
      final types = RegExp(
        "'([^']+)'",
      ).allMatches(m.group(3)!).map((t) => t.group(1)!);
      server[m.group(1) ?? m.group(2)!] = types.any(withDistance.contains);
    }
    expect(server, hasLength(greaterThan(10)));
    expect({
      for (final a in challengeActivities) a.name: a.hasDistance,
    }, server);
  }, skip: skip);

  test('the kinds of challenge and the longest one match', () {
    final source = validators.readAsStringSync();
    final metrics = RegExp(
      r'metric: z\.enum\(\[(.*?)\]\)',
    ).firstMatch(source)!.group(1)!;
    expect(
      RegExp("'([^']+)'").allMatches(metrics).map((m) => m.group(1)).toSet(),
      ChallengeMetric.values.map((m) => m.apiName).toSet(),
    );
    expect(
      RegExp(r'MAX_DAYS = (\d+)').firstMatch(source)!.group(1),
      '${ChallengeSheet.maxDays}',
    );
  }, skip: skip);

  test(
    'challenge badges follow what the server counted, not Trybes joined',
    () {
      double? progress(String id, Map<String, dynamic> stats) =>
          BadgeProgress.measure(
            trybes: [
              {'myRole': 'CREATOR', 'memberCount': 4},
              for (var i = 0; i < 29; i++) {'myRole': 'MEMBER', 'memberCount': 50},
            ],
            challenges: stats,
          )[id];
      const stats = {
        'joined': 3,
        'completed': 2,
        'podiums': 1,
        'wins': 0,
        'largestGroupCompleted': 6,
      };
      expect(progress('challenger', stats), 3);
      expect(progress('challenge_acc', stats), 2);
      expect(progress('challenge_mach', stats), 2);
      expect(progress('podium_finish', stats), 1);
      expect(progress('champion', stats), 0);
      expect(progress('crew_goals', stats), 6);
      expect(progress('rally_leader', stats), 4);
      expect(progress('full_house', stats), isNull);
      // An older server says nothing about challenges, which earns nothing.
      expect(progress('challenger', const {}), 0);
    },
  );
}
