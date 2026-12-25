import 'units.dart';
import 'when_format.dart';

/// The one figure that sums up a workout on a post: the ground it covered, or
/// how long it took when it covered none. "0.0 km" says nothing about yoga.
({String label, String value}) workoutFigure(Map<String, dynamic> activity) {
  final metres = (activity['distance'] as num?) ?? 0;
  if (metres > 0) {
    return (label: 'DISTANCE', value: Units.distance(metres, decimals: 1));
  }
  final seconds = ((activity['duration'] as num?) ?? 0).round();
  return (label: 'TIME', value: WhenFormat.duration(Duration(seconds: seconds)));
}
