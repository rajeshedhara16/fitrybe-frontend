import 'dart:async';
import 'dart:convert';

import 'package:fitrybe/screens/activity_analytics_tab.dart';
import 'package:fitrybe/screens/delete_account_screen.dart';
import 'package:fitrybe/screens/settings_screen.dart';
import 'package:fitrybe/screens/share_workout_screen.dart';
import 'package:fitrybe/screens/subscription_screen.dart';
import 'package:fitrybe/services/feature_flags.dart';
import 'package:fitrybe/services/pro_service.dart';
import 'package:fitrybe/services/pro_store.dart';
import 'package:fitrybe/services/session_service.dart';
import 'package:fitrybe/services/workout_outbox.dart';
import 'package:fitrybe/widgets/pro_lock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_pro_store.dart';

const _none = ProStatus.none;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  final pro = ProService();
  late FakeProStore store;

  void signIn(String? id) => SessionService().userNotifier.value =
      id == null ? null : {'id': id, 'firstName': 'Asha', 'email': 'a@b.test'};

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    store = FakeProStore();
    signIn('u1');
  });
  tearDown(() {
    pro.use(null);
    signIn(null);
  });

  group('who has Pro', () {
    Future<void> settle() => Future<void>.delayed(Duration.zero);

    test('nothing is locked while nothing is for sale', () {
      expect(FeatureFlags.paywall, isFalse, reason: 'off until it is tested');
      pro.start();
      expect((pro.isForSale, pro.isLocked, pro.isPro), (false, false, false));
    });

    test('nothing is locked until the store has answered', () async {
      store.wait = Completer();
      pro.use(store);
      await settle();
      expect((pro.status, pro.isLocked), (null, false));
      store.wait!.complete();
      await settle();
      expect((pro.isPro, pro.isLocked), (false, true));
    });

    test('losing the connection does not take it away', () async {
      store.has['u1'] = FakeProStore.active;
      pro.use(store);
      await settle();
      expect(pro.isPro, isTrue);
      store.problem = ProProblem.offline;
      await pro.refresh();
      expect(pro.isPro, isTrue);
    });

    test('follows a subscription starting and ending elsewhere', () async {
      pro.use(store);
      await settle();
      store.has['u1'] = FakeProStore.active;
      store.change();
      await settle();
      await settle();
      expect(pro.isPro, isTrue);
      store.has['u1'] = _none;
      pro.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await settle();
      expect(pro.isLocked, isTrue);
    });

    test("one person's Pro is never the next one's", () async {
      store.has['u1'] = FakeProStore.active;
      pro.use(store);
      await settle();
      expect(pro.isPro, isTrue);

      // A slow answer about the first person lands after the second signs in.
      final slow = store.wait = Completer();
      final late = pro.refresh();
      store.wait = Completer();
      signIn('u2');
      expect(pro.isPro, isFalse);
      slow.complete();
      await late;
      expect(pro.status, isNull);
      store.wait!.complete();
      await settle();
      expect((pro.isPro, pro.isLocked), (false, true));

      signIn(null);
      expect((pro.status, pro.isLocked), (null, false));
      await expectLater(pro.restore(), throwsA(isA<ProException>()));
    });
  });

  Future<void> show(WidgetTester t, Widget screen,
      {Size size = const Size(400, 860),
      double text = 1,
      Object? Function(http.Request)? server,
      required Future<void> Function() body}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await http.runWithClient(() async {
      await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(text)),
          child: child!,
        ),
        home: screen,
      ));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      await body();
      // Let any message go away.
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    }, () => MockClient((r) async =>
        http.Response(jsonEncode(server?.call(r) ?? {}), 200)));
  }

  group('the Pro screen', () {
    final opener = Builder(
      builder: (context) => Scaffold(
        body: TextButton(
            onPressed: () => openPro(context), child: const Text('open')),
      ),
    );
    Future<void> open(WidgetTester t) async {
      await t.tap(find.text('open'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      await t.pump();
    }

    testWidgets('shows both plans and what will be charged', (t) async {
      pro.use(store);
      await show(t, const SubscriptionScreen(), body: () async {
        expect(find.text(r'$49.99 / year'), findsOneWidget);
        expect(find.text(r'$4.16 a month'), findsOneWidget);
        expect(find.text('7 days free · Save 53%'), findsOneWidget);
        expect(find.text('Start 7 days free'), findsOneWidget);
        expect(find.textContaining(r'7 days free, then $49.99 a year. Renews'),
            findsOneWidget);
        expect(find.text('Terms'), findsOneWidget);
        expect(find.text('Privacy'), findsOneWidget);

        await t.tap(find.text('Monthly'));
        await t.pump();
        expect(find.text('Subscribe'), findsOneWidget);
        expect(find.textContaining(r'$8.99 a month. Renews'), findsOneWidget);
      });
    });

    testWidgets('buying the chosen plan unlocks and closes', (t) async {
      pro.use(store);
      await show(t, opener, body: () async {
        await open(t);
        expect(pro.isLocked, isTrue);
        await t.tap(find.text('Monthly'));
        await t.pump();
        await t.tap(find.text('Subscribe'));
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        expect(store.bought.single.isYearly, isFalse);
        expect(pro.isPro, isTrue);
        expect(find.byType(SubscriptionScreen), findsNothing);
        expect(find.text('Welcome to Fitrybe Pro'), findsOneWidget);
      });
    });

    testWidgets('two taps buy once', (t) async {
      pro.use(store);
      await show(t, opener, body: () async {
        await open(t);
        store.wait = Completer();
        await t.tap(find.text('Start 7 days free'));
        await t.pump();
        await t.tap(find.byType(CircularProgressIndicator), warnIfMissed: false);
        await t.tap(find.text('Restore'));
        await t.pump();
        store.wait!.complete();
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        expect(store.bought, hasLength(1));
      });
    });

    testWidgets('closing it while paying still turns Pro on', (t) async {
      pro.use(store);
      await show(t, opener, body: () async {
        await open(t);
        store.wait = Completer();
        await t.tap(find.text('Start 7 days free'));
        await t.pump();
        await t.tap(find.byIcon(Icons.close_rounded));
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        expect(find.byType(SubscriptionScreen), findsNothing);
        store.wait!.complete();
        await t.pump();
        expect(pro.isPro, isTrue);
        expect(find.text('open'), findsOneWidget);
      });
    });

    final words = {
      ProProblem.cancelled: null,
      ProProblem.pending: 'Waiting for approval',
      ProProblem.notAllowed: 'Purchases are turned off',
      ProProblem.offline: "Can't reach the Google Play",
      ProProblem.elsewhere: 'another Fitrybe account',
      ProProblem.other: 'Something went wrong',
    };
    for (final MapEntry(key: problem, value: message) in words.entries) {
      testWidgets('a payment that is ${problem.name}', (t) async {
        pro.use(store);
        await show(t, const SubscriptionScreen(), body: () async {
          store.problem = problem;
          await t.tap(find.text('Start 7 days free'));
          await t.pump();
          await t.pump(const Duration(milliseconds: 400));
          expect(pro.isPro, isFalse);
          expect(find.byType(SnackBar),
              message == null ? findsNothing : findsOneWidget);
          if (message != null) expect(find.textContaining(message), findsOneWidget);
          // Ready to try again.
          store.problem = null;
          expect(find.text('Start 7 days free'), findsOneWidget);
        });
      });
    }

    testWidgets('a purchase that unlocked nothing says so', (t) async {
      store.afterBuying = _none;
      pro.use(store);
      await show(t, const SubscriptionScreen(), body: () async {
        await t.tap(find.text('Start 7 days free'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(find.textContaining('Pro is not on yet'), findsOneWidget);
      });
    });

    testWidgets('restoring', (t) async {
      pro.use(store);
      await show(t, opener, body: () async {
        await open(t);
        await t.tap(find.text('Restore'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(find.textContaining('No subscription found'), findsOneWidget);
        store.has['u1'] = FakeProStore.active;
        await t.tap(find.text('Restore'));
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        expect(find.byType(SubscriptionScreen), findsNothing);
        expect(find.text('Fitrybe Pro is back on'), findsOneWidget);
      });
    });

    testWidgets('plans that would not load can be tried again', (t) async {
      store.problem = ProProblem.offline;
      pro.use(store);
      await show(t, const SubscriptionScreen(), body: () async {
        expect(find.text("Couldn't load the plans."), findsOneWidget);
        expect(t.widget<TextButton>(find.widgetWithText(TextButton, 'Subscribe')).enabled,
            isFalse);
        store.problem = null;
        await t.tap(find.text('Try again'));
        await t.pump();
        await t.pump();
        expect(find.text('Yearly'), findsOneWidget);
      });
    });

    final standings = {
      'Renews on 5 Jan 2027.': FakeProStore.active,
      'Free until 5 Jan 2027, then it renews.': ProStatus(
          isActive: true, willRenew: true, isTrial: true, endsAt: DateTime(2027, 1, 5)),
      'Yours until 5 Jan 2027. It will not renew.':
          ProStatus(isActive: true, endsAt: DateTime(2027, 1, 5)),
      'Your last payment failed. Update how you pay to keep Pro.':
          const ProStatus(isActive: true, willRenew: true, hasPaymentProblem: true),
    };
    for (final MapEntry(key: line, value: status) in standings.entries) {
      testWidgets('for a subscriber: $line', (t) async {
        store.has['u1'] = status;
        pro.use(store);
        await show(t, const SubscriptionScreen(), body: () async {
          expect(find.text(line), findsOneWidget);
          expect(find.text('Manage subscription'), findsOneWidget);
          expect(find.text('Yearly'), findsNothing);
          expect(find.text('Restore'), findsNothing);
        });
      });
    }

    for (final (size, text) in [
      (const Size(320, 480), 1.6),
      (const Size(320, 568), 1.0),
      (const Size(800, 1200), 1.0),
      (const Size(740, 360), 1.3),
    ]) {
      testWidgets('fits $size at $text', (t) async {
        // The longest prices there are.
        store.forSale = const [
          ProPlan(
              isYearly: true,
              price: 'IDR 1.299.000,00',
              amount: 1299000,
              currency: 'IDR',
              perMonth: 'IDR 108.250,00',
              trial: '7 days'),
          ProPlan(
              isYearly: false, price: 'IDR 149.000,00', amount: 149000, currency: 'IDR'),
        ];
        pro.use(store);
        await show(t, const SubscriptionScreen(), size: size, text: text,
            body: () async {
          await t.scrollUntilVisible(find.text('Monthly'), 80,
              scrollable: find.byType(Scrollable).first);
          expect(find.text('Monthly'), findsOneWidget);
          expect(t.takeException(), isNull);
        });
      });
    }
  });

  group('what is locked', () {
    final now = DateTime.now();
    Map<String, dynamic> workout(DateTime at) => {
          'id': 'a${at.millisecondsSinceEpoch}',
          'type': 'Running',
          'title': 'Run',
          'distance': 5000,
          'duration': 1800,
          'calories': 300,
          'createdAt': at.toUtc().toIso8601String(),
        };
    Object? server(http.Request r) {
      if (r.url.path.endsWith('/activities/analytics')) {
        return {
          'recentActivities': [
            for (var i = 0; i < 8; i++)
              workout(now.subtract(Duration(days: i, minutes: 30))),
          ],
          'records': <dynamic>[],
          'summary': <String, dynamic>{},
        };
      }
      if (r.url.path.endsWith('/goals')) return {'goals': <dynamic>[]};
      return {};
    }

    const tab = Scaffold(body: ActivityAnalyticsTab());
    final lock = find.byIcon(Icons.lock_outline_rounded);
    Future<void> back(WidgetTester t) async {
      await t.ensureVisible(find.byIcon(Icons.chevron_left));
      await t.tap(find.byIcon(Icons.chevron_left));
      await t.pump(const Duration(milliseconds: 300));
    }

    testWidgets('insights and older months, until Pro', (t) async {
      pro.use(store);
      await show(t, tab, server: server, size: const Size(700, 5000),
          body: () async {
        expect(find.textContaining(' ready'), findsOneWidget);
        expect(find.text('Unlock'), findsOneWidget);

        await back(t);
        expect(lock, findsNothing);
        await back(t);
        // Two months back is the last free one.
        expect(lock, findsOneWidget);
        expect(find.byIcon(Icons.chevron_left), findsNothing);
        await t.tap(lock);
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
        expect(find.byType(SubscriptionScreen), findsOneWidget);

        await t.tap(find.text('Start 7 days free'));
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        expect(find.byType(SubscriptionScreen), findsNothing);
        expect(find.text('Unlock'), findsNothing);
        expect(find.textContaining(' ready'), findsNothing);
        expect(lock, findsNothing);
        await back(t);
        await back(t);

        // It ends while an older month is open: back to this one.
        store.has['u1'] = _none;
        await pro.refresh();
        await t.pump(const Duration(milliseconds: 300));
        expect(find.text('This month'), findsOneWidget);
        expect(find.text('Unlock'), findsOneWidget);
      });
    });

    testWidgets('nothing at all while Pro is not for sale', (t) async {
      await show(t, tab, server: server, size: const Size(700, 5000),
          body: () async {
        expect(find.text('Unlock'), findsNothing);
        for (var i = 0; i < 6; i++) {
          await back(t);
        }
        expect(lock, findsNothing);
      });
      await show(t, const SettingsScreen(), body: () async {
        expect(find.text('Fitrybe Pro'), findsNothing);
      });
    });

    Widget share() {
      WorkoutOutbox().resetForTests();
      return ShareWorkoutScreen(
          workout: {...workout(now), 'type': 'Yoga', 'distance': 0});
    }

    testWidgets('two of the share designs', (t) async {
      pro.use(store);
      await show(t, share(), body: () async {
        expect(find.text('Share'), findsWidgets);
        expect(find.text('Save'), findsOneWidget);
        await t.fling(find.byType(PageView), const Offset(-250, 0), 900);
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        expect(find.byType(ProTag), findsWidgets);
        expect(find.text('Save'), findsNothing);
        expect(find.text('Post'), findsOneWidget);
        await t.tap(find.text('Unlock with Pro'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
        await t.tap(find.text('Start 7 days free'));
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        expect(find.byType(ProTag), findsNothing);
        expect(find.text('Save'), findsOneWidget);
        expect(find.text('Unlock with Pro'), findsNothing);
      });
    });

    testWidgets('a locked design fits the smallest phone', (t) async {
      pro.use(store);
      await show(t, share(), size: const Size(320, 480), text: 1.6,
          body: () async {
        await t.fling(find.byType(PageView), const Offset(-250, 0), 900);
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        expect(find.text('Unlock with Pro'), findsOneWidget);
      });
    });

    testWidgets('settings says how it stands', (t) async {
      pro.use(store);
      await show(t, const SettingsScreen(), body: () async {
        expect(find.text('Insights, full history and more'), findsOneWidget);
        store.has['u1'] = FakeProStore.active;
        await pro.refresh();
        await t.pump();
        expect(find.text('Active'), findsOneWidget);
      });
    });

    testWidgets('deleting the account warns that it goes on charging', (t) async {
      pro.use(store);
      await show(t, const DeleteAccountScreen(), body: () async {
        expect(find.textContaining('does not cancel Fitrybe Pro'), findsNothing);
        store.has['u1'] = FakeProStore.active;
        await pro.refresh();
        await t.pump();
        expect(find.textContaining('does not cancel Fitrybe Pro'), findsOneWidget);
        expect(find.text('Manage subscription'), findsOneWidget);
      });
    });
  });
}
