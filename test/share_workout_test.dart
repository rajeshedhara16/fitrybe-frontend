import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fitrybe/screens/create_post_screen.dart';
import 'package:fitrybe/screens/share_workout_screen.dart';
import 'package:fitrybe/services/units.dart';
import 'package:fitrybe/services/workout_outbox.dart';
import 'package:fitrybe/widgets/workout_share_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gal/gal.dart';
import 'package:gal/gal_platform_interface.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

final class _Gallery extends GalPlatform {
  final List<Uint8List> saved = [];
  bool isAllowed = true;

  @override
  Future<void> putImageBytes(Uint8List bytes,
      {String? album, required String name}) async {
    if (!isAllowed) {
      throw GalException(
        type: GalExceptionType.permissionDenied,
        platformException: PlatformException(code: 'PERMISSION_DENIED'),
        stackTrace: StackTrace.empty,
      );
    }
    saved.add(bytes);
  }
}

class _Apps extends SharePlatform {
  final List<ShareParams> shared = [];

  @override
  Future<ShareResult> share(ShareParams params) async {
    shared.add(params);
    return const ShareResult('', ShareResultStatus.dismissed);
  }
}

class _Photos extends ImagePickerPlatform {
  Uint8List? chosen;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async =>
      chosen == null ? null : XFile.fromData(chosen!);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final route = [
    for (var i = 0; i < 400; i++)
      {'lat': 51.5 + i / 40000, 'lng': -0.1 + (i % 100) / 20000},
  ];
  final run = <String, dynamic>{
    'id': 'a1', 'title': 'Running', 'type': 'Running', 'duration': 2497,
    'distance': 5010.0, 'calories': 320, 'routeData': route,
  };
  final yoga = <String, dynamic>{
    'id': 'a2', 'title': 'Evening yoga with the whole neighbourhood in the park',
    'type': 'Yoga', 'duration': 3900, 'distance': 0, 'calories': 210,
    'avgHeartRate': 104,
  };

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    // The fonts are not in the app's files, and google_fonts throws once it has
    // looked. It looks in the manifest, so here that never arrives.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) {
      final name = Uri.decodeFull(utf8.decode(message!.buffer
          .asUint8List(message.offsetInBytes, message.lengthInBytes)));
      if (name.startsWith('AssetManifest')) return Completer<ByteData?>().future;
      final file = File(name);
      return Future.value(file.existsSync()
          ? ByteData.sublistView(file.readAsBytesSync())
          : null);
    });
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Units.notifier.value = UnitSystem.metric;
  });

  String read(Map<String, dynamic> workout) => ShareWorkout.from(workout)
      .figures
      .map((f) => '${f.label} ${f.value} ${f.unit}'.trim())
      .join(', ');

  group('what is on the image', () {
    test('a run has its distance, pace and time, in the units in use', () {
      expect(read(run), 'Distance 5.01 km, Pace 8:18 /km, Time 41m 37s');
      Units.notifier.value = UnitSystem.imperial;
      expect(read(run), 'Distance 3.11 mi, Pace 13:22 /mi, Time 41m 37s');
    });

    test('yoga has no distance, whatever was stored', () {
      expect(read(yoga), 'Time 1h 05m, Calories 210 kcal, Heart rate 104 bpm');
      expect(read({...yoga, 'distance': 900}), startsWith('Time'));
    });

    test('nothing is made up when there is little to show', () {
      expect(read({'type': 'Running', 'duration': 9, 'distance': 0}), 'Time 9s');
      expect(read({'type': 'Running', 'duration': 7200, 'distance': 4}),
          'Distance 0.00 km, Time 2h 00m');
      expect(read(const {}), 'Time 0s');
    });

    test('the route keeps its shape and loses its place', () {
      // 1 km north and 1 km east, in London.
      final shape = ShareWorkout.from({
        ...run,
        'routeData': [
          {'lat': 51.5, 'lng': 0.0},
          {'lat': 51.508983, 'lng': 0.0},
          {'lat': 51.508983, 'lng': 0.014430},
        ],
      }).route;
      expect(shape.last.dx, closeTo(shape.first.dy, 0.01), reason: 'as wide as tall');
      expect(shape.last.dy, 0, reason: 'north is up');
      for (final p in shape) {
        expect(p.dx, inInclusiveRange(0, 1));
        expect(p.dy, inInclusiveRange(0, 1));
      }
    });

    test('standing on the spot is not a route', () {
      for (final raw in [
        null, 'x', <Object>[], [route.first],
        [for (var i = 0; i < 50; i++) {'lat': 12 + (i % 3) / 100000, 'lng': 77}],
      ]) {
        expect(ShareWorkout.from({...run, 'routeData': raw}).hasRoute, isFalse);
      }
    });
  });

  // An overflow or a layout error fails the test by itself.
  for (final design in ShareDesign.values) {
    testWidgets('the ${design.name} design fits in every shape', (t) async {
      t.view.physicalSize = const Size(400, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      for (final data in [
        run,
        {...run, 'routeData': null},
        {...run, 'title': 'W' * 120, 'distance': 1234567.0, 'duration': 360000},
        yoga,
        const {'type': 'Yoga', 'duration': 5},
      ]) {
        for (final format in ShareFormat.values) {
          for (final backdrop in ShareBackdrop.values) {
            await t.pumpWidget(MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Center(
                  child: WorkoutShareCard(
                    workout: ShareWorkout.from(data),
                    design: design,
                    format: format,
                    backdrop: backdrop,
                  ),
                ),
              ),
            ));
            expect(t.takeException(), isNull);
            expect(t.getSize(find.byType(WorkoutShareCard)), format.size);
          }
        }
      }
    });
  }

  group('the screen', () {
    late _Gallery gallery;
    // One for all: SharePlus keeps the first it is given.
    final apps = _Apps();
    late _Photos photos;
    late int asked;

    void screen(String name, Map<String, dynamic> workout,
        Future<void> Function(WidgetTester t) body,
        {Size size = const Size(360, 640),
        double text = 1,
        String? pendingId,
        bool isPosted = false,
        bool online = true}) {
      testWidgets(name, (t) async {
        gallery = _Gallery();
        apps.shared.clear();
        ImagePickerPlatform.instance = photos = _Photos();
        asked = 0;
        GalPlatform.instance = gallery;
        SharePlatform.instance = apps;
        WorkoutOutbox().resetForTests();
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await http.runWithClient(() async {
          await t.pumpWidget(MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(text)),
              child: child!,
            ),
            home: ShareWorkoutScreen(
                workout: workout, pendingId: pendingId, isPosted: isPosted),
          ));
          await t.pump();
          await t.pump(const Duration(milliseconds: 300));
          await body(t);
        }, () => MockClient((r) async {
          if (!online) throw http.ClientException('no signal');
          if (r.url.path.endsWith('/activities/a1')) {
            asked++;
            return http.Response(jsonEncode({'activity': run}), 200);
          }
          return http.Response('{}', 200);
        }));
      });
    }

    /// Making an image is real work, which the test's clock does not wait for.
    Future<void> press(WidgetTester t, Finder button) async {
      await t.runAsync(() async {
        await t.tap(button);
        await t.pump();
        for (var i = 0; i < 100 && gallery.saved.isEmpty && apps.shared.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
    }

    Future<ui.Image> decode(WidgetTester t, Uint8List png) async =>
        (await t.runAsync(() => decodeImageFromList(png)))!;

    final share = find.widgetWithText(TextButton, 'Share');
    Finder shown(ShareDesign d) => find.byWidgetPredicate(
        (w) => w is WorkoutShareCard && w.design == d);

    screen('sends a story sized picture to other apps', run, (t) async {
      expect(asked, 0, reason: 'the route was there already');
      await press(t, share);
      final file = apps.shared.single.files!.single;
      expect(file.mimeType, 'image/png');
      expect(apps.shared.single.fileNameOverrides, ['fitrybe-workout.png']);
      expect(apps.shared.single.sharePositionOrigin!.isEmpty, isFalse);
      final image = await decode(t, (await t.runAsync(file.readAsBytes))!);
      expect((image.width, image.height), (1080, 1920));
    });

    screen('saves a square one, see-through when asked', run, (t) async {
      await t.tap(find.text('Square'));
      await t.tap(find.bySemanticsLabel('No background'));
      await t.pump();
      await press(t, find.text('Save'));
      final image = await decode(t, gallery.saved.single);
      expect((image.width, image.height), (1080, 1080));
      final pixels = (await t.runAsync(image.toByteData))!;
      expect(pixels.getUint8(3), 0, reason: 'nothing in the corner');
      expect(find.text('Saved to your photos'), findsOneWidget);
    });

    Future<void> choosePhoto(WidgetTester t) async {
      await t.tap(find.bySemanticsLabel('Your photo'));
      await t.pumpAndSettle();
      await t.runAsync(() async {
        await t.tap(find.text('Choose a photo'));
        for (var i = 0; i < 10; i++) {
          await t.pump(const Duration(milliseconds: 100));
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
      });
      await t.pump();
    }

    WorkoutShareCard card(WidgetTester t) =>
        t.widget(shown(ShareDesign.classic));

    screen('puts a chosen photo behind the figures', run, (t) async {
      // Closed without choosing: nothing changes.
      await choosePhoto(t);
      expect(card(t).backdrop, ShareBackdrop.black);

      // A plain white picture.
      photos.chosen = await t.runAsync(() async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(Colors.white, BlendMode.src);
        final image = await recorder.endRecording().toImage(30, 40);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return data!.buffer.asUint8List();
      });
      await choosePhoto(t);
      expect(card(t).backdrop, ShareBackdrop.photo);
      await press(t, find.text('Save'));
      final image = await decode(t, gallery.saved.single);
      final pixels = (await t.runAsync(image.toByteData))!;
      expect(pixels.getUint8(0), inInclusiveRange(200, 230),
          reason: 'the photo, slightly dimmed, right to the edge');

      // Another background and back again keeps it, without asking.
      await t.tap(find.bySemanticsLabel('Black'));
      await t.pump();
      await t.tap(find.bySemanticsLabel('Your photo'));
      await t.pump();
      expect(card(t).backdrop, ShareBackdrop.photo);
      expect(find.text('Choose a photo'), findsNothing);
    });

    screen('a file that is no photo is refused', run, (t) async {
      photos.chosen = Uint8List.fromList([1, 2, 3]);
      await choosePhoto(t);
      expect(card(t).backdrop, ShareBackdrop.black);
      expect(find.textContaining("Couldn't open that photo"), findsOneWidget);
    });

    screen('says so when photos are not allowed', run, (t) async {
      gallery.isAllowed = false;
      await t.runAsync(() async {
        await t.tap(find.text('Save'));
        await t.pump();
        await Future<void>.delayed(const Duration(milliseconds: 800));
      });
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('Allow Fitrybe to add photos'), findsOneWidget);
      expect(t.widget<TextButton>(share).enabled, isTrue);
    });

    screen('fetches a route the list left out', {...run}..remove('routeData'), (t) async {
      expect(asked, 1);
      expect(shown(ShareDesign.classic), findsOneWidget);
      await t.fling(find.byType(PageView), const Offset(-250, 0), 900);
      await t.pumpAndSettle();
      expect(shown(ShareDesign.route), findsOneWidget);
    });

    screen('leaves the route design out of yoga', yoga, (t) async {
      for (var i = 0; i < 4; i++) {
        expect(shown(ShareDesign.route), findsNothing);
        await t.fling(find.byType(PageView), const Offset(-250, 0), 900);
        await t.pumpAndSettle();
      }
      expect(shown(ShareDesign.corner), findsOneWidget);
      await press(t, share);
      expect(apps.shared, hasLength(1));
    });

    screen('works without a connection, except for posting',
        {...run}..remove('id'), pendingId: 'p', online: false, (t) async {
      expect(t.widget<TextButton>(find.widgetWithText(TextButton, 'Post')).enabled, isFalse);
      await press(t, share);
      expect(apps.shared, hasLength(1));
    });

    screen('says when the route could not be loaded, and carries on',
        {...run}..remove('routeData'), online: false, (t) async {
      await t.pump(const Duration(seconds: 1));
      expect(find.textContaining("Couldn't load the route"), findsOneWidget);
      expect(shown(ShareDesign.classic), findsOneWidget);
    });

    screen('posts on Fitrybe', run, (t) async {
      await t.tap(find.text('Post'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.byType(CreatePostScreen), findsOneWidget);
    });

    screen('does not offer a second post', run, isPosted: true, (t) async {
      expect(t.widget<TextButton>(find.widgetWithText(TextButton, 'Posted')).enabled, isFalse);
    });

    screen('fits the smallest phone with large text', run,
        size: const Size(320, 480), text: 1.6, (t) async {
      expect(share, findsOneWidget);
      await t.tap(find.text('Square'));
      await t.tap(find.bySemanticsLabel('Orange'));
      await t.pump();
    });
  });
}
