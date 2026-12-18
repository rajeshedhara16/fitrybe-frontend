import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fitrybe/screens/auth_screens.dart';

/// The sign-in and register screens while the keyboard comes and goes.
///
/// The keyboard is slid up over several frames, as a phone does it, because
/// the faults worth catching are in between: a page that ends up in the right
/// place by way of two wrong ones is what people describe as "it jumps".
void main() {
  const keyboard = 300.0;

  Future<void> open(WidgetTester tester, Widget screen, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = const FakeViewPadding(top: 40, bottom: 24);
    tester.view.padding = const FakeViewPadding(top: 40, bottom: 24);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: screen));
    await tester.pumpAndSettle();
  }

  /// Moves the keyboard to [height], reporting where [tracked] is each frame.
  Future<List<double>> slideKeyboard(
    WidgetTester tester, {
    required double from,
    required double to,
    required Finder tracked,
  }) async {
    final seen = <double>[tester.getTopLeft(tracked).dy];
    for (var i = 1; i <= 10; i++) {
      final height = from + (to - from) * i / 10;
      tester.view.viewInsets = FakeViewPadding(bottom: height);
      tester.view.padding = FakeViewPadding(
        top: 40,
        bottom: height >= 24 ? 0 : 24 - height,
      );
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump();
      seen.add(tester.getTopLeft(tracked).dy);
    }
    await tester.pumpAndSettle();
    seen.add(tester.getTopLeft(tracked).dy);
    return seen;
  }

  Finder field(int i) => find.byType(TextFormField).at(i);
  Finder button(String label) => find.widgetWithText(ElevatedButton, label);

  bool hasFocus(WidgetTester tester, int i) => tester
      .widget<EditableText>(
        find.descendant(of: field(i), matching: find.byType(EditableText)),
      )
      .focusNode
      .hasFocus;

  final screens = {
    'sign in': (const LoginScreen(), 'Login', 2),
    'register': (const RegisterScreen(), 'Create Account', 3),
  };

  for (final MapEntry(key: name, value: (screen, label, fields))
      in screens.entries) {
    group(name, () {
      for (final size in const [Size(412, 915), Size(390, 844), Size(360, 740)]) {
        testWidgets('${size.width.toInt()}x${size.height.toInt()}: the keyboard '
            'pushes the form up once, and leaves it where it was', (tester) async {
          await open(tester, screen, size);
          final before = tester.getTopLeft(field(0)).dy;
          final spacing =
              tester.getTopLeft(button(label)).dy - tester.getTopLeft(field(0)).dy;

          await tester.tap(field(0));
          await tester.pump();
          final up = await slideKeyboard(tester,
              from: 0, to: keyboard, tracked: field(0));

          for (var i = 1; i < up.length; i++) {
            expect(up[i], lessThanOrEqualTo(up[i - 1] + 0.5),
                reason: 'it should only ever move up: $up');
          }
          expect(
            tester.getTopLeft(button(label)).dy - tester.getTopLeft(field(0)).dy,
            moreOrLessEquals(spacing),
            reason: 'nothing inside the form should move against the rest',
          );
          expect(tester.getBottomLeft(button(label)).dy,
              lessThanOrEqualTo(size.height - keyboard),
              reason: 'the button should clear the keyboard');
          expect(tester.getTopLeft(field(0)).dy, greaterThan(40 + kToolbarHeight),
              reason: 'the field should clear the bar at the top');

          final down = await slideKeyboard(tester,
              from: keyboard, to: 0, tracked: field(0));
          for (var i = 1; i < down.length; i++) {
            expect(down[i], greaterThanOrEqualTo(down[i - 1] - 0.5),
                reason: 'it should only ever move back down: $down');
          }
          expect(down.last, moreOrLessEquals(before));
        });

        testWidgets('${size.width.toInt()}x${size.height.toInt()}: Next walks '
            'through the fields without moving the page', (tester) async {
          await open(tester, screen, size);
          await tester.tap(field(0));
          await tester.pump();
          await slideKeyboard(tester, from: 0, to: keyboard, tracked: field(0));
          final settled = tester.getTopLeft(field(0)).dy;

          for (var i = 1; i < fields; i++) {
            await tester.testTextInput.receiveAction(TextInputAction.next);
            await tester.pumpAndSettle();
            expect(hasFocus(tester, i), isTrue, reason: 'field $i should be next');
            expect(tester.testTextInput.isVisible, isTrue);
            expect(tester.getTopLeft(field(0)).dy, moreOrLessEquals(settled));
          }
        });
      }

      testWidgets('on a very short screen the field being typed in stays visible',
          (tester) async {
        await open(tester, screen, const Size(320, 568));
        for (var i = 0; i < fields; i++) {
          if (i == 0) {
            await tester.ensureVisible(field(0));
            await tester.tap(field(0));
            await tester.pump();
            await slideKeyboard(tester, from: 0, to: 260, tracked: field(0));
          } else {
            await tester.testTextInput.receiveAction(TextInputAction.next);
            await tester.pumpAndSettle();
          }
          expect(tester.getTopLeft(field(i)).dy, greaterThan(40 + kToolbarHeight));
          expect(tester.getBottomLeft(field(i)).dy, lessThanOrEqualTo(568 - 260));
        }
      });

      testWidgets('everything can be reached on a short screen with no keyboard',
          (tester) async {
        await open(tester, screen, const Size(320, 568));
        final link = find.widgetWithText(
            TextButton, name == 'sign in' ? 'Register' : 'Log in');
        await tester.drag(
            find.byType(SingleChildScrollView), const Offset(0, -900));
        await tester.pumpAndSettle();
        expect(tester.getBottomLeft(link).dy, lessThanOrEqualTo(568));
      });

      testWidgets('Done on an incomplete form goes to what is missing',
          (tester) async {
        await open(tester, screen, const Size(390, 844));
        await tester.enterText(field(0), 'athlete@example.com');
        await tester.tap(field(fields - 1));
        await tester.pump();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        expect(hasFocus(tester, 1), isTrue);
        expect(tester.testTextInput.isVisible, isTrue,
            reason: 'the keyboard should not close on a form that is not done');
        expect(find.text('Please enter your password'), findsOneWidget);
      });

      testWidgets('tapping away puts the keyboard down', (tester) async {
        await open(tester, screen, const Size(390, 844));
        await tester.tap(field(0));
        await tester.pump();
        expect(hasFocus(tester, 0), isTrue);
        await tester.tapAt(const Offset(200, 130));
        await tester.pump();
        expect(hasFocus(tester, 0), isFalse);
      });
    });
  }

  testWidgets('an error appearing does not push the button under the keyboard',
      (tester) async {
    const size = Size(390, 844);
    await open(tester, const LoginScreen(), size);
    await tester.tap(field(0));
    await tester.pump();
    await slideKeyboard(tester, from: 0, to: keyboard, tracked: field(0));

    await tester.tap(button('Login'));
    await tester.pumpAndSettle();
    expect(find.text('Please enter your email'), findsOneWidget);
    expect(tester.getBottomLeft(button('Login')).dy,
        lessThanOrEqualTo(size.height - keyboard));
  });

  testWidgets('real addresses are accepted, and broken ones are not',
      (tester) async {
    await open(tester, const LoginScreen(), const Size(390, 844));
    final state = tester.state<FormFieldState<String>>(field(0));
    for (final good in [
      'a@b.co',
      'runner+fitrybe@gmail.com',
      'asha@club.online',
      'asha@example.com ', // a phone keyboard adds the space
    ]) {
      await tester.enterText(field(0), good);
      state.validate();
      await tester.pump();
      expect(state.errorText, isNull, reason: good);
    }
    for (final bad in ['', 'asha', 'asha@', 'asha@club', 'a b@c.com']) {
      await tester.enterText(field(0), bad);
      state.validate();
      await tester.pump();
      expect(state.errorText, isNotNull, reason: bad);
    }
  });
}
