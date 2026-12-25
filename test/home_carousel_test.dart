import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fitrybe/screens/home_screen.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _day(int fromToday) => DateTime.now()
    .add(Duration(days: fromToday))
    .toIso8601String()
    .substring(0, 10);

/// The slides at the top of Home, with a server that knows only a challenge.
http.Client _server({required bool withChallenge}) =>
    MockClient((request) async {
      if (withChallenge && request.url.path.endsWith('/challenges')) {
        return http.Response(
          jsonEncode({
            'challenges': [
              {
                'id': 'c1',
                'title': 'December Run',
                'metric': 'DISTANCE',
                'activityType': 'Running',
                'target': 50000,
                'startsOn': _day(-10),
                'endsOn': _day(10),
                'isOfficial': true,
                'participantCount': 12,
                'me': {'value': 20000, 'rank': 2, 'dayOffsets': <int>[]},
              },
            ],
          }),
          200,
        );
      }
      return http.Response('{}', 400);
    });

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  for (final withChallenge in [false, true]) {
    testWidgets(
      'every slide can be reached and is kept across tabs, challenge: $withChallenge',
      (tester) => http.runWithClient(() async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
        await tester.pump(const Duration(seconds: 1));

        PageController controller() => tester
            .widget<PageView>(find.byKey(const PageStorageKey('home-progress')))
            .controller!;
        final slides = find.byKey(const PageStorageKey('home-progress'));

        for (var page = 1; page <= 3; page++) {
          await tester.drag(slides, const Offset(-250, 0));
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(controller().page, closeTo(page, 0.01));
        }

        expect(
          find.text('YOUR CHALLENGE'),
          withChallenge ? findsOneWidget : findsNothing,
        );
        // Away to another tab and back.
        await tester.tapAt(const Offset(351, 800));
        await tester.pump(const Duration(seconds: 1));
        expect(slides, findsNothing);
        await tester.tapAt(const Offset(39, 800));
        await tester.pump(const Duration(seconds: 1));
        expect(controller().page, closeTo(3, 0.01));

        if (withChallenge) {
          await tester.tap(find.text('See all'));
          await tester.pump(const Duration(seconds: 1));
          // The list has loaded; this draws it.
          await tester.pump(const Duration(seconds: 1));
          expect(find.text('Compete. Complete. Achieve.'), findsOneWidget);
          expect(find.text('December Run'), findsOneWidget);
          // Starting a live Clique belongs to the Activity part of that tab.
          expect(find.byType(FloatingActionButton), findsNothing);
        }

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 30));
      }, () => _server(withChallenge: withChallenge)),
    );
  }
}
