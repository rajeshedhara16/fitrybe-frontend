import 'dart:async';

import 'package:flutter/widgets.dart';

import 'feature_flags.dart';
import 'pro_store.dart';
import 'session_service.dart';

/// Whether the signed-in athlete has Fitrybe Pro.
///
/// Free: recording, maps, Cliques, Trybes, challenges, and the last
/// [freeMonths] months of analytics. Pro adds insights, the months before
/// that, and more share designs.
class ProService extends ChangeNotifier with WidgetsBindingObserver {
  static final ProService _instance = ProService._internal();
  factory ProService() => _instance;
  ProService._internal();

  /// Months of analytics everyone can look back over, this one included.
  static const int freeMonths = 3;

  ProStore? _store;
  StreamSubscription<void>? _changes;
  String? _userId;
  ProStatus? _status;

  /// There is something to buy on this phone. While there is not, nothing is
  /// locked.
  bool get isForSale => _store != null;

  /// Null until the store has answered for whoever is signed in.
  ProStatus? get status => _status;

  bool get isPro => _status?.isActive ?? false;

  /// Known not to have Pro. False while still asking, so someone who pays never
  /// sees a lock flash past as the app opens.
  bool get isLocked => isForSale && _status != null && !_status!.isActive;

  /// Called once as the app starts.
  void start() {
    if (!FeatureFlags.paywall) return;
    final store = RevenueCatStore.forThisPhone();
    if (store == null) {
      debugPrint('Fitrybe Pro is on, but has no RevenueCat key for this phone.');
      return;
    }
    use(store);
  }

  /// Sells through [store], or nowhere when null.
  @visibleForTesting
  void use(ProStore? store) {
    _changes?.cancel();
    SessionService().userNotifier.removeListener(_onUser);
    WidgetsBinding.instance.removeObserver(this);
    _store = store;
    _userId = null;
    _status = null;
    _changes = store?.changes.listen((_) => refresh());
    if (store != null) {
      SessionService().userNotifier.addListener(_onUser);
      WidgetsBinding.instance.addObserver(this);
      _onUser();
    }
    notifyListeners();
  }

  void _onUser() {
    final id = SessionService().userId;
    if (id == _userId) return;
    _userId = id;
    // The last person's Pro is not this one's.
    _status = null;
    notifyListeners();
    refresh();
  }

  /// It may have been cancelled or paid for in the store's own app meanwhile.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  /// Asks the store again. What was known stays when it cannot be reached.
  Future<void> refresh() async {
    final store = _store;
    final userId = _userId;
    if (store == null || userId == null) return;
    try {
      _set(userId, await store.status(userId));
    } catch (e) {
      debugPrint('Pro status could not be read: $e');
    }
  }

  void _set(String userId, ProStatus status) {
    if (userId != _userId) return;
    _status = status;
    notifyListeners();
  }

  Future<T> _ask<T>(Future<T> Function(ProStore store, String userId) ask) {
    final store = _store;
    final userId = _userId;
    if (store == null || userId == null) {
      throw const ProException(ProProblem.other);
    }
    return ask(store, userId);
  }

  /// Yearly first. Throws [ProException].
  Future<List<ProPlan>> plans() async => _ask((s, id) => s.plans(id));

  /// Whether Pro is on afterwards. Throws [ProException].
  Future<bool> buy(ProPlan plan) async => _ask((s, id) async {
        final status = await s.buy(id, plan);
        _set(id, status);
        return status.isActive;
      });

  /// Whether a subscription was found. Throws [ProException].
  Future<bool> restore() async => _ask((s, id) async {
        final status = await s.restore(id);
        _set(id, status);
        return status.isActive;
      });
}
