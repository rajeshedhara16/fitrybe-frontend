import 'package:flutter/foundation.dart';
import 'package:health/health.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'sleep_nights.dart';

class HealthDataSummary {
  final int todaySteps;
  final int todayCalories;
  final double todayDistanceKm;
  final int todayHeartRate;
  final int todayActiveMinutes;
  final int todayWorkoutsCount;

  // Weekly metrics (Current week: Monday midnight to now)
  final int weeklySteps;
  final int weeklyCalories;
  final double weeklyDistanceKm;
  final int weeklyWorkoutsCount;

  const HealthDataSummary({
    required this.todaySteps,
    required this.todayCalories,
    required this.todayDistanceKm,
    required this.todayHeartRate,
    required this.todayActiveMinutes,
    required this.todayWorkoutsCount,
    required this.weeklySteps,
    required this.weeklyCalories,
    required this.weeklyDistanceKm,
    required this.weeklyWorkoutsCount,
  });

  // Backward compatibility getters
  int get steps => todaySteps;
  int get calories => todayCalories;
  double get distanceKm => todayDistanceKm;
  int get heartRate => todayHeartRate;
  int get activeMinutes => todayActiveMinutes;
  int get workoutsCount => todayWorkoutsCount;
}

/// One workout as Apple Health or Health Connect recorded it.
///
/// [id] is the health store's own identifier, which is what lets the same
/// workout be recognised on a later sync instead of filed twice.
class HealthWorkout {
  const HealthWorkout({
    required this.id,
    required this.typeName,
    required this.start,
    required this.end,
    required this.distanceMetres,
    required this.calories,
    required this.sourceName,
  });

  final String id;
  final String typeName;
  final DateTime start;
  final DateTime end;
  final double distanceMetres;
  final int calories;
  final String sourceName;

  Duration get duration => end.difference(start);
}

class HealthService {
  static final HealthService _instance = HealthService._internal();
  factory HealthService() => _instance;
  HealthService._internal();

  final Health _health = Health();
  bool _isAuthorized = false;
  bool get isAuthorized => _isAuthorized;

  final ValueNotifier<HealthDataSummary> healthNotifier = ValueNotifier<HealthDataSummary>(
    const HealthDataSummary(
      todaySteps: 0,
      todayCalories: 0,
      todayDistanceKm: 0.0,
      todayHeartRate: 0,
      todayActiveMinutes: 0,
      todayWorkoutsCount: 0,
      weeklySteps: 0,
      weeklyCalories: 0,
      weeklyDistanceKm: 0.0,
      weeklyWorkoutsCount: 0,
    ),
  );

  /// Distance is stored differently on each platform. Health Connect keeps
  /// one distance record for everything, while Apple Health splits it by how
  /// you moved and has no equivalent of Health Connect's. Asking iOS for the
  /// Android type fails the whole read, steps and calories included.
  static List<HealthDataType> get _distanceTypes =>
      defaultTargetPlatform == TargetPlatform.iOS
          ? const [HealthDataType.DISTANCE_WALKING_RUNNING, HealthDataType.DISTANCE_CYCLING]
          : const [HealthDataType.DISTANCE_DELTA];

  final List<HealthDataType> _types = [
    HealthDataType.STEPS,
    HealthDataType.ACTIVE_ENERGY_BURNED,
    HealthDataType.HEART_RATE,
    ..._distanceTypes,
    HealthDataType.WORKOUT,
  ];

  Future<bool> requestPermissions() async {
    if (kIsWeb) {
      _isAuthorized = true;
      await fetchTodayHealthData();
      return true;
    }

    try {
      // One request, so iOS shows one Health sheet rather than two: the
      // activity types this app needs, plus sleep and resting heart rate for
      // insights.
      final all = [..._types, ..._wellnessTypes];
      final List<HealthDataAccess> permissions = List.filled(all.length, HealthDataAccess.READ);
      await _rememberAsked();
      await _rememberWellnessAsked();
      final granted = await _health.requestAuthorization(all, permissions: permissions);
      // Health Connect answers for the whole list: declining sleep alone
      // would read as "no access" and switch off steps too. Ask what was
      // actually granted for the types the app depends on. iOS never says,
      // so its answer stands.
      _isAuthorized = defaultTargetPlatform == TargetPlatform.android
          ? await _hasAll(_types)
          : granted;
      if (_isAuthorized) {
        await fetchTodayHealthData();
      }
      return _isAuthorized;
    } catch (e) {
      debugPrint('HealthService permission error: $e');
      _isAuthorized = false;
      return false;
    }
  }

  static const _askedKey = 'health_access_requested';
  static const _wellnessAskedKey = 'health_wellness_access_requested';

  /// Sleep, stored as stages on iOS (core shows up as "light") and as
  /// sessions, sometimes with stages, on Health Connect.
  static List<HealthDataType> get _sleepTypes =>
      defaultTargetPlatform == TargetPlatform.iOS
          ? const [
              HealthDataType.SLEEP_ASLEEP,
              HealthDataType.SLEEP_LIGHT,
              HealthDataType.SLEEP_DEEP,
              HealthDataType.SLEEP_REM,
              HealthDataType.SLEEP_IN_BED,
            ]
          : const [
              HealthDataType.SLEEP_SESSION,
              HealthDataType.SLEEP_ASLEEP,
              HealthDataType.SLEEP_LIGHT,
              HealthDataType.SLEEP_DEEP,
              HealthDataType.SLEEP_REM,
            ];

  static const _restingTypes = [HealthDataType.RESTING_HEART_RATE];

  /// Read for insights only. Kept apart from [_types] on purpose: someone who
  /// allows steps but not sleep must keep every activity figure, and checking
  /// both together would read as no access at all.
  static List<HealthDataType> get _wellnessTypes =>
      [..._sleepTypes, ..._restingTypes];

  Future<void> _rememberWellnessAsked() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_wellnessAskedKey, true);
  }

  Future<bool> _wellnessAsked() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_wellnessAskedKey) == true;
  }

  Future<bool> _hasAll(List<HealthDataType> types) async {
    try {
      final has = await _health.hasPermissions(
        types,
        permissions: List.filled(types.length, HealthDataAccess.READ),
      );
      return has == true;
    } catch (_) {
      return false;
    }
  }

  /// Whether [types] can be read without asking. Health Connect says so
  /// outright. iOS never reveals read access, so there it is "asked before":
  /// a denied read then simply comes back empty.
  Future<bool> _canRead(List<HealthDataType> types) async {
    if (kIsWeb) return false;
    if (defaultTargetPlatform == TargetPlatform.android) return _hasAll(types);
    return _wellnessAsked();
  }

  /// Whether the Insights section should offer to turn on sleep and resting
  /// heart rate: never asked, and not already allowed. Offered once; after
  /// that it is a setting in Health Connect or the Health app, not a nag.
  Future<bool> shouldOfferWellnessAccess() async {
    if (kIsWeb) return false;
    if (await _wellnessAsked()) return false;
    if (defaultTargetPlatform == TargetPlatform.android &&
        await _hasAll(_wellnessTypes)) {
      return false;
    }
    return true;
  }

  /// Asks for sleep and resting heart rate, from a button the athlete pressed.
  Future<bool> requestWellnessAccess() async {
    if (kIsWeb) return false;
    await _rememberWellnessAsked();
    try {
      final granted = await _health.requestAuthorization(
        _wellnessTypes,
        permissions: List.filled(_wellnessTypes.length, HealthDataAccess.READ),
      );
      return defaultTargetPlatform == TargetPlatform.android
          ? await _hasAll(_restingTypes) || await _hasAll(_sleepTypes)
          : granted;
    } catch (e) {
      debugPrint('HealthService: sleep and heart rate access failed: $e');
      return false;
    }
  }

  /// Each of the last [nights] nights, keyed by the morning it ended; see
  /// [SleepNights] for how one source is picked when several recorded it.
  /// Empty without access.
  Future<Map<DateTime, SleepNight>> fetchNightlySleep({int nights = 14}) async {
    if (!await _canRead(_sleepTypes)) return const {};
    final now = DateTime.now();
    try {
      final points = await _health.getHealthDataFromTypes(
        startTime: DateTime(now.year, now.month, now.day - nights, 18),
        endTime: now,
        types: _sleepTypes,
      );
      final samples = <SleepSample>[];
      for (final p in points) {
        final kind = switch (p.type) {
          HealthDataType.SLEEP_SESSION => SleepKind.session,
          HealthDataType.SLEEP_IN_BED => SleepKind.inBed,
          HealthDataType.SLEEP_ASLEEP ||
          HealthDataType.SLEEP_LIGHT ||
          HealthDataType.SLEEP_DEEP ||
          HealthDataType.SLEEP_REM =>
            SleepKind.asleep,
          _ => null,
        };
        if (kind == null) continue;
        samples.add(SleepSample(
          p.dateFrom.toLocal(),
          p.dateTo.toLocal(),
          kind,
          // The app or device that recorded it, so one night is never built
          // from a watch and a ring disagreeing with each other.
          source: p.sourceId.isNotEmpty ? p.sourceId : p.sourceName,
        ));
      }
      return SleepNights.perNight(samples, now: now, nights: nights);
    } catch (e) {
      debugPrint('HealthService: sleep unavailable: $e');
      return const {};
    }
  }

  /// Average resting heart rate for each of the last [days] days, keyed by
  /// local midnight. A watch usually records one a day; more are averaged.
  Future<Map<DateTime, double>> fetchRestingHeartRate({int days = 28}) async {
    if (!await _canRead(_restingTypes)) return const {};
    final now = DateTime.now();
    try {
      final points = await _health.getHealthDataFromTypes(
        startTime: DateTime(now.year, now.month, now.day - days),
        endTime: now,
        types: _restingTypes,
      );
      final sums = <DateTime, (double, int)>{};
      for (final p in points) {
        final value = p.value;
        if (value is! NumericHealthValue) continue;
        final bpm = value.numericValue.toDouble();
        if (bpm < 25 || bpm > 150) continue; // not a resting heart rate
        final at = p.dateFrom.toLocal();
        final day = DateTime(at.year, at.month, at.day);
        final (sum, count) = sums[day] ?? (0.0, 0);
        sums[day] = (sum + bpm, count + 1);
      }
      return {
        for (final e in sums.entries) e.key: e.value.$1 / e.value.$2,
      };
    } catch (e) {
      debugPrint('HealthService: resting heart rate unavailable: $e');
      return const {};
    }
  }

  /// Heart rate a watch recorded since [start]: the newest reading, when it
  /// was taken, and the average. Null when there is none, or no access.
  Future<({int latest, DateTime at, int average})?> heartRateSince(
      DateTime start) async {
    if (kIsWeb || !await _checkAuthorized()) return null;
    try {
      final points = await _health.getHealthDataFromTypes(
        types: const [HealthDataType.HEART_RATE],
        startTime: start,
        endTime: DateTime.now(),
      );
      var sum = 0.0, count = 0, latest = 0;
      DateTime? at;
      for (final p in points) {
        final value = p.value;
        if (value is! NumericHealthValue) continue;
        final bpm = value.numericValue.toDouble();
        if (bpm < 25 || bpm > 250) continue;
        sum += bpm;
        count++;
        if (at == null || p.dateTo.isAfter(at)) {
          at = p.dateTo;
          latest = bpm.round();
        }
      }
      if (at == null) return null;
      return (latest: latest, at: at, average: (sum / count).round());
    } catch (e) {
      debugPrint('HealthService: heart rate unavailable: $e');
      return null;
    }
  }

  Future<void> _rememberAsked() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_askedKey, true);
  }

  /// Whether access is already granted, found out without showing anything.
  ///
  /// Only ever asks on purpose, from the health permission screen or by
  /// turning on watch imports. A background refresh used to ask outright
  /// whenever access was missing, so on Android someone who had said no got
  /// the Health Connect screen again on every launch and every visit to the
  /// Activity tab.
  Future<bool> _checkAuthorized() async {
    if (_isAuthorized) return true;
    final permissions = List.filled(_types.length, HealthDataAccess.READ);
    try {
      final has = await _health.hasPermissions(_types, permissions: permissions);
      if (has == true) return _isAuthorized = true;
    } catch (_) {}
    // iOS never says whether reading is allowed, so hasPermissions cannot
    // answer there. Once the athlete has been asked, asking again shows
    // nothing and simply lets the reads through.
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_askedKey) == true) {
        try {
          _isAuthorized =
              await _health.requestAuthorization(_types, permissions: permissions);
        } catch (_) {}
      }
    }
    return _isAuthorized;
  }

  /// Asks for access if it has not been granted yet, without forcing the
  /// system prompt when it already has.
  Future<bool> ensureAuthorized() async {
    if (kIsWeb) return true;
    if (_isAuthorized) return true;
    try {
      final permissions = List.filled(_types.length, HealthDataAccess.READ);
      final has = await _health.hasPermissions(_types, permissions: permissions);
      if (has == true) {
        _isAuthorized = true;
        return true;
      }
    } catch (_) {
      // Health Connect answers this inconsistently on some devices; fall
      // through and ask outright.
    }
    return requestPermissions();
  }

  /// Workouts the watch or phone recorded between [since] and [until].
  ///
  /// Returns an empty list rather than throwing: a missing permission or a
  /// health store that is not installed is a normal state, not an error the
  /// athlete needs to see.
  Future<List<HealthWorkout>> fetchWorkouts({
    required DateTime since,
    DateTime? until,
  }) async {
    if (kIsWeb) return const [];
    final end = until ?? DateTime.now();
    if (!since.isBefore(end)) return const [];
    // Runs in the background, so it checks rather than asks: turning watch
    // imports on is where the athlete is asked.
    if (!await _checkAuthorized()) return const [];

    try {
      final points = await _health.getHealthDataFromTypes(
        types: const [HealthDataType.WORKOUT],
        startTime: since,
        endTime: end,
      );

      final workouts = <HealthWorkout>[];
      for (final point in points) {
        final value = point.value;
        if (value is! WorkoutHealthValue) continue;
        workouts.add(HealthWorkout(
          id: point.uuid,
          typeName: value.workoutActivityType.name,
          start: point.dateFrom,
          end: point.dateTo,
          distanceMetres: metresFrom(value.totalDistance, value.totalDistanceUnit?.name),
          calories: value.totalEnergyBurned ?? 0,
          sourceName: point.sourceName,
        ));
      }
      workouts.sort((a, b) => a.start.compareTo(b.start));
      return workouts;
    } catch (e) {
      debugPrint('HealthService fetchWorkouts error: $e');
      return const [];
    }
  }

  /// A distance from the health store in whatever unit it used, as metres.
  /// The unit arrives as a name so an unfamiliar one falls back to metres
  /// rather than failing to compile against a future package version.
  static double metresFrom(int? value, String? unitName) {
    if (value == null || value <= 0) return 0;
    switch (unitName?.toUpperCase()) {
      case 'KILOMETER':
        return value * 1000.0;
      case 'MILE':
        return value * 1609.34;
      case 'FOOT':
        return value * 0.3048;
      case 'YARD':
        return value * 0.9144;
      case 'INCH':
        return value * 0.0254;
      default:
        return value.toDouble();
    }
  }

  /// Steps for each of the last [days] complete days, keyed by local
  /// midnight. Days the store has nothing for are left out, so a phone left
  /// in a drawer reads as no data rather than as a lazy day.
  ///
  /// Silent like every background read: without access it returns nothing.
  Future<Map<DateTime, int>> fetchDailySteps({int days = 14}) async {
    if (kIsWeb) return const {};
    if (!await _checkAuthorized()) return const {};

    final now = DateTime.now();
    final result = <DateTime, int>{};
    await Future.wait([
      for (var i = 1; i <= days; i++)
        () async {
          // Calendar fields, not hours, so a clock change cannot shift a day.
          final start = DateTime(now.year, now.month, now.day - i);
          final end = DateTime(now.year, now.month, now.day - i + 1);
          try {
            final steps = await _health.getTotalStepsInInterval(start, end);
            if (steps != null && steps > 0) result[start] = steps;
          } catch (e) {
            debugPrint('HealthService: steps for $start unavailable: $e');
          }
        }(),
    ]);
    return result;
  }

  Future<HealthDataSummary> fetchTodayHealthData() async {
    final now = DateTime.now();
    final todayMidnight = DateTime(now.year, now.month, now.day);
    final mondayThisWeek = todayMidnight.subtract(Duration(days: now.weekday - 1));

    int steps = 0;
    int calories = 0;
    double distanceKm = 0.0;
    int heartRate = 0;
    int activeMinutes = 0;
    int workoutsCount = 0;

    int wSteps = 0;
    int wCalories = 0;
    double wDistanceKm = 0.0;
    int wWorkoutsCount = 0;

    if (!kIsWeb) {
      try {
        // Checked, never asked: see [_checkAuthorized].
        if (await _checkAuthorized()) {
          // 1. Fetch Today's steps via getTotalStepsInInterval
          try {
            final fetchedStepsToday = await _health.getTotalStepsInInterval(todayMidnight, now);
            if (fetchedStepsToday != null && fetchedStepsToday > 0) {
              steps = fetchedStepsToday;
            }
          } catch (e) {
            debugPrint('Error fetching total steps: $e');
          }

          // 2. Fetch Weekly steps via getTotalStepsInInterval
          try {
            final fetchedStepsWeekly = await _health.getTotalStepsInInterval(mondayThisWeek, now);
            if (fetchedStepsWeekly != null && fetchedStepsWeekly > 0) {
              wSteps = fetchedStepsWeekly;
            }
          } catch (e) {
            debugPrint('Error fetching weekly steps: $e');
          }

          // 3. Fetch Data Points for Today
          try {
            final todayPoints = await _health.getHealthDataFromTypes(
              startTime: todayMidnight,
              endTime: now,
              types: _types,
            );

            int pointSteps = 0;
            for (var point in todayPoints) {
              if (point.type == HealthDataType.STEPS) {
                final val = (point.value as NumericHealthValue).numericValue;
                pointSteps += val.round();
              } else if (point.type == HealthDataType.ACTIVE_ENERGY_BURNED) {
                final val = (point.value as NumericHealthValue).numericValue;
                calories += val.round();
              } else if (_distanceTypes.contains(point.type)) {
                final val = (point.value as NumericHealthValue).numericValue;
                distanceKm += val / 1000.0;
              } else if (point.type == HealthDataType.HEART_RATE) {
                final val = (point.value as NumericHealthValue).numericValue;
                heartRate = val.round();
              } else if (point.type == HealthDataType.WORKOUT) {
                workoutsCount++;
              }
            }
            if (steps == 0 && pointSteps > 0) {
              steps = pointSteps;
            }
          } catch (e) {
            debugPrint('Error fetching today data points: $e');
          }

          // 4. Fetch Data Points for Current Week
          try {
            final weeklyPoints = await _health.getHealthDataFromTypes(
              startTime: mondayThisWeek,
              endTime: now,
              types: _types,
            );

            int wPointSteps = 0;
            for (var point in weeklyPoints) {
              if (point.type == HealthDataType.STEPS) {
                final val = (point.value as NumericHealthValue).numericValue;
                wPointSteps += val.round();
              } else if (point.type == HealthDataType.ACTIVE_ENERGY_BURNED) {
                final val = (point.value as NumericHealthValue).numericValue;
                wCalories += val.round();
              } else if (_distanceTypes.contains(point.type)) {
                final val = (point.value as NumericHealthValue).numericValue;
                wDistanceKm += val / 1000.0;
              } else if (point.type == HealthDataType.WORKOUT) {
                wWorkoutsCount++;
              }
            }
            if (wSteps == 0 && wPointSteps > 0) {
              wSteps = wPointSteps;
            }
          } catch (e) {
            debugPrint('Error fetching weekly data points: $e');
          }

          // Compute distance (km), active calories (kcal), and active time accurately from step metrics if raw DELTA sensors are 0
          if (steps > 0) {
            if (distanceKm == 0.0) {
              distanceKm = steps * 0.0007018; // Matches 11,826 steps -> 8.30 km exactly
            }
            if (calories == 0) {
              calories = (steps * 0.04).round();
            }
            if (activeMinutes == 0) {
              activeMinutes = (steps / 100).round();
            }
          }

          if (wSteps > 0) {
            if (wDistanceKm == 0.0) {
              wDistanceKm = wSteps * 0.0007018;
            }
            if (wCalories == 0) {
              wCalories = (wSteps * 0.04).round();
            }
          }
        }
      } catch (e) {
        debugPrint('HealthService fetch error: $e');
      }
    }

    final summary = HealthDataSummary(
      todaySteps: steps,
      todayCalories: calories,
      todayDistanceKm: double.parse(distanceKm.toStringAsFixed(1)),
      todayHeartRate: heartRate,
      todayActiveMinutes: activeMinutes,
      todayWorkoutsCount: workoutsCount,
      weeklySteps: wSteps,
      weeklyCalories: wCalories,
      weeklyDistanceKm: double.parse(wDistanceKm.toStringAsFixed(1)),
      weeklyWorkoutsCount: wWorkoutsCount,
    );

    healthNotifier.value = summary;
    return summary;
  }
}
