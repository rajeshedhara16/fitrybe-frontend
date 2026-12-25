/// Which activities are measured by the ground they cover.
///
/// A run, a ride or a hike is measured in distance: GPS, a distance readout,
/// a pace, and calories worked out from the ground covered. A football or
/// basketball game also shows distance, since people run around, but its
/// calories come from time. Yoga, boxing or a gym session stays in one place,
/// so showing "0.00 km" for it is meaningless: those are measured by time
/// alone.
///
/// Every screen that records or shows a workout asks here, so the solo
/// recorder, Cliques and the goal pickers all agree.
class ActivityKinds {
  ActivityKinds._();

  /// Activities where getting somewhere is the workout. Distance is shown,
  /// and calories follow the ground covered.
  static const Set<String> _travel = {
    'running',
    'walking',
    'hiking',
    'cycling',
    'roller skating',
    'skateboarding',
    'scooter riding',
    'wheelchair activity',
    'dog walking',
    'nature walk',
    'commute walk',
    'commute ride',
    'kayaking',
    'canoeing',
    'paddleboarding',
    'rowing',
    'skiing',
    'snowboarding',
  };

  /// Field and court sports where people run around a lot. Distance is worth
  /// showing, but it is not the effort: ninety minutes of football burns far
  /// more than its few kilometres suggest, so calories come from time.
  static const Set<String> _runningSports = {
    'football',
    'soccer',
    'football/soccer',
    'basketball',
    'tennis',
    'rugby',
    'cricket',
    'hockey',
    'frisbee',
    'golf',
    'disc golf',
  };

  /// Swimming shows distance, but GPS barely works in water and not at all in
  /// an indoor pool. Costing it by the ground covered gave an hour of lengths
  /// 0 kcal, so its calories come from time.
  static const Set<String> _swimming = {'swimming', 'open water swimming'};

  /// Activities on wheels, skis or a board, which can go far faster than
  /// anybody on foot.
  static const Set<String> _fast = {
    'cycling',
    'commute ride',
    'roller skating',
    'skateboarding',
    'scooter riding',
    'skiing',
    'snowboarding',
  };

  /// The fastest [activity] can plausibly go, in metres per second. Anything
  /// quicker is a GPS jump, or a ride home with the workout left running.
  static double maxSpeed(String? activity) =>
      activity != null && _fast.contains(_key(activity)) ? 35 : 12;

  static String _key(String activity) => activity.trim().toLowerCase();

  /// Whether [activity] shows distance: it covers ground, or people run
  /// around while doing it. Case does not matter. Yoga, lifting, boxing or a
  /// gym session stays in one place, so it does not. Neither does an activity
  /// this list has never heard of: no distance for an unusual sport is a
  /// smaller mistake than "0.00 km" on every new kind of workout.
  static bool tracksDistance(String? activity) {
    if (activity == null) return false;
    final key = _key(activity);
    return _travel.contains(key) ||
        _runningSports.contains(key) ||
        _swimming.contains(key);
  }

  /// Whether calories for [activity] are worked out from the distance covered
  /// rather than from time. Only for [_travel]: everything else, sports and
  /// swimming included, burns calories by time and effort.
  static bool caloriesFromDistance(String? activity) =>
      activity != null && _travel.contains(_key(activity));
}
