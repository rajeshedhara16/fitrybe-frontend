import 'package:flutter/foundation.dart';

import 'achievement_service.dart';
import 'api_service.dart';
import 'live_session.dart';
import 'socket_service.dart';

/// Ends a Clique workout that is over while nobody is looking at it.
///
/// The Clique screen ends the workout itself when the goal is met or the
/// session closes, but only while it is open. Leave it, and a 1-minute
/// session went on counting in the background long after the minute was up;
/// reopening it from Completed then showed a running clock and an END & SAVE
/// button for an activity that was already over.
///
/// This watches the running session from outside any screen and does the same
/// job: when the goal is met, or the session is closed for everyone, the
/// workout is stopped and saved. While the Clique screen is open it stands
/// aside and lets the screen do it, so nothing is saved twice.
class CliqueFinisher {
  CliqueFinisher._();
  static final CliqueFinisher _instance = CliqueFinisher._();
  factory CliqueFinisher() => _instance;

  bool _started = false;
  bool _busy = false;

  /// The session whose room this has made sure the socket is in, so that the
  /// news of it closing arrives even after the app was restarted.
  String? _roomFor;

  LiveSession get _live => LiveSession();

  /// Starts watching. Safe to call more than once.
  void start() {
    if (_started) return;
    _started = true;
    _live.notifier.addListener(_onTick);
    SocketService().on('clique:status_updated', _onStatus);
    _onTick();
  }

  bool get _recordingClique => _live.isActive && _live.mode == LiveMode.clique;

  void _onTick() {
    if (!_recordingClique) {
      _roomFor = null;
      return;
    }
    final id = _live.sessionId;
    if (id != null && _roomFor != id) {
      _roomFor = id;
      SocketService().joinRoom('clique:join', id);
    }
    if (_live.isViewOpen) return;
    if (_live.goalReached) _finishInBackground(endSession: true);
  }

  void _onStatus(dynamic data) {
    if (data is! Map) return;
    final id = '${data['sessionId'] ?? data['id'] ?? ''}';
    final status = '${data['status'] ?? ''}'.toUpperCase();
    if (status != 'COMPLETED' && status != 'CANCELLED') return;
    if (!_recordingClique || _live.sessionId != id || _live.isViewOpen) return;
    // Over for everyone: this athlete's leg is saved with what they covered.
    _finishInBackground(endSession: false);
  }

  Future<void> _finishInBackground({required bool endSession}) async {
    if (_busy) return;
    _busy = true;
    try {
      final summary = await stop();
      if (summary != null) await save(summary, endSession: endSession);
    } catch (e) {
      debugPrint('CliqueFinisher: could not save a finished Clique: $e');
    } finally {
      _busy = false;
    }
  }

  /// Stops the running Clique workout and returns what it measured.
  ///
  /// When a time goal has been met, the time saved is the goal itself rather
  /// than however late the finish was noticed.
  Future<LiveSessionSummary?> stop() {
    final target = _live.goalTarget;
    final cap = _live.goalType == 'Duration' && target != null && _live.goalReached
        ? Duration(seconds: (target * 60).round())
        : null;
    return _live.finish(maxElapsed: cap);
  }

  /// Saves a finished Clique workout: the activity itself, then this
  /// athlete's row on the squad leaderboard. [endSession] closes the session
  /// for everyone, which is what meeting the goal does.
  ///
  /// Returns the saved activity. Throws if the server cannot be reached, so
  /// the caller can say so.
  static Future<Map<String, dynamic>?> save(
    LiveSessionSummary summary, {
    required bool endSession,
  }) async {
    final seconds = summary.elapsed.inSeconds;
    final metres = summary.distanceMetres;
    final km = metres / 1000;

    // Saved, not posted: sharing it is the athlete's own choice afterwards.
    final activity = await ApiService.logActivity({
      'title': summary.title,
      'type': summary.activityType,
      'duration': seconds,
      'distance': metres,
      'calories': summary.calories,
      if (km > 0.01) 'avgPace': (seconds / 60) / km,
      if (summary.route.isNotEmpty) 'routeData': summary.route,
      'avgHeartRate': ?summary.averageHeartRate,
      'startTime': summary.startedAt.toUtc().toIso8601String(),
      'endTime': summary.endedAt.toUtc().toIso8601String(),
      // Marks it as a Clique workout, which keeps it out of the solo
      // recorder's history while it still counts towards stats and goals.
      'cliqueSessionId': ?summary.sessionId,
    });

    final sessionId = summary.sessionId;
    if (sessionId != null) {
      await ApiService.finishClique(
        sessionId,
        distance: metres,
        duration: seconds,
        calories: summary.calories,
        endSession: endSession,
      );
    }
    AchievementService().sync();
    return activity;
  }
}
