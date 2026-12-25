import 'dart:async';
import 'dart:math';

import 'package:geolocator/geolocator.dart';

const _metresPerDegree = 111320.0;

/// A position so many metres north and east of a fixed spot.
Position gpsFix(
  double north, {
  double east = 0,
  double accuracy = 5,
  double speed = 0,
  required DateTime at,
}) =>
    Position(
      latitude: 12 + north / _metresPerDegree,
      longitude: 77 + east / (_metresPerDegree * cos(12 * pi / 180)),
      timestamp: at,
      accuracy: accuracy,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: speed,
      speedAccuracy: 0,
    );

/// Stands in for the phone's GPS.
class FakeGps extends GeolocatorPlatform {
  final StreamController<Position> _fixes = StreamController.broadcast(sync: true);

  bool isServiceOn = true;
  LocationPermission permission = LocationPermission.whileInUse;

  /// Set to hold up the permission question until it completes.
  Completer<void>? asking;

  bool get isOn => _fixes.hasListener;

  void send(Position fix) => _fixes.add(fix);
  void fail(Object error) => _fixes.addError(error);

  @override
  Future<bool> isLocationServiceEnabled() async => isServiceOn;

  @override
  Future<LocationPermission> checkPermission() async {
    await asking?.future;
    return permission;
  }

  @override
  Future<LocationPermission> requestPermission() async => permission;

  @override
  Future<LocationAccuracyStatus> getLocationAccuracy() async =>
      LocationAccuracyStatus.precise;

  /// Never answers, like a phone indoors.
  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) =>
      Completer<Position>().future;

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      _fixes.stream;
}
