import 'package:flutter/widgets.dart';

/// The one navigator the whole app runs under, reachable without a
/// `BuildContext`.
///
/// Tapping a notification has to open a screen, and the code that handles the
/// tap is not a widget: a notification tapped while Fitrybe was closed is
/// delivered before any screen exists at all. This is how that code reaches
/// the navigator.
class AppNavigator {
  AppNavigator._();

  static final GlobalKey<NavigatorState> key = GlobalKey<NavigatorState>();

  static NavigatorState? get navigator => key.currentState;

  /// A context under the navigator, for pushing routes and showing sheets.
  /// Null before the first frame, which is exactly the case a cold-start
  /// notification has to wait for.
  static BuildContext? get context => key.currentContext;

  /// Which bottom-bar tab the app should be showing, paired with a counter.
  ///
  /// The counter is what makes asking for the tab you are already on work:
  /// a plain `ValueNotifier<int>` set to the same value notifies nobody, so a
  /// second notification of the same kind would do nothing.
  static final ValueNotifier<({int tab, int seq})> requestedTab =
      ValueNotifier<({int tab, int seq})>((tab: 0, seq: 0));

  /// Bottom-bar positions, named so callers do not pass bare numbers around.
  static const int homeTab = 0;
  static const int trybesTab = 1;
  static const int activityTab = 2;
  static const int cliqueTab = 3;
  static const int notificationsTab = 4;

  /// Brings a tab forward, closing anything stacked on top of it first — a
  /// notification arriving while the athlete is three screens deep should
  /// land them where it points, not behind whatever they had open.
  static void goToTab(int tab) {
    navigator?.popUntil((route) => route.isFirst);
    requestedTab.value = (tab: tab, seq: requestedTab.value.seq + 1);
  }
}
