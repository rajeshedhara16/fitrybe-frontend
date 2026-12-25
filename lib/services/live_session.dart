import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/activity_kinds.dart';
import 'api_service.dart';
import 'calorie_estimator.dart';
import 'health_service.dart';
import 'location_tracker.dart';
import 'phone_store.dart';
import 'socket_service.dart';

/// Whether a running workout is solo or part of a Clique.
enum LiveMode { solo, clique }

/// A snapshot of the running workout for the screens to draw.
@immutable
class LiveSessionState {
  const LiveSessionState({
    this.isActive = false,
    this.isPaused = false,
    this.mode = LiveMode.solo,
    this.sessionId,
    this.activityType = 'Running',
    this.title = 'Workout',
    this.elapsed = Duration.zero,
    this.distanceKm = 0,
    this.calories = 0,
    this.heartRate = 0,
    this.locationWarning,
    this.locationDenial,
    this.goalType,
    this.goalProgress,
  });

  final bool isActive;
  final bool isPaused;
  final LiveMode mode;
  final String? sessionId;
  final String activityType;
  final String title;
  final Duration elapsed;
  final double distanceKm;
  final int calories;

  /// Zero means no reading, which screens show as `--` rather than inventing one.
  final int heartRate;

  /// Why distance is not moving, when location could not be used.
  final String? locationWarning;

  /// Set when the athlete can put that right in the phone's settings.
  final LocationDenial? locationDenial;

  /// The session's goal, when it has one: Distance, Duration or Calories.
  final String? goalType;

  /// How far through that goal this athlete is, where 1 is met. Null when the
  /// session has no goal.
  final double? goalProgress;

  bool get goalReached => goalProgress != null && goalProgress! >= 1;

  int get elapsedSeconds => elapsed.inSeconds;
}

/// What a finished workout measured, handed back for saving.
class LiveSessionSummary {
  const LiveSessionSummary({
    required this.mode,
    required this.sessionId,
    required this.activityType,
    required this.title,
    required this.elapsed,
    required this.distanceMetres,
    required this.calories,
    required this.route,
    required this.startedAt,
    required this.endedAt,
    this.averageHeartRate,
  });

  final LiveMode mode;
  final String? sessionId;
  final String activityType;
  final String title;
  final Duration elapsed;
  final double distanceMetres;
  final int calories;
  final List<Map<String, double>> route;
  final DateTime startedAt;

  /// When it stopped being recorded. A workout finished after a long pause
  /// ended when the pause began.
  final DateTime endedAt;

  /// From a watch, when one was measuring during the workout.
  final int? averageHeartRate;

  double get distanceKm => distanceMetres / 1000;
}

/// The one place a workout in progress lives.
///
/// It used to live inside the recording screen, so walking back to the feed
/// disposed the timer and the GPS tracker, and returning started a new workout
/// from zero. Keeping it here means a session survives navigation, a rebuild,
/// and the app being killed: the clock is derived from timestamps rather than
/// counted by a ticker, and the essentials are written to disk as they change.
class LiveSession {
  LiveSession._();
  static final LiveSession _instance = LiveSession._();
  factory LiveSession() => _instance;

  static const _key = 'fitrybe_live_session';
  static const _routeName = 'live_route';
  static const _finishedKey = 'fitrybe_finished_sessions';

  /// How many finished Cliques are remembered. Only enough to cover the ones
  /// an athlete might still have on screen.
  static const finishedMemory = 20;

  /// Telemetry is sent to the squad on this cadence while a Clique runs.
  static const telemetryInterval = Duration(seconds: 3);

  /// A workout nobody finished is given up on after this long, so a session
  /// left running overnight does not greet its owner still counting.
  static const staleAfter = Duration(hours: 12);

  /// How long a just-finished session refuses to start again. A screen rebuild
  /// or a lobby broadcast still in flight would otherwise start a second
  /// workout the moment the first one was saved.
  static const restartGuard = Duration(seconds: 30);

  /// Distance and route are written to disk no more often than this. A crash
  /// costs a few seconds of them at most.
  static const saveInterval = Duration(seconds: 5);

  /// How long without a usable fix before the athlete is told.
  static const weakSignalAfter = Duration(seconds: 30);

  static const _heartRateInterval = Duration(seconds: 30);

  /// Older than this, a reading is not what the heart is doing now.
  static const _heartRateFresh = Duration(minutes: 5);

  /// Overridable so the clock can be tested without waiting for real time.
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  final ValueNotifier<LiveSessionState> notifier =
      ValueNotifier<LiveSessionState>(const LiveSessionState());

  final LocationTracker tracker = LocationTracker(now: () => clock());

  Timer? _ticker;
  Timer? _telemetry;

  LiveMode _mode = LiveMode.solo;
  String? _sessionId;
  String _activityType = 'Running';
  String _title = 'Workout';
  DateTime? _startedAt;
  DateTime? _pausedAt;
  Duration _pausedTotal = Duration.zero;

  /// Distance measured before the app was last killed. The tracker starts from
  /// zero each run, so the total is this plus whatever it has measured since.
  double _baseDistanceMetres = 0;
  String? _locationWarning;
  LocationDenial? _locationDenial;
  bool _startingGps = false;
  DateTime? _lastSaveAt;

  /// How many of the tracker's points are already on disk.
  int _routeSaved = 0;
  bool _isFinishing = false;

  /// Goes up as each workout starts and ends, so that setting one up, which
  /// takes a moment, notices when it has already been stopped.
  int _workout = 0;

  int _heartRate = 0;
  int? _averageHeartRate;
  DateTime? _heartRateAskedAt;
  String? _goalType;
  double? _goalTarget;
  String? _lastFinishedSessionId;
  DateTime? _lastFinishedAt;

  /// Cliques this athlete has already finished, kept on disk. A session screen
  /// reopened after a failed save still knows they are done, rather than
  /// offering to record the workout all over again.
  final List<String> _finishedSessions = [];
  bool _finishedLoaded = false;

  final Set<LiveMode> _openViews = {};

  /// Whether the screen for the running workout is open, so the return banner
  /// knows to stay out of the way. The recorder being open says nothing about
  /// a Clique: it used to count, and a Clique then never ended by itself.
  bool get isViewOpen => _openViews.contains(_mode);

  /// Called by a recording screen as it opens and closes. That happens while
  /// the app is building, so listeners hear about it just after.
  void setViewOpen(LiveMode mode, bool open) {
    if (open ? _openViews.add(mode) : _openViews.remove(mode)) {
      scheduleMicrotask(_publish);
    }
  }

  /// Whether this athlete has already finished that Clique.
  bool hasFinished(String? sessionId) =>
      sessionId != null && _finishedSessions.contains(sessionId);

  /// Reads the finished list off disk. Safe to call repeatedly.
  Future<void> loadFinished() async {
    if (_finishedLoaded) return;
    _finishedLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _finishedSessions
        ..clear()
        ..addAll(prefs.getStringList(_finishedKey) ?? const []);
    } catch (e) {
      debugPrint('LiveSession finished-list read error: $e');
    }
  }

  LiveSessionState get state => notifier.value;
  bool get isActive => state.isActive;
  bool get isPaused => state.isPaused;
  String? get sessionId => _sessionId;
  LiveMode get mode => _mode;

  /// How long the athlete has been going, excluding any time paused. Derived
  /// from timestamps, so backgrounding the app cannot make it drift.
  Duration get elapsed {
    final start = _startedAt;
    if (start == null) return Duration.zero;
    final pausedNow = _pausedAt == null ? Duration.zero : clock().difference(_pausedAt!);
    final total = clock().difference(start) - _pausedTotal - pausedNow;
    return total.isNegative ? Duration.zero : total;
  }

  double get distanceMetres => _baseDistanceMetres + tracker.distanceMeters;

  /// Whether this workout is measured in distance. Yoga or boxing is not: it
  /// gets no GPS, and its calories come from time rather than ground covered.
  bool get tracksDistance => ActivityKinds.tracksDistance(_activityType);

  /// The goal's kind (Distance, Duration or Calories), or null without one.
  String? get goalType => _goalType;

  /// The goal's target, in the goal's own unit (km, minutes or kcal).
  double? get goalTarget => _goalTarget;

  /// Active calories for [time] spent on this workout.
  int _caloriesFor(Duration time) => CalorieEstimator.estimate(
        activity: _activityType,
        elapsedSeconds: time.inSeconds,
        distanceKm: distanceMetres / 1000,
        // A football game shows distance but burns by time; only travel
        // (running, cycling) is costed by the ground covered.
        tracksDistance: ActivityKinds.caloriesFromDistance(_activityType),
      );

  /// Begins a workout. Starting while one is already running does nothing, so
  /// a stray tap cannot wipe a session in progress.
  Future<void> start({
    required LiveMode mode,
    String? sessionId,
    required String activityType,
    String title = 'Workout',
    String? goalType,
    double? goalTarget,
  }) async {
    if (isActive || _isFinishing) return;

    // The one just saved does not come straight back.
    if (sessionId != null &&
        sessionId == _lastFinishedSessionId &&
        _lastFinishedAt != null &&
        clock().difference(_lastFinishedAt!) < restartGuard) {
      return;
    }

    _goalType = goalType;
    _goalTarget = goalTarget;

    final workout = ++_workout;
    _mode = mode;
    _sessionId = sessionId;
    _activityType = activityType;
    _title = title;
    _startedAt = clock();
    _pausedAt = null;
    _pausedTotal = Duration.zero;
    _baseDistanceMetres = 0;
    _resetReadings();
    tracker.reset();

    _publish();
    _startTicker();
    await PhoneStore.delete(_routeName);
    await _save();
    if (workout != _workout) return;
    _startTelemetry();
    await _beginTracking();
  }

  /// Sets the goal after the fact, for a session whose details arrive from the
  /// server once it is already running.
  void updateGoal({String? type, double? target}) {
    if (_goalType == type && _goalTarget == target) return;
    _goalType = type;
    _goalTarget = target;
    _publish();
    _save();
  }

  /// How far through the goal this athlete is, or null without one.
  double? get goalProgress {
    final target = _goalTarget;
    final type = _goalType;
    if (type == null || target == null || target <= 0) return null;

    final km = distanceMetres / 1000;
    final current = switch (type) {
      'Duration' => elapsed.inSeconds / 60.0,
      'Calories' => _caloriesFor(elapsed).toDouble(),
      _ => km,
    };
    return current / target;
  }

  /// Whether the goal has been met.
  bool get goalReached => (goalProgress ?? 0) >= 1;

  /// Pauses or resumes. Pausing stops the clock and the distance together, so
  /// a coffee stop costs neither.
  void togglePause() {
    if (!isActive) return;
    if (_pausedAt == null) {
      _pausedAt = clock();
      tracker.isPaused = true;
    } else {
      _pausedTotal += clock().difference(_pausedAt!);
      _pausedAt = null;
      tracker.isPaused = false;
    }
    _publish();
    _save();
  }

  /// Ends the workout and hands back what it measured. The session is cleared,
  /// so the caller must save the summary it is given.
  ///
  /// [maxElapsed] caps the time recorded. A 1-minute goal noticed a few
  /// seconds late, because the phone was busy or the app was in the
  /// background, is still saved as 1 minute.
  ///
  /// [keep] is given the summary before the workout is cleared off the phone,
  /// so there is no moment in which being killed would lose it.
  Future<LiveSessionSummary?> finish({
    Duration? maxElapsed,
    Future<void> Function(LiveSessionSummary summary)? keep,
  }) async {
    if (!isActive || _isFinishing) return null;
    _isFinishing = true;
    try {
      return await _finish(maxElapsed, keep);
    } finally {
      _isFinishing = false;
    }
  }

  Future<LiveSessionSummary> _finish(
    Duration? maxElapsed,
    Future<void> Function(LiveSessionSummary summary)? keep,
  ) async {

    var time = elapsed;
    if (maxElapsed != null && time > maxElapsed) time = maxElapsed;

    final summary = LiveSessionSummary(
      mode: _mode,
      sessionId: _sessionId,
      activityType: _activityType,
      title: _title,
      elapsed: time,
      distanceMetres: distanceMetres,
      calories: _caloriesFor(time),
      route: tracker.routeAsJson(),
      startedAt: _startedAt!,
      endedAt: _startedAt!.add(_pausedTotal + time),
      averageHeartRate: _averageHeartRate,
    );
    await keep?.call(summary);

    _lastFinishedSessionId = _sessionId;
    _lastFinishedAt = clock();
    await _rememberFinished(_sessionId);
    await _stopEverything();
    return summary;
  }

  /// Drops the workout without saving it, for a session that was abandoned.
  Future<void> discard() async {
    if (_isFinishing) return;
    _isFinishing = true;
    try {
      await _stopEverything();
    } finally {
      _isFinishing = false;
    }
  }

  Future<void> _stopEverything() async {
    _workout++;
    _ticker?.cancel();
    _ticker = null;
    _telemetry?.cancel();
    _telemetry = null;
    tracker.stop();

    _startedAt = null;
    _pausedAt = null;
    _pausedTotal = Duration.zero;
    _baseDistanceMetres = 0;
    _sessionId = null;
    _resetReadings();
    _goalType = null;
    _goalTarget = null;

    notifier.value = const LiveSessionState();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (e) {
      debugPrint('LiveSession clear error: $e');
    }
    await PhoneStore.delete(_routeName);
  }

  void _resetReadings() {
    _locationWarning = null;
    _locationDenial = null;
    _lastSaveAt = null;
    _routeSaved = 0;
    _heartRate = 0;
    _averageHeartRate = null;
    _heartRateAskedAt = null;
  }

  /// Picks a workout back up after the app was killed mid-session.
  ///
  /// The clock continues from the stored start time. Distance measured before
  /// the restart is kept as a baseline, and the route up to then is put back.
  Future<void> restore() async {
    if (isActive) return;
    await loadFinished();
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return;

      final data = jsonDecode(raw) as Map<String, dynamic>;
      final startedAt = DateTime.tryParse('${data['startedAt']}');
      if (startedAt == null) {
        await prefs.remove(_key);
        return;
      }

      // A workout nobody ever finished is not resumed days later.
      if (clock().difference(startedAt) > staleAfter) {
        await prefs.remove(_key);
        return;
      }

      final mode = '${data['mode']}' == 'clique' ? LiveMode.clique : LiveMode.solo;
      final storedSessionId = data['sessionId'] as String?;

      // A Clique that has since been finished, cancelled or deleted leaves
      // nothing to record against, so the stored session goes with it. An
      // unanswerable check leaves the session alone.
      if (mode == LiveMode.clique && storedSessionId != null) {
        final stillRunning = await ApiService.cliqueStillRunning(storedSessionId);
        if (stillRunning == false) {
          await prefs.remove(_key);
          return;
        }
      }

      // Checking on the Clique took a moment; one may have been started since.
      if (isActive) return;
      final route = _parseRoute(await PhoneStore.read(_routeName));
      if (isActive) return;

      _workout++;
      _mode = mode;
      _sessionId = storedSessionId;
      _activityType = '${data['activityType'] ?? 'Running'}';
      _title = '${data['title'] ?? 'Workout'}';
      _startedAt = startedAt;
      _pausedTotal = Duration(milliseconds: (data['pausedMs'] as num?)?.toInt() ?? 0);
      final pausedAt = DateTime.tryParse('${data['pausedAt']}');
      _pausedAt = pausedAt;
      _baseDistanceMetres = (data['distance'] as num?)?.toDouble() ?? 0;
      _goalType = data['goalType'] as String?;
      _goalTarget = (data['goalTarget'] as num?)?.toDouble();

      _resetReadings();
      tracker.reset();
      tracker.restoreRoute(route);
      _routeSaved = route.length;
      tracker.isPaused = _pausedAt != null;

      _publish();
      _startTicker();
      _startTelemetry();
      await _beginTracking();
    } catch (e) {
      debugPrint('LiveSession restore error: $e');
    }
  }

  // ── internals ────────────────────────────────────────────────────────────

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
  }

  void _onTick() {
    _publish();
    if (tracksDistance && _locationWarning != null && (_ticker?.tick ?? 0) % 5 == 0) {
      _retryTracking();
    }
    if (tracksDistance && _pausedAt == null) _saveIfDue();
    _refreshHeartRate();
  }

  /// Location was off or refused when it was last needed. Once the athlete has
  /// put that right the GPS is picked up again without being asked. Only with
  /// the app in front, as Android refuses to start it from the background.
  Future<void> _retryTracking() async {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    if (_startingGps || !await LocationTracker.canTrack()) return;
    if (isActive && !_startingGps) await _beginTracking();
  }

  Future<void> _refreshHeartRate() async {
    final start = _startedAt;
    if (start == null) return;
    final now = clock();
    final asked = _heartRateAskedAt;
    if (asked != null && now.difference(asked) < _heartRateInterval) return;
    _heartRateAskedAt = now;
    final reading = await HealthService().heartRateSince(start);
    if (_startedAt != start) return; // that workout is over
    _averageHeartRate = reading?.average ?? _averageHeartRate;
    _heartRate = reading != null && now.difference(reading.at) <= _heartRateFresh
        ? reading.latest
        : 0;
  }

  void _startTelemetry() {
    _telemetry?.cancel();
    if (_mode != LiveMode.clique || _sessionId == null) return;
    _telemetry = Timer.periodic(telemetryInterval, (_) => _broadcast());
  }

  Future<void> _beginTracking() async {
    // Nothing to measure for a workout that goes nowhere, so the GPS stays off
    // and no location prompt or warning appears for yoga or a gym session.
    if (!tracksDistance) return;
    _startingGps = true;
    tracker.maxSpeed = ActivityKinds.maxSpeed(_activityType);
    try {
      await tracker.start(
        onUpdate: () {
          _locationWarning = null;
          _locationDenial = null;
          _publish();
          _saveIfDue();
        },
        onProblem: _onLocationProblem,
      );
      if (tracker.isTracking) {
        _locationWarning = null;
        _locationDenial = null;
        _publish();
      }
    } catch (e) {
      if (isActive) _onLocationProblem(e);
    } finally {
      _startingGps = false;
    }
  }

  void _onLocationProblem(Object error) {
    debugPrint('LiveSession GPS error: $error');
    _locationDenial = LocationTracker.denialFor(error);
    _locationWarning = _locationDenial == null
        ? 'GPS stopped working. Distance is not being measured.'
        : LocationDeniedException(_locationDenial!).message;
    _publish();
  }

  /// What to tell the athlete about the GPS, or null while it is working.
  String? get _gpsNote {
    if (_locationWarning != null) return _locationWarning;
    if (!tracksDistance || !tracker.isTracking || _pausedAt != null) return null;
    if (tracker.isReducedAccuracy) {
      return 'Turn on precise location in Settings to measure your distance.';
    }
    final last = tracker.lastGoodFixAt;
    if (last == null) return 'Finding your GPS signal…';
    return clock().difference(last) > weakSignalAfter
        ? 'GPS signal is weak. Distance catches up when it returns.'
        : null;
  }


  void _broadcast() {
    final id = _sessionId;
    if (id == null || !isActive || isPaused) return;
    final position = tracker.lastPosition;
    SocketService().emit('clique:telemetry', {
      'sessionId': id,
      if (position != null) 'lat': position.latitude,
      if (position != null) 'lng': position.longitude,
      'distance': distanceMetres,
      'calories': state.calories,
      'duration': elapsed.inSeconds,
      'pace': paceMinPerKm ?? 0,
    });
  }

  /// Minutes per kilometre so far, or null before anything has been covered.
  double? get paceMinPerKm {
    final km = distanceMetres / 1000;
    if (km <= 0) return null;
    return (elapsed.inSeconds / 60) / km;
  }

  void _publish() {
    final km = distanceMetres / 1000;
    notifier.value = LiveSessionState(
      isActive: _startedAt != null,
      isPaused: _pausedAt != null,
      mode: _mode,
      sessionId: _sessionId,
      activityType: _activityType,
      title: _title,
      elapsed: elapsed,
      distanceKm: km,
      calories: _caloriesFor(elapsed),
      heartRate: _heartRate,
      locationWarning: _gpsNote,
      locationDenial: _locationDenial ??
          (tracker.isReducedAccuracy ? LocationDenial.permissionDenied : null),
      goalType: _goalType,
      goalProgress: goalProgress,
    );
  }

  /// Keeps a finished session on disk, newest last, trimmed to the few that
  /// could still be on screen.
  Future<void> _rememberFinished(String? sessionId) async {
    if (sessionId == null) return;
    await loadFinished();
    _finishedSessions
      ..remove(sessionId)
      ..add(sessionId);
    while (_finishedSessions.length > finishedMemory) {
      _finishedSessions.removeAt(0);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_finishedKey, _finishedSessions);
    } catch (e) {
      debugPrint('LiveSession finished-list save error: $e');
    }
  }

  void _saveIfDue() {
    final last = _lastSaveAt;
    if (last != null && clock().difference(last) < saveInterval) return;
    _save();
  }

  /// Adds the points traced since the last save to the ones on disk.
  void _saveRoute() {
    final route = tracker.route;
    // A bad first reading that was thrown away can leave fewer than before.
    if (route.length <= _routeSaved) return;
    final fresh = route
        .skip(_routeSaved)
        .map((p) => '${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}\n')
        .join();
    _routeSaved = route.length;
    PhoneStore.append(_routeName, fresh);
  }

  static List<LatLng> _parseRoute(String? text) {
    final points = <LatLng>[];
    for (final line in (text ?? '').split('\n')) {
      final parts = line.split(',');
      if (parts.length != 2) continue;
      final lat = double.tryParse(parts[0]), lng = double.tryParse(parts[1]);
      if (lat == null || lng == null || lat.abs() > 90 || lng.abs() > 180) continue;
      points.add(LatLng(lat, lng));
    }
    return points;
  }

  Future<void> _save() async {
    final start = _startedAt;
    if (start == null) return;
    _lastSaveAt = clock();
    _saveRoute();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode({
          'mode': _mode == LiveMode.clique ? 'clique' : 'solo',
          'sessionId': _sessionId,
          'activityType': _activityType,
          'title': _title,
          'startedAt': start.toIso8601String(),
          'pausedAt': _pausedAt?.toIso8601String(),
          'pausedMs': _pausedTotal.inMilliseconds,
          'distance': distanceMetres,
          'goalType': _goalType,
          'goalTarget': _goalTarget,
        }),
      );
    } catch (e) {
      debugPrint('LiveSession save error: $e');
    }
  }
}
