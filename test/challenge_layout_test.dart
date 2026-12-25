import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fitrybe/models/challenge.dart';
import 'package:fitrybe/widgets/challenge_card.dart';
import 'package:fitrybe/widgets/challenge_sheet.dart';
import 'package:google_fonts/google_fonts.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  Challenge challenge({required bool joined, bool done = false}) => Challenge(
    id: 'a',
    title: 'Winter base miles before the big spring season starts',
    metric: ChallengeMetric.streak,
    target: 30,
    startsOn: DateTime.utc(2026, 1, 1),
    endsOn: DateTime.utc(2099, 1, 1),
    participantCount: 12345,
    trybeId: 't',
    trybeName: 'Early Risers Cycling Club of the North',
    canJoin: !joined,
    entry: joined
        ? ChallengeEntry(
            value: 29,
            rank: 1234,
            completedAt: done ? DateTime(2026, 6, 1) : null,
            dayOffsets: const [],
          )
        : null,
  );

  // A phone 320 wide with the largest ordinary text is the tightest there is.
  for (final scale in [1.0, 1.6]) {
    testWidgets(
      'cards and the new challenge sheet fit a small phone, text x$scale',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        late BuildContext context;
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (c) {
                  context = c;
                  return ListView(
                    children: [
                      for (final c in [
                        challenge(joined: false),
                        challenge(joined: true),
                        challenge(joined: true, done: true),
                      ])
                        ChallengeCard(
                          challenge: c,
                          onTap: () {},
                          onJoin: () {},
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        ChallengeSheet.create(context, trybeId: 't');
        await tester.pumpAndSettle();
        expect(find.text('Start challenge'), findsOneWidget);
        expect(tester.takeException(), isNull);
        for (final kind in ['Active time', 'Workouts', 'Streak']) {
          await tester.ensureVisible(find.text(kind));
          await tester.pumpAndSettle();
          await tester.tap(find.text(kind));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: kind);
        }
      },
    );
  }
}
