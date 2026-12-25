import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fitrybe/services/live_session.dart';
import 'package:fitrybe/services/location_tracker.dart';
import 'package:fitrybe/services/phone_store.dart';
import 'package:fitrybe/services/session_service.dart';
import 'package:fitrybe/services/solo_recorder.dart';
import 'package:fitrybe/services/units.dart';
import 'package:fitrybe/services/when_format.dart';
import 'package:fitrybe/services/workout_outbox.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_gps.dart';

/// A recorded workout has to reach the server once, as what it was, whatever
/// happens to the app or the signal in between.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeGps gps;
  late DateTime now;
  late Directory folder;
  final live = LiveSession();
  final recorder = SoloRecorder();
  final outbox = WorkoutOutbox();

  /// Workouts the server was sent, and how it answers.
  late List<Map<String, dynamic>> sent;
  late int status;
  late bool online;

  Future<void> settle() => Future.delayed(const Duration(milliseconds: 5));

  void server(String description, Future<void> Function() body) {
    test(description, () => http.runWithClient(body, () => MockClient((r) async {
          if (r.method == 'POST' && r.url.path.endsWith('/activities')) {
            sent.add(jsonDecode(r.body) as Map<String, dynamic>);
            if (!online) throw http.ClientException('no signal');
            return status < 300
                ? http.Response(jsonEncode({'activity': {'id': 'saved-${sent.length}'}}), status)
                : http.Response(jsonEncode({'error': 'Not that one'}), status);
          }
          return http.Response('{}', online ? 200 : 503);
        })));
  }

  setUp(() async {
    GeolocatorPlatform.instance = gps = FakeGps();
    now = DateTime(2026, 10, 6, 7);
    LiveSession.clock = () => now;
    SharedPreferences.setMockInitialValues({});
    folder = await Directory.systemTemp.createTemp('fitrybe_test');
    PhoneStore.useFolderForTests(folder);
    await live.discard();
    outbox.resetForTests();
    recorder.resetForTests();
    SessionService().userNotifier.value = {'id': 'me'};
    sent = [];
    status = 201;
    online = true;
  });

  tearDown(() async {
    await live.discard();
    outbox.resetForTests();
    LiveSession.clock = DateTime.now;
    await PhoneStore.read('live_route'); // waits for everything queued
    PhoneStore.useFolderForTests(null);
    if (folder.existsSync()) await folder.delete(recursive: true);
  });

  void run(double from, double to) {
    for (var m = from; m <= to; m += 12) {
      now = now.add(const Duration(seconds: 4));
      gps.send(gpsFix(m, speed: 3, at: now));
    }
  }

  /// Forgets everything held in memory, as the app being killed does.
  Future<void> killApp(Future<void> Function() reopen) async {
    final prefs = await SharedPreferences.getInstance();
    final session = prefs.getString('fitrybe_live_session');
    await PhoneStore.read('live_route'); // everything queued is written
    final files = {
      for (final f in folder.listSync().whereType<File>()) f.path: f.readAsStringSync(),
    };
    await live.discard();
    outbox.resetForTests();
    if (session != null) await prefs.setString('fitrybe_live_session', session);
    files.forEach((path, text) => File(path).writeAsStringSync(text));
    await reopen();
    await settle();
  }

  server('a finished run is sent with its real start, end and route', () async {
    recorder.choose('Running');
    await recorder.start();
    run(0, 600);
    now = now.add(const Duration(seconds: 1));
    recorder.togglePause();
    now = now.add(const Duration(minutes: 10));
    await recorder.finish();
    await outbox.upload();

    final body = sent.single;
    expect(body['type'], 'Running');
    expect(body['distance'], closeTo(600, 2));
    expect(body['duration'], 205);
    expect(DateTime.parse(body['startTime'] as String).toLocal(), DateTime(2026, 10, 6, 7));
    // It ended when it was paused for good, not ten minutes later.
    expect(DateTime.parse(body['endTime'] as String).toLocal(), DateTime(2026, 10, 6, 7, 3, 25));
    expect((body['routeData'] as List).length, 51);
    expect(body['clientId'], matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    expect(recorder.finished!.saved!['id'], 'saved-1');
    expect(outbox.waiting, isEmpty);
  });

  server('a run finished with no signal outlives the app and is sent once', () async {
    online = false;
    recorder.choose('Running');
    await recorder.start();
    run(0, 600);
    await recorder.finish();
    await outbox.upload();
    expect(recorder.finished!.saved, isNull);
    expect(outbox.waiting, hasLength(1));

    await killApp(outbox.load);
    expect(outbox.waiting.single.payload['distance'], closeTo(600, 2));

    online = true;
    await Future.wait([outbox.upload(), outbox.upload(), outbox.upload()]);
    expect(sent.map((b) => b['clientId']).toSet(), hasLength(1),
        reason: 'the server tells a repeat by its id');
    final tries = sent.length;
    await outbox.upload();
    expect(sent, hasLength(tries));
    expect(outbox.waiting, isEmpty);

    await killApp(outbox.load);
    expect(outbox.waiting, isEmpty, reason: 'nothing comes back after it is sent');
  });

  server('a server in trouble is tried again, a refusal is not', () async {
    status = 502;
    await recorder.start();
    now = now.add(const Duration(minutes: 5));
    await recorder.finish();
    await outbox.upload();
    expect(outbox.waiting.single.refusal, isNull);

    status = 400;
    await outbox.upload();
    expect(outbox.waiting.single.refusal, 'Not that one');
    final tries = sent.length;
    await outbox.upload();
    expect(sent, hasLength(tries));
  });

  server("someone else's workout waits for them", () async {
    online = false;
    await recorder.start();
    now = now.add(const Duration(minutes: 5));
    await recorder.finish();
    await outbox.upload();
    online = true;
    final tries = sent.length;

    SessionService().userNotifier.value = {'id': 'somebody else'};
    expect(outbox.waiting, isEmpty);
    await outbox.upload();
    expect(sent, hasLength(tries));

    SessionService().userNotifier.value = {'id': 'me'};
    await outbox.upload();
    expect(sent, hasLength(tries + 1));
  });

  server('a workout deleted before it was sent never is', () async {
    online = false;
    await recorder.start();
    now = now.add(const Duration(minutes: 5));
    await recorder.finish();
    await outbox.upload();
    await outbox.remove(outbox.waiting.single.id);
    online = true;
    final tries = sent.length;
    await killApp(outbox.load);
    await outbox.upload();
    expect(sent, hasLength(tries));
  });

  server('the app being killed mid-run keeps the distance and the route', () async {
    recorder.choose('Running');
    await recorder.start();
    run(0, 600);
    now = now.add(const Duration(seconds: 6));
    gps.send(gpsFix(612, speed: 3, at: now));
    await killApp(live.restore);

    expect(recorder.activity, 'Running');
    expect(live.distanceMetres, closeTo(612, 2));
    expect(live.tracker.routeLength, 52);
    run(700, 760);
    expect(live.distanceMetres, closeTo(672, 3), reason: 'not the gap while it was dead');
    await recorder.finish();
    expect((recorder.finished!.summary.route).length, 58);
  });

  server('a workout paused before the app was killed measures nothing', () async {
    await recorder.start();
    run(0, 120);
    recorder.togglePause();
    await killApp(live.restore);
    expect(recorder.isPaused, isTrue);
    expect(gps.isOn, isTrue);
    run(200, 700);
    expect(live.distanceMetres, closeTo(120, 1));
  });

  test('finishing while permission is being asked leaves the GPS off', () async {
    gps.asking = Completer();
    unawaited(recorder.start());
    await settle();
    await live.finish();
    gps.asking!.complete();
    await settle();
    expect(gps.isOn, isFalse);
    expect(live.isActive, isFalse);
  });

  test('the athlete is told what the GPS is doing', () async {
    unawaited(recorder.start());
    await settle();
    recorder.togglePause();
    recorder.togglePause();
    expect(live.state.locationWarning, 'Finding your GPS signal…');
    expect(live.state.locationDenial, isNull);

    gps.send(gpsFix(0, at: now));
    expect(live.state.locationWarning, isNull);

    now = now.add(const Duration(minutes: 1));
    recorder.togglePause();
    recorder.togglePause();
    expect(live.state.locationWarning, startsWith('GPS signal is weak'));

    gps.fail(const LocationServiceDisabledException());
    expect(live.state.locationDenial, LocationDenial.serviceDisabled);
    gps.send(gpsFix(0, at: now));
    expect(live.state.locationWarning, isNull);
  });

  test('distance starts by itself once location is allowed', () async {
    gps.permission = LocationPermission.deniedForever;
    await recorder.start();
    expect(live.state.locationDenial, LocationDenial.permissionDeniedForever);
    expect(gps.isOn, isFalse);
    gps.permission = LocationPermission.whileInUse;
    await Future.delayed(const Duration(milliseconds: 5300));
    expect(gps.isOn, isTrue);
    expect(live.state.locationDenial, isNull);
  });

  test('only the recorder being open leaves a Clique to end by itself', () async {
    await live.start(mode: LiveMode.clique, sessionId: 'c', activityType: 'Yoga');
    live.setViewOpen(LiveMode.solo, true);
    expect(live.isViewOpen, isFalse);
    expect(await recorder.start(), isFalse);
    live.setViewOpen(LiveMode.clique, true);
    expect(live.isViewOpen, isTrue);
    live.setViewOpen(LiveMode.clique, false);
    live.setViewOpen(LiveMode.solo, false);
  });

  test('an hour in the pool burns something', () async {
    recorder.choose('Swimming');
    unawaited(recorder.start());
    await settle();
    now = now.add(const Duration(hours: 1));
    final summary = await live.finish();
    expect(summary!.calories, inInclusiveRange(250, 450));
  });

  test('recent activities are the ones really recorded', () async {
    for (final name in ['Yoga', 'Running', 'Golf', 'Running', 'Cycling']) {
      recorder.choose(name);
      unawaited(recorder.start());
      await settle();
      await recorder.discard();
    }
    recorder.resetForTests();
    await recorder.load();
    expect(recorder.recent, ['Cycling', 'Running', 'Golf']);
    expect(recorder.activity, 'Cycling');
  });

  test('signing out saves the running workout first', () async {
    await http.runWithClient(() async {
      recorder.choose('Yoga');
      await recorder.start();
      now = now.add(const Duration(minutes: 20));
      online = false;
      await SessionService().logout();
      expect(live.isActive, isFalse);
      SessionService().userNotifier.value = {'id': 'me'};
      expect(outbox.waiting.single.payload['type'], 'Yoga');
    }, () => MockClient((_) async => throw http.ClientException('no signal')));
  });

  test('pace and clock read the same everywhere', () {
    addTearDown(() => Units.notifier.value = UnitSystem.metric);
    expect(Units.paceClock(5.995), "6'00\"");
    expect(Units.paceClock(null), '--');
    expect(Units.paceClock(double.infinity), '--');
    Units.notifier.value = UnitSystem.imperial;
    expect(Units.paceClock(5.96), "9'35\"");
    expect(WhenFormat.stopwatch(65), '01:05');
    expect(WhenFormat.stopwatch(3924), '1:05:24');
  });
}
