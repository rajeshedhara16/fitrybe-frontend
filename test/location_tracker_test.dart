import 'dart:async';
import 'dart:math';

import 'package:fitrybe/services/location_tracker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

import 'support/fake_gps.dart';

/// Distance has to be what was covered: nothing while standing still, nothing
/// from a GPS jump, and nothing missing from a real run.
void main() {
  late FakeGps gps;
  late DateTime now;
  late LocationTracker tracker;

  setUp(() {
    GeolocatorPlatform.instance = gps = FakeGps();
    now = DateTime(2026, 10, 6, 7);
    tracker = LocationTracker(now: () => now);
  });
  tearDown(() => tracker.stop());

  void send(double north,
      {double east = 0, double accuracy = 5, double speed = 0, int seconds = 1}) {
    now = now.add(Duration(seconds: seconds));
    gps.send(gpsFix(north, east: east, accuracy: accuracy, speed: speed, at: now));
  }

  /// GPS error as phones have it: it wanders slowly instead of jumping about.
  double Function() wander(int seed, double metres) {
    final random = Random(seed);
    var at = 0.0;
    return () {
      final step = sqrt(-2 * log(1 - random.nextDouble())) *
          cos(2 * pi * random.nextDouble());
      return at = at * 0.95 + step * metres * 0.31;
    };
  }

  test('measures from the first usable fix, without waiting for a position', () async {
    await tracker.start(onUpdate: () {});
    for (var i = 0; i <= 20; i++) {
      send(i * 10.0, speed: 3, seconds: 3);
    }
    expect(tracker.distanceMeters, closeTo(200, 1));
  });

  for (final metres in [2.0, 3.0, 5.0]) {
    test('standing still for ten minutes adds nothing, GPS off by $metres m', () async {
      var worst = 0.0;
      for (var seed = 0; seed < 20; seed++) {
        tracker.reset();
        await tracker.start(onUpdate: () {});
        final north = wander(seed, metres), east = wander(seed + 100, metres);
        for (var i = 0; i < 600; i++) {
          send(north(), east: east(), accuracy: metres * 2);
        }
        worst = max(worst, tracker.distanceMeters);
      }
      // It was 120 to 680 m.
      expect(worst, lessThan(30));
    });
  }

  for (final (name, pace, metres) in [
    ('a run', 3.0, 3.0),
    ('a slow walk', 1.1, 3.0),
    ('a run between tall buildings', 3.0, 7.0),
  ]) {
    test('$name comes out within a few percent', () async {
      await tracker.start(onUpdate: () {});
      final north = wander(1, metres), east = wander(2, metres);
      for (var i = 0; i < 1800; i++) {
        send(i * pace + north(), east: east(), accuracy: metres * 2, speed: pace);
      }
      final real = 1800 * pace;
      expect(tracker.distanceMeters, inInclusiveRange(real * 0.97, real * 1.06));
    });
  }

  test('a phone that never reports speed still measures a walk', () async {
    await tracker.start(onUpdate: () {});
    for (var i = 0; i < 600; i++) {
      send(i * 1.4, accuracy: 6);
    }
    expect(tracker.distanceMeters, closeTo(840, 20));
  });

  test('one wild reading is ignored', () async {
    await tracker.start(onUpdate: () {});
    send(0);
    send(3000);
    send(1);
    expect(tracker.distanceMeters, 0);
    expect(tracker.routeLength, 1);
  });

  test('a wrong first fix is moved, not run', () async {
    await tracker.start(onUpdate: () {});
    send(800);
    for (var i = 0; i < 30; i++) {
      send(i * 3.0, speed: 3);
    }
    expect(tracker.distanceMeters, inInclusiveRange(60, 90));
    expect(tracker.route.first.latitude, lessThan(12 + 100 / 111320));
  });

  test('a position remembered from hours ago is not where the run began', () async {
    await tracker.start(onUpdate: () {});
    gps.send(gpsFix(5000, at: now.subtract(const Duration(hours: 3))));
    send(0);
    send(12, speed: 3, seconds: 4);
    expect(tracker.distanceMeters, closeTo(12, 0.5));
    expect(tracker.routeLength, 2);
  });

  test('a rough fix is never used', () async {
    await tracker.start(onUpdate: () {});
    send(0, accuracy: 1000);
    expect(tracker.lastGoodFixAt, isNull);
    expect(tracker.routeLength, 0);
  });

  test('ground covered in a tunnel is counted when the signal returns', () async {
    await tracker.start(onUpdate: () {});
    send(0, speed: 3);
    send(200, speed: 3, seconds: 65);
    expect(tracker.distanceMeters, closeTo(200, 1));
  });

  test('a fast descent counts on a bike and not on foot', () async {
    for (final (limit, expected) in [(35.0, 2000.0), (12.0, 0.0)]) {
      tracker.reset();
      tracker.maxSpeed = limit;
      await tracker.start(onUpdate: () {});
      for (var i = 0; i <= 100; i++) {
        send(i * 20.0, speed: 20);
      }
      expect(tracker.distanceMeters, closeTo(expected, 25));
    }
  });

  test('ground covered while paused is not counted', () async {
    await tracker.start(onUpdate: () {});
    send(0);
    send(20, speed: 3, seconds: 6);
    tracker.isPaused = true;
    send(500, speed: 3, seconds: 160);
    tracker.isPaused = false;
    send(505, speed: 3);
    send(525, speed: 3, seconds: 6);
    expect(tracker.distanceMeters, closeTo(40, 1));
  });

  test('stopping while permission is being asked leaves the GPS off', () async {
    gps.asking = Completer();
    final starting = tracker.start(onUpdate: () {});
    await tracker.stop();
    gps.asking!.complete();
    await starting;
    expect(gps.isOn, isFalse);
  });

  test('location being switched off is reported, and fixes are still welcome', () async {
    final problems = <Object>[];
    await tracker.start(onUpdate: () {}, onProblem: problems.add);
    send(0);
    gps.fail(const LocationServiceDisabledException());
    expect(LocationTracker.denialFor(problems.single), LocationDenial.serviceDisabled);
    send(20, speed: 3, seconds: 6);
    expect(tracker.distanceMeters, closeTo(20, 0.5));
  });
}
