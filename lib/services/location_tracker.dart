import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

/// Why a tracking session could not start.
enum LocationDenial {
  serviceDisabled,
  permissionDenied,
  permissionDeniedForever,
}

class LocationDeniedException implements Exception {
  final LocationDenial reason;
  const LocationDeniedException(this.reason);

  String get message {
    switch (reason) {
      case LocationDenial.serviceDisabled:
        return 'Turn on location services to track distance for this workout.';
      case LocationDenial.permissionDenied:
        return 'Fitrybe needs location access to measure your distance.';
      case LocationDenial.permissionDeniedForever:
        return 'Location access is blocked. Enable it in Settings to track distance.';
    }
  }

  @override
  String toString() => message;
}

/// Measures one workout's distance and route from the device GPS.
///
/// This is the only place distance is produced. Screens read [distanceKm] and
/// [route] instead of deriving movement from elapsed time, so what gets saved
/// to the backend is what the device actually observed.
///
/// Raw GPS wanders by several metres while the phone lies still, and now and
/// then jumps a street away. Adding every wobble up turned ten minutes of
/// standing around into hundreds of metres. So distance is measured from the
/// last counted spot, the anchor, and only once the athlete is further from it
/// than the reading could be wrong by. Nothing is lost by waiting: the whole
/// stretch from the anchor is counted when it is.
class LocationTracker {
  LocationTracker({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;

  /// Fixes less precise than this are dropped. A 100 m-accuracy reading can
  /// otherwise teleport the athlete across a block while they stand still.
  static const double maxAccuracyMetres = 25;

  /// The phone measures speed separately from position, and it reads close to
  /// zero when nobody is moving. Above this the athlete is on the go.
  static const double _movingSpeed = 0.5;

  /// How many fixes in a row have to agree on a new place before it is
  /// believed over the anchor.
  static const int _agreeingFixes = 4;

  /// The fastest this activity can go, in metres per second. A step that would
  /// need more is a GPS jump rather than distance.
  double maxSpeed = 12;

  StreamSubscription<Position>? _sub;

  /// Goes up on every start and stop. A start still waiting for permission
  /// when the workout ends sees that it is out of date and gives up, rather
  /// than leaving the GPS on with nothing recording.
  int _run = 0;

  final List<LatLng> _route = [];
  Position? _anchor;
  DateTime? _anchorSeenAt;
  final List<Position> _jumps = [];
  LatLng? _here;
  DateTime? _lastGoodFixAt;
  bool _isReduced = false;
  double _distanceMeters = 0;
  bool _isPaused = false;

  double get distanceMeters => _distanceMeters;
  double get distanceKm => _distanceMeters / 1000;
  List<LatLng> get route => List.unmodifiable(_route);
  int get routeLength => _route.length;

  /// Where the athlete is now, which can be a little ahead of [route].
  LatLng? get lastPosition => _here ?? (_route.isEmpty ? null : _route.last);
  bool get isTracking => _sub != null;

  /// When a usable fix last arrived, or null before the first.
  DateTime? get lastGoodFixAt => _lastGoodFixAt;

  /// The athlete shared only an approximate location, which is far too rough
  /// to measure a workout with.
  bool get isReducedAccuracy => _isReduced;

  /// Pausing drops the anchor, so ground covered while paused is not counted
  /// as a single huge step when tracking resumes.
  set isPaused(bool value) {
    _isPaused = value;
    if (value) _dropAnchor();
  }

  void _dropAnchor() {
    _anchor = null;
    _anchorSeenAt = null;
    _jumps.clear();
  }

  /// Throws [LocationDeniedException] when location cannot be used.
  static Future<void> ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const LocationDeniedException(LocationDenial.serviceDisabled);
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever) {
      throw const LocationDeniedException(
          LocationDenial.permissionDeniedForever);
    }
    if (permission == LocationPermission.denied) {
      throw const LocationDeniedException(LocationDenial.permissionDenied);
    }
  }

  /// Whether tracking could start right now, found out without asking the
  /// athlete anything.
  static Future<bool> canTrack() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return false;
      final permission = await Geolocator.checkPermission();
      return permission == LocationPermission.always ||
          permission == LocationPermission.whileInUse;
    } catch (_) {
      return false;
    }
  }

  /// Opens the settings page that fixes [reason].
  static Future<void> openSettingsFor(LocationDenial reason) async {
    try {
      if (reason == LocationDenial.serviceDisabled) {
        await Geolocator.openLocationSettings();
      } else {
        await Geolocator.openAppSettings();
      }
    } catch (e) {
      debugPrint('LocationTracker: could not open settings: $e');
    }
  }

  /// What a failure of the location stream means for the athlete, or null for
  /// one they can do nothing about.
  static LocationDenial? denialFor(Object error) => switch (error) {
        LocationDeniedException(:final reason) => reason,
        LocationServiceDisabledException() => LocationDenial.serviceDisabled,
        PermissionDeniedException() => LocationDenial.permissionDenied,
        _ => null,
      };

  /// Settings for the live tracking stream.
  ///
  /// A workout outlives the screen being visible, so Android runs the fix
  /// stream inside a foreground service and iOS is allowed to deliver updates
  /// in the background. Without this, locking the phone mid-run silently
  /// stopped the trace and the saved distance came up short.
  static LocationSettings _streamSettings() {
    if (kIsWeb) {
      return const LocationSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 0,
      );
    }

    if (Platform.isAndroid) {
      return AndroidSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 0,
        // A foreground service keeps fixes coming while the app is backgrounded
        // without needing the ACCESS_BACKGROUND_LOCATION permission.
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Fitrybe is tracking your workout',
          notificationText: 'Distance and route are being recorded.',
          notificationChannelName: 'Workout tracking',
          enableWakeLock: true,
          setOngoing: true,
        ),
      );
    }

    if (Platform.isIOS || Platform.isMacOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.best,
        activityType: ActivityType.fitness,
        distanceFilter: 0,
        // iOS would otherwise pause updates when it decides the athlete has
        // stopped moving, which truncates the trace on a long rest.
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: true,
        allowBackgroundLocationUpdates: true,
      );
    }

    return const LocationSettings(
      accuracy: LocationAccuracy.best,
      distanceFilter: 0,
    );
  }

  /// Best-effort single fix, used to centre a map before recording starts.
  static Future<LatLng?> currentFix() async {
    try {
      await ensurePermission();
      final position = await Geolocator.getCurrentPosition(
        locationSettings:
            const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      return LatLng(position.latitude, position.longitude);
    } catch (_) {
      return null;
    }
  }

  /// Turns the GPS on. What has been measured so far is kept, and so is a
  /// pause, so this also serves to pick tracking up again.
  ///
  /// It listens straight away instead of waiting for a first position: indoors
  /// that can take minutes, and nothing was measured until it came. [onUpdate]
  /// fires on every usable fix, and [onProblem] when the phone stops providing
  /// them.
  Future<void> start({
    required void Function() onUpdate,
    void Function(Object error)? onProblem,
  }) async {
    final run = ++_run;
    await _cancel();
    await ensurePermission();
    if (run != _run) return;
    try {
      _isReduced = await Geolocator.getLocationAccuracy() ==
          LocationAccuracyStatus.reduced;
    } catch (_) {
      _isReduced = false; // Not every platform can say.
    }
    if (run != _run) return;

    _sub = Geolocator.getPositionStream(
      locationSettings: _streamSettings(),
    ).listen(
      (position) {
        if (run != _run) return;
        if (_take(position)) onUpdate();
      },
      onError: (Object error) {
        if (run == _run) onProblem?.call(error);
      },
      onDone: () {
        if (run == _run) _sub = null;
      },
    );
  }

  /// Works one fix into the workout. False when it was too rough to use.
  bool _take(Position fix) {
    if (fix.accuracy > maxAccuracyMetres) return false;
    final now = _now();
    _lastGoodFixAt = now;
    _isReduced = false;
    _here = LatLng(fix.latitude, fix.longitude);
    if (_isPaused) return true;

    final anchor = _anchor;
    if (anchor == null) {
      _setAnchor(fix, now);
      return true;
    }

    final byGps = fix.timestamp.difference(anchor.timestamp);
    final byPhone = now.difference(_anchorSeenAt ?? now);
    // Phones often answer first with a position remembered from hours ago.
    // It is where the athlete was, not where this workout began.
    if (_route.length == 1 && byGps - byPhone > const Duration(seconds: 10)) {
      _route.clear();
      _setAnchor(fix, now);
      return true;
    }

    final metres = _between(anchor, fix);
    final moving = fix.speed >= _movingSpeed;
    final enough = moving
        ? math.max(8.0, fix.accuracy)
        : math.max(12.0, fix.accuracy * 2.5);
    if (metres < enough) {
      _jumps.clear();
      return true;
    }

    if (!_isPossible(metres, byGps, fix.accuracy)) {
      _rethinkAnchor(fix, now);
      return true;
    }

    _distanceMeters += metres;
    _setAnchor(fix, now);
    return true;
  }

  /// A step too fast to be real. One on its own is ignored. Several in a row
  /// that agree with each other mean the anchor was the bad reading, so the
  /// workout carries on from the new place without counting the jump.
  void _rethinkAnchor(Position fix, DateTime now) {
    final last = _jumps.isEmpty ? null : _jumps.last;
    if (last != null &&
        !_isPossible(_between(last, fix),
            fix.timestamp.difference(last.timestamp), fix.accuracy)) {
      _jumps.clear();
    }
    _jumps.add(fix);
    if (_jumps.length < _agreeingFixes) return;
    if (_route.length == 1) _route.clear();
    _setAnchor(fix, now);
  }

  bool _isPossible(double metres, Duration time, double accuracy) {
    final seconds = math.max(1.0, time.inMilliseconds / 1000);
    return metres - accuracy <= maxSpeed * seconds;
  }

  static double _between(Position a, Position b) => Geolocator.distanceBetween(
      a.latitude, a.longitude, b.latitude, b.longitude);

  void _setAnchor(Position fix, DateTime now) {
    _anchor = fix;
    _anchorSeenAt = now;
    _jumps.clear();
    _route.add(LatLng(fix.latitude, fix.longitude));
  }

  Future<void> stop() {
    _run++;
    return _cancel();
  }

  Future<void> _cancel() async {
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
  }

  void reset() {
    _route.clear();
    _dropAnchor();
    _here = null;
    _lastGoodFixAt = null;
    _isReduced = false;
    _distanceMeters = 0;
    _isPaused = false;
  }

  /// Puts back the route traced before the app was killed.
  void restoreRoute(List<LatLng> points) => _route.insertAll(0, points);

  /// Route in the shape the backend stores in `Activity.routeData`. Six
  /// decimals is a tenth of a metre.
  List<Map<String, double>> routeAsJson() => [
        for (final p in _route)
          {'lat': _rounded(p.latitude), 'lng': _rounded(p.longitude)},
      ];

  static double _rounded(double degrees) => (degrees * 1e6).round() / 1e6;
}
