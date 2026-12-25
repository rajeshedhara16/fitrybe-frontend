import 'package:flutter/foundation.dart';

import 'activity_events.dart';
import 'api_service.dart';

/// The athlete's own recorded workouts, newest first, kept in step with the
/// server while a screen shows them.
///
/// Clique workouts are left out: they belong to their session.
class WorkoutLog extends ChangeNotifier {
  WorkoutLog() {
    ActivityEvents.changed.addListener(load);
  }

  static const pageSize = 30;

  List<Map<String, dynamic>> _saved = const [];
  bool _isLoading = true;
  bool _failed = false;
  bool _isDisposed = false;
  int _request = 0;

  List<Map<String, dynamic>> get saved => _saved;
  bool get isLoading => _isLoading;

  /// The last load did not get through. What was loaded before is kept.
  bool get failed => _failed;

  Future<void> load() async {
    final request = ++_request;
    try {
      final rows = await ApiService.getActivities(
        limit: pageSize,
        source: 'RECORDED',
        throwOnError: true,
      );
      if (_isDisposed || request != _request) return;
      _saved = rows;
      _failed = false;
    } catch (e) {
      debugPrint('WorkoutLog load error: $e');
      if (_isDisposed || request != _request) return;
      _failed = true;
    }
    _isLoading = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    ActivityEvents.changed.removeListener(load);
    super.dispose();
  }
}
