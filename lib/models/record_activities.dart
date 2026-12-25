import 'package:flutter/material.dart';

import 'activity_kinds.dart';

typedef RecordActivity = ({String name, IconData icon});

/// Activities the solo recorder offers. The picker, the recorder and the log
/// all draw from this list, so an activity has the same icon everywhere.
const List<RecordActivity> recordActivities = [
  (name: 'Walking', icon: Icons.directions_walk_rounded),
  (name: 'Running', icon: Icons.directions_run_rounded),
  (name: 'Hiking', icon: Icons.hiking_rounded),
  (name: 'Cycling', icon: Icons.pedal_bike_rounded),
  (name: 'Roller Skating', icon: Icons.roller_skating_rounded),
  (name: 'Skateboarding', icon: Icons.skateboarding_rounded),
  (name: 'Swimming', icon: Icons.pool_rounded),
  (name: 'Kayaking', icon: Icons.kayaking_rounded),
  (name: 'Rowing', icon: Icons.rowing_rounded),
  (name: 'Skiing', icon: Icons.downhill_skiing_rounded),
  (name: 'Snowboarding', icon: Icons.snowboarding_rounded),
  (name: 'Football', icon: Icons.sports_soccer_rounded),
  (name: 'Basketball', icon: Icons.sports_basketball_rounded),
  (name: 'Tennis', icon: Icons.sports_tennis_rounded),
  (name: 'Cricket', icon: Icons.sports_cricket_rounded),
  (name: 'Golf', icon: Icons.sports_golf_rounded),
  (name: 'Gym Workout', icon: Icons.fitness_center_rounded),
  (name: 'Badminton', icon: Icons.sports_tennis_rounded),
  (name: 'Volleyball', icon: Icons.sports_volleyball_rounded),
  (name: 'Boxing', icon: Icons.sports_mma_rounded),
  (name: 'Yoga', icon: Icons.self_improvement_rounded),
  (name: 'Martial Arts', icon: Icons.sports_martial_arts_rounded),
  (name: 'Rock Climbing', icon: Icons.landscape_rounded),
];

RecordActivity? recordActivityNamed(String? name) {
  final wanted = name?.trim().toLowerCase();
  for (final a in recordActivities) {
    if (a.name.toLowerCase() == wanted) return a;
  }
  return null;
}

/// The list split by how each activity is measured, by the same rule the
/// recorder itself uses.
List<RecordActivity> recordActivitiesBy({required bool distance}) => [
      for (final a in recordActivities)
        if (ActivityKinds.tracksDistance(a.name) == distance) a,
    ];
