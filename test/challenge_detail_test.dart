import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fitrybe/screens/challenge_detail_screen.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _day(int fromToday) {
  final now = DateTime.now();
  return DateTime.utc(now.year, now.month, now.day + fromToday)
      .toIso8601String()
      .substring(0, 10);
}

/// A challenge with [people] in it, the athlete in place [mine] if joined.
Map<String, dynamic> _detail({
  int people = 12,
  int? mine,
  int start = -10,
  int end = 10,
  bool idle = false,
}) {
  int valueAt(int rank) => idle ? 0 : 60000 - rank * 1000;
  final value = mine == null ? 0 : valueAt(mine);
  return {
    'challenge': {
      'id': 'c1',
      'title': 'Winter base miles before the big spring season',
      'description': 'Loser buys breakfast.',
      'metric': 'DISTANCE',
      'activityType': 'Running',
      'target': 50000,
      'startsOn': _day(start),
      'endsOn': _day(end),
      'isOfficial': false,
      'trybe': {'id': 't', 'name': 'Early Risers Cycling Club of the North'},
      'participantCount': people,
      'canJoin': mine == null,
      'canManage': false,
      'isFinal': end < -3,
      'me': mine == null
          ? null
          : {
              'value': value,
              'rank': idle ? null : mine,
              'completedAt': value >= 50000 ? '${_day(-1)}T10:00:00Z' : null,
              'dayOffsets': <int>[],
            },
    },
    'leaderboard': [
      for (var rank = 1; rank <= people; rank++)
        {
          'rank': idle ? null : rank,
          'value': valueAt(rank),
          'completed': valueAt(rank) >= 50000,
          'isMe': rank == mine,
          'isPrivate': rank == 2 && mine != 2,
          'userId': rank == 2 ? null : 'u$rank',
          'name': 'Maximiliana$rank Featherstonehaugh',
        },
    ],
  };
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  Future<void> open(
    WidgetTester tester,
    Map<String, dynamic> detail, {
    Size size = const Size(390, 844),
    double text = 1,
  }) => http.runWithClient(() async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(text)),
          child: child!,
        ),
        home: const ChallengeDetailScreen(challengeId: 'c1'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
  }, () => MockClient((_) async => http.Response(jsonEncode(detail), 200)));

  final cases = {
    'under way': _detail(mine: 5),
    'not joined': _detail(),
    'finished by me': _detail(mine: 1),
    'over': _detail(mine: 11, start: -30, end: -10),
    'not started': _detail(mine: 1, start: 3, end: 30, idle: true),
    'nobody': _detail(people: 0),
    'two people': _detail(people: 2, mine: 2),
    'three idle people': _detail(people: 3, mine: 2, idle: true),
  };
  for (final MapEntry(key: name, value: detail) in cases.entries) {
    testWidgets('fits a small phone with large text: $name', (tester) async {
      await open(tester, detail, size: const Size(320, 640), text: 1.6);
      expect(tester.takeException(), isNull);
      expect(find.byType(ListView), findsOneWidget);
      for (var i = 0; i < 8; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -400));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('the podium holds three, and the rest follow in order', (
    tester,
  ) async {
    await open(tester, _detail(mine: 5), size: const Size(390, 2400));
    // Second, first, third from left to right.
    final names = ['Private', 'Maximiliana1', 'Maximiliana3'];
    final x = [for (final n in names) tester.getCenter(find.text(n)).dx];
    expect(x[0] < x[1] && x[1] < x[2], isTrue);
    expect(find.text('Maximiliana4 Featherstonehaugh'), findsOneWidget);
    expect(find.text('Maximiliana1 Featherstonehaugh'), findsNothing);
    expect(find.text('HOW IT COUNTS'), findsNothing);
  });

  testWidgets('the name stays in the header while the page scrolls', (
    tester,
  ) async {
    await open(tester, _detail(people: 60, mine: 30));
    final name = find.text('Winter base miles before the big spring season');
    final before = tester.getTopLeft(name);
    await tester.drag(find.byType(ListView), const Offset(0, -1500));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(name), before);
  });

  testWidgets('nobody stands on a podium before doing something', (
    tester,
  ) async {
    await open(tester, _detail(people: 3, mine: 2, idle: true));
    expect(find.text('Maximiliana1 Featherstonehaugh'), findsOneWidget);
  });

  testWidgets('my own row slides in only while my place is out of sight', (
    tester,
  ) async {
    await open(tester, _detail(people: 60, mine: 30));
    AnimatedSlide bar() =>
        tester.widget<AnimatedSlide>(find.byType(AnimatedSlide));
    Future<void> scrollTo(double offset) async {
      tester
          .widget<ListView>(find.byType(ListView))
          .controller!
          .jumpTo(offset);
      await tester.pumpAndSettle();
    }

    // The summary at the top already says it.
    expect(bar().offset.dy, 1);
    await scrollTo(900);
    expect(bar().offset.dy, 0);
    // Down to the row itself.
    var offset = 900.0;
    while (bar().offset.dy == 0 && offset < 4000) {
      await scrollTo(offset += 60);
    }
    expect(find.text('You'), findsNWidgets(2));
    await scrollTo(offset + 1200);
    expect(bar().offset.dy, 0);
    await scrollTo(0);
    expect(bar().offset.dy, 1);
  });
}
