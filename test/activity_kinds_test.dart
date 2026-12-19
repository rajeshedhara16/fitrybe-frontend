import 'package:flutter_test/flutter_test.dart';
import 'package:fitrybe/models/activity_kinds.dart';

void main() {
  test('activities that cover ground show distance', () {
    for (final a in ['Running', 'Cycling', 'Hiking', 'Walking', 'Rowing', 'Open Water Swimming']) {
      expect(ActivityKinds.tracksDistance(a), isTrue, reason: a);
    }
  });

  test('sports where people run around show distance too', () {
    for (final a in ['Football/Soccer', 'Football', 'Basketball', 'Tennis', 'Rugby', 'Cricket']) {
      expect(ActivityKinds.tracksDistance(a), isTrue, reason: a);
    }
  });

  test('activities done in one place do not', () {
    for (final a in ['Yoga', 'Yoga (Outdoor)', 'Boxing', 'Lifting', 'Gym Workout', 'Martial Arts']) {
      expect(ActivityKinds.tracksDistance(a), isFalse, reason: a);
    }
  });

  test('only travel is costed by distance; sports burn by time', () {
    expect(ActivityKinds.caloriesFromDistance('Running'), isTrue);
    expect(ActivityKinds.caloriesFromDistance('Cycling'), isTrue);
    expect(ActivityKinds.caloriesFromDistance('Basketball'), isFalse);
    expect(ActivityKinds.caloriesFromDistance('Football/Soccer'), isFalse);
    expect(ActivityKinds.caloriesFromDistance('Yoga'), isFalse);
  });

  test('case and stray spaces do not matter', () {
    expect(ActivityKinds.tracksDistance('  running '), isTrue);
    expect(ActivityKinds.tracksDistance('BASKETBALL'), isTrue);
    expect(ActivityKinds.tracksDistance('YOGA'), isFalse);
  });

  test('an unknown or missing activity shows no distance', () {
    expect(ActivityKinds.tracksDistance('Underwater Basket Weaving'), isFalse);
    expect(ActivityKinds.tracksDistance(null), isFalse);
  });
}
