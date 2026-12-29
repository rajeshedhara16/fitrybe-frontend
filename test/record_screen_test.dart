import 'dart:convert';

import 'package:fitrybe/screens/record_map_screen.dart';
import 'package:fitrybe/screens/record_screen.dart';
import 'package:fitrybe/screens/recorded_workout_screen.dart';
import 'package:fitrybe/services/live_session.dart';
import 'package:fitrybe/services/phone_store.dart';
import 'package:fitrybe/services/session_service.dart';
import 'package:fitrybe/services/solo_recorder.dart';
import 'package:fitrybe/services/units.dart';
import 'package:fitrybe/services/workout_outbox.dart';
import 'package:fitrybe/widgets/live_session_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_gps.dart';

/// A picture of one see-through dot, standing in for the street map.
final _mapTile = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

void main() {
  late FakeGps gps;
  late DateTime now;
  late List<Map<String, dynamic>> sent;
  late List<String> deleted;
  late List<Map<String, dynamic>> history;
  late bool online;
  final live = LiveSession();
  final recorder = SoloRecorder();

  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    GeolocatorPlatform.instance = gps = FakeGps();
    now = DateTime.now();
    LiveSession.clock = () => now;
    SharedPreferences.setMockInitialValues({});
    recorder.resetForTests();
    SessionService().userNotifier.value = {'id': 'me'};
    Units.notifier.value = UnitSystem.metric;
    sent = [];
    deleted = [];
    history = [];
    online = true;
  });

  /// Pumps [home] with a server behind it, and tidies up afterwards.
  void screen(
    String description,
    Widget home,
    Future<void> Function(WidgetTester t) body, {
    Size size = const Size(390, 844),
    double text = 1,
    Future<void> Function()? before,
  }) {
    testWidgets(description, (t) async {
      await http.runWithClient(() async {
        // Here rather than in setUp, so what they wait on is the test's clock.
        PhoneStore.useFolderForTests(null);
        WorkoutOutbox().resetForTests();
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await before?.call();
        await t.pumpWidget(MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Column(children: [
                LiveSessionBanner(
                  onOpenSolo: () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => const RecordScreen())),
                ),
                TextButton(
                  onPressed: () => Navigator.push(
                      context, MaterialPageRoute(builder: (_) => home)),
                  child: const Text('open'),
                ),
              ]),
            ),
          ),
        ));
        await t.tap(find.text('open'));
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        await body(t);
        await live.discard();
        WorkoutOutbox().resetForTests();
        LiveSession.clock = DateTime.now;
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 1));
      }, () => MockClient((r) async {
        if (!online) throw http.ClientException('no signal');
        if (r.url.host.endsWith('cartocdn.com')) {
          return http.Response.bytes(_mapTile, 200);
        }
        final path = r.url.path;
        if (r.method == 'POST' && path.endsWith('/activities')) {
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          sent.add(body);
          return http.Response(jsonEncode({'activity': {...body, 'id': 'new'}}), 201);
        }
        if (r.method == 'DELETE') {
          deleted.add(path.split('/').last);
          history.removeWhere((a) => a['id'] == deleted.last);
          return http.Response('', 204);
        }
        if (path.endsWith('/activities')) {
          return http.Response(jsonEncode({'activities': history}), 200);
        }
        final match = history.where((a) => path.endsWith('/activities/${a['id']}'));
        if (match.isNotEmpty) {
          return http.Response(jsonEncode({
            'activity': {
              ...match.first,
              'routeData': [for (var i = 0; i < 50; i++) {'lat': 12 + i / 1000, 'lng': 77}],
            }
          }), 200);
        }
        return http.Response('{}', 200);
      }));
    });
  }

  Future<void> wait(WidgetTester t, [int seconds = 1]) async {
    for (var i = 0; i < seconds; i++) {
      now = now.add(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
    }
  }

  Future<void> run(WidgetTester t, {required double from, required double to}) async {
    for (var m = from; m <= to; m += 12) {
      now = now.add(const Duration(seconds: 4));
      gps.send(gpsFix(m, speed: 3, at: now));
    }
    await wait(t);
  }

  Future<void> tap(WidgetTester t, Finder what) async {
    await t.tap(what);
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
  }

  Finder icon(IconData i) => find.byIcon(i);

  screen('coming back to a workout shows and saves what it is', const RecordScreen(), (t) async {
    recorder.choose('Yoga');
    await tap(t, find.text('START ACTIVITY'));
    now = now.add(const Duration(minutes: 20));
    await tap(t, icon(Icons.keyboard_arrow_down_rounded));
    expect(find.byType(RecordScreen), findsNothing);
    expect(live.isActive, isTrue, reason: 'leaving does not end it');
    expect(sent, isEmpty);

    // The banner leads back to the recorder.
    await wait(t);
    await tap(t, find.text('Return'));
    await wait(t);
    expect(find.text('YOGA'), findsOneWidget);
    expect(find.text('WALKING'), findsNothing);

    await tap(t, icon(Icons.pause_rounded));
    await tap(t, icon(Icons.stop_rounded));
    await wait(t);
    expect(sent.single['type'], 'Yoga');
    expect(sent.single['duration'], greaterThanOrEqualTo(1200));
    expect(find.text('Yoga complete'), findsOneWidget);
    expect(t.widget<ElevatedButton>(find.ancestor(of: find.text('Share'), matching: find.bySubtype<ElevatedButton>())).enabled, isTrue);
  });

  screen('the map is the same workout, in the same units', const RecordScreen(), (t) async {
    Units.notifier.value = UnitSystem.imperial;
    recorder.choose('Running');
    await tap(t, find.text('START ACTIVITY'));
    await run(t, from: 0, to: 1620);
    expect(find.textContaining('1.01', findRichText: true), findsOneWidget);

    await t.tap(find.text('DISTANCE'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final map = find.byType(RecordMapScreen);
    Finder onMap(Finder f) => find.descendant(of: map, matching: f);
    expect(onMap(find.text('RUNNING')), findsOneWidget);
    expect(onMap(find.text('START ACTIVITY')), findsNothing);
    expect(onMap(find.textContaining('1.01', findRichText: true)), findsWidgets);

    // Leaving it changes nothing.
    await tap(t, onMap(icon(Icons.arrow_back_rounded)));
    await t.pump(const Duration(seconds: 1));
    expect(live.distanceMetres, closeTo(1620, 3));

    await t.tap(find.text('DISTANCE'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await tap(t, onMap(find.text('PAUSE')));
    await tap(t, onMap(find.text('FINISH & SAVE')));
    await t.pump(const Duration(seconds: 1));
    expect(map, findsNothing);
    expect(sent, hasLength(1));
    expect(sent.single['type'], 'Running');
    expect(find.text('Running complete'), findsOneWidget);
    expect(find.text('1.01'), findsOneWidget);
    // 545 seconds for 1.0066 miles: 541 for one.
    expect(find.text("9'01\""), findsOneWidget);
  });

  screen('with no signal it says where the workout is, and the log has it', const RecordScreen(), (t) async {
    online = false;
    await tap(t, find.text('START ACTIVITY'));
    now = now.add(const Duration(minutes: 45));
    await tap(t, icon(Icons.pause_rounded));
    await tap(t, icon(Icons.stop_rounded));
    await wait(t);
    expect(find.textContaining('Saved on this phone'), findsOneWidget);
    await tap(t, icon(Symbols.format_list_bulleted_rounded));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('WAITING TO UPLOAD'), findsOneWidget);

    online = true;
    await WorkoutOutbox().upload();
    await wait(t);
    expect(find.text('WAITING TO UPLOAD'), findsNothing);
    expect(sent, hasLength(1));
  });

  screen('a stray start is not saved without asking', const RecordScreen(), (t) async {
    await tap(t, find.text('START ACTIVITY'));
    await wait(t, 4);
    await tap(t, icon(Icons.pause_rounded));
    await tap(t, icon(Icons.stop_rounded));
    expect(find.text('Save this workout?'), findsOneWidget);
    await tap(t, find.text('Discard'));
    await wait(t);
    expect(live.isActive, isFalse);
    expect(sent, isEmpty);
    expect(find.text('START ACTIVITY'), findsOneWidget);
  });

  screen('a workout can be discarded, after asking', const RecordScreen(), (t) async {
    await tap(t, find.text('START ACTIVITY'));
    now = now.add(const Duration(minutes: 5));
    await tap(t, icon(Icons.pause_rounded));
    await tap(t, find.text('Discard workout'));
    await tap(t, find.text('Keep it'));
    expect(live.isActive, isTrue);
    await tap(t, find.text('Discard workout'));
    await tap(t, find.text('Discard'));
    await wait(t);
    expect(live.isActive, isFalse);
    expect(sent, isEmpty);
  });

  screen('during a Clique it says so instead of ignoring START', const RecordScreen(), (t) async {
    live.start(mode: LiveMode.clique, sessionId: 'c', activityType: 'Running');
    await wait(t, 3);
    expect(find.text('START ACTIVITY'), findsNothing);
    expect(find.text('OPEN CLIQUE'), findsOneWidget);
    expect(live.isViewOpen, isFalse);
  });

  screen('the picker sorts activities by how they are measured', const RecordScreen(), (t) async {
    await tap(t, find.text('WALKING'));
    expect(find.text('RECENT'), findsNothing, reason: 'nothing recorded yet');
    expect(find.text('TIME AND DISTANCE'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'foot');
    await t.pump();
    expect(find.text('TIME AND DISTANCE'), findsOneWidget);
    expect(find.text('TIME ONLY'), findsNothing);
    await t.enterText(find.byType(TextField), 'yoga');
    await t.pump();
    expect(find.text('TIME ONLY'), findsOneWidget);
    await tap(t, find.text('Yoga'));
    expect(find.text('YOGA'), findsOneWidget);
    expect(find.text('DISTANCE'), findsNothing);
  });

  final saved = {
    'id': 'a1', 'title': 'Morning run by the river with everybody from work',
    'type': 'Running', 'duration': 4200, 'distance': 12345.0, 'calories': 800,
    'avgHeartRate': 151, 'createdAt': '2026-10-05T07:00:00.000Z',
  };

  screen('a saved workout shows its route and can be deleted', RecordedWorkoutScreen(workout: saved), before: () async {
    history = [saved];
  }, (t) async {
    await t.pump(const Duration(seconds: 1));
    expect(find.text('12.35 km'), findsOneWidget);
    expect(find.text('151 bpm'), findsOneWidget);
    await tap(t, icon(Icons.delete_outline_rounded));
    await tap(t, find.text('Delete'));
    await t.pump(const Duration(seconds: 1));
    expect(deleted, ['a1']);
    expect(find.byType(RecordedWorkoutScreen), findsNothing);
  });

  // A phone 320 wide with the largest ordinary text is the tightest there is.
  // An overflow anywhere fails the test by itself.
  for (final text in [1.0, 1.6]) {
    screen('everything fits a small phone, text x$text', const RecordScreen(), size: const Size(320, 568), text: text, before: () async {
      history = [saved, {...saved, 'id': 'a2', 'type': 'Yoga'}];
    }, (t) async {
      recorder.choose('Roller Skating');
      await t.pump();
      Future<void> press(Finder f) async {
        await t.ensureVisible(f);
        await tap(t, f);
      }

      await press(find.text('START ACTIVITY'));
      gps.fail(const LocationServiceDisabledException());
      now = now.add(const Duration(hours: 11));
      await wait(t);
      expect(find.text('Settings'), findsOneWidget);
      await press(find.text('DISTANCE'));
      await t.pump(const Duration(seconds: 1));
      final map = find.byType(RecordMapScreen);
      await tap(t, find.descendant(of: map, matching: icon(Icons.arrow_back_rounded)));
      await t.pump(const Duration(seconds: 1));
      await press(icon(Icons.pause_rounded));
      online = false;
      await press(icon(Icons.stop_rounded));
      await wait(t);
      expect(find.text('Roller Skating complete'), findsOneWidget);
      await press(find.text('ROLLER SKATING'));
      await tap(t, icon(Icons.close));
      await t.drag(find.byType(SingleChildScrollView).first, const Offset(0, 900));
      await t.pump();
      await tap(t, icon(Symbols.format_list_bulleted_rounded));
      await t.pump(const Duration(seconds: 1));
      expect(find.text('Activity Log'), findsOneWidget);
    });
  }
}
