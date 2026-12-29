import 'dart:async';

import 'package:fitrybe/services/pro_store.dart';

/// Stands in for the App Store and Google Play.
class FakeProStore implements ProStore {
  static const yearly = ProPlan(
    isYearly: true,
    price: r'$49.99',
    amount: 49.99,
    currency: 'USD',
    perMonth: r'$4.16',
    trial: '7 days',
  );
  static const monthly =
      ProPlan(isYearly: false, price: r'$8.99', amount: 8.99, currency: 'USD');

  static final active = ProStatus(
    isActive: true,
    willRenew: true,
    endsAt: DateTime(2027, 1, 5, 12),
    manageUrl: 'https://example.test/manage',
  );

  final StreamController<void> _changes = StreamController.broadcast();

  /// What each account has. Anyone not in here has nothing.
  final Map<String, ProStatus> has = {};
  List<ProPlan> forSale = const [yearly, monthly];

  /// Thrown by whatever is asked next, until cleared.
  ProProblem? problem;

  /// Holds up every answer until completed.
  Completer<void>? wait;

  ProStatus afterBuying = active;
  final List<ProPlan> bought = [];
  final List<String> asked = [];

  void change() => _changes.add(null);

  Future<T> _answer<T>(T Function() answer) async {
    await wait?.future;
    if (problem != null) throw ProException(problem!);
    return answer();
  }

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<ProStatus> status(String userId) {
    asked.add(userId);
    return _answer(() => has[userId] ?? ProStatus.none);
  }

  @override
  Future<List<ProPlan>> plans(String userId) => _answer(() => forSale);

  @override
  Future<ProStatus> buy(String userId, ProPlan plan) => _answer(() {
        bought.add(plan);
        return has[userId] = afterBuying;
      });

  @override
  Future<ProStatus> restore(String userId) =>
      _answer(() => has[userId] ?? ProStatus.none);
}
