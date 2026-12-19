import 'package:flutter/foundation.dart';

/// Tells screens that show workouts or goals that what is on the server has
/// changed: a workout saved, imported from a watch or deleted, a Clique
/// finished, a goal edited, or the app coming back to the foreground.
///
/// Screens listen and reload, so a figure on screen never waits for the
/// athlete to leave a tab and come back.
class ActivityEvents {
  ActivityEvents._();

  /// Goes up by one on every change. The value means nothing on its own.
  static final ValueNotifier<int> changed = ValueNotifier<int>(0);

  static void notifyChanged() => changed.value++;
}
