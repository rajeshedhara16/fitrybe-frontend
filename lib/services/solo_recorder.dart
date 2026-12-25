import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/record_activities.dart';
import 'live_session.dart';
import 'workout_outbox.dart';

/// The workout that has just been stopped, held until it is dismissed so its
/// figures can be read and shared.
class FinishedWorkout {
  const FinishedWorkout({required this.id, required this.summary});

  final String id;
  final LiveSessionSummary summary;

  /// What the server saved, once it has. Sharing needs the id in it.
  Map<String, dynamic>? get saved => WorkoutOutbox().uploaded(id);
}

/// The solo recorder: which activity is chosen, and starting and stopping it.
///
/// The recorder screen and its map are two views of this one recorder. They
/// used to be two recorders, so opening the map during a run offered to start
/// a second one, always a walk.
class SoloRecorder extends ChangeNotifier {
  SoloRecorder._();
  static final SoloRecorder _instance = SoloRecorder._();
  factory SoloRecorder() => _instance;

  static const _recentKey = 'fitrybe_recent_activities';
  static const _recentCount = 3;

  /// Shorter than this is more likely a stray tap than a workout, so the
  /// athlete is asked before it is saved.
  static const shortWorkout = Duration(seconds: 30);

  LiveSession get _live => LiveSession();

  String _chosen = recordActivities.first.name;
  bool _hasChosen = false;
  List<String> _recent = const [];
  FinishedWorkout? _finished;

  bool get isRecording => _live.isActive && _live.mode == LiveMode.solo;
  bool get isPaused => isRecording && _live.isPaused;

  /// A Clique is being recorded. There is one GPS and one workout at a time.
  bool get isBusyWithClique => _live.isActive && _live.mode == LiveMode.clique;

  /// What is being recorded, or what START would record.
  String get activity => isRecording ? _live.state.activityType : _chosen;

  /// The activities recorded last, newest first.
  List<String> get recent => _recent;

  FinishedWorkout? get finished => _finished;

  /// Picks up where the athlete left off: the last activity is chosen again.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _recent = (prefs.getStringList(_recentKey) ?? const [])
          .where((name) => recordActivityNamed(name) != null)
          .toList();
      if (!_hasChosen && _recent.isNotEmpty) _chosen = _recent.first;
      notifyListeners();
    } catch (e) {
      debugPrint('SoloRecorder load error: $e');
    }
  }

  void choose(String activity) {
    if (isRecording) return;
    _chosen = activity;
    _hasChosen = true;
    notifyListeners();
  }

  /// Starts recording the chosen activity. False when a workout is already
  /// running, a Clique's included.
  Future<bool> start() async {
    if (_live.isActive) return false;
    _finished = null;
    _recent = [_chosen, ..._recent.where((a) => a != _chosen)]
        .take(_recentCount)
        .toList();
    notifyListeners();
    unawaited(_saveRecent());
    // Everything up to the GPS is set up at once; the GPS answers in its own
    // time and must not hold the screen up.
    await _live.start(
      mode: LiveMode.solo,
      activityType: _chosen,
      title: _chosen,
    );
    return true;
  }

  Future<void> _saveRecent() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_recentKey, _recent);
    } catch (e) {
      debugPrint('SoloRecorder save error: $e');
    }
  }

  void togglePause() {
    if (isRecording) _live.togglePause();
  }

  /// Ends the workout and saves it: onto the phone first, then to the server.
  /// The activity saved is the one that was recorded, whatever is on screen.
  Future<void> finish() async {
    if (!isRecording) return;
    String? id;
    final summary = await _live.finish(
      keep: (summary) async {
        if (summary.elapsed.inSeconds < 1) return;
        id = await WorkoutOutbox().add(summary);
      },
    );
    if (summary == null) return;
    _chosen = summary.activityType;
    _finished = id == null ? null : FinishedWorkout(id: id!, summary: summary);
    notifyListeners();
    unawaited(WorkoutOutbox().upload());
  }

  /// Throws the running workout away.
  Future<void> discard() async {
    if (!isRecording) return;
    _chosen = _live.state.activityType;
    await _live.discard();
    notifyListeners();
  }

  void dismissFinished() {
    _finished = null;
    notifyListeners();
  }

  @visibleForTesting
  void resetForTests() {
    _chosen = recordActivities.first.name;
    _hasChosen = false;
    _recent = const [];
    _finished = null;
  }
}
