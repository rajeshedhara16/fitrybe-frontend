import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../models/activity_kinds.dart';
import 'achievement_service.dart';
import 'api_service.dart';
import 'live_session.dart';
import 'phone_store.dart';
import 'session_service.dart';

/// A finished workout still on the phone, waiting to reach the server.
class PendingWorkout {
  PendingWorkout({
    required this.id,
    required this.userId,
    required this.payload,
    this.refusal,
  });

  /// The phone's own id for it. Sent along, so the server can tell a second
  /// attempt from a second workout.
  final String id;

  /// Whose workout it is. A phone can be handed to someone else in between.
  final String? userId;

  /// What the server is sent.
  final Map<String, dynamic> payload;

  /// Why the server would not take it. Null while it is simply waiting.
  String? refusal;

  Map<String, dynamic> toJson() =>
      {'id': id, 'userId': userId, 'payload': payload, 'refusal': refusal};

  static PendingWorkout? fromJson(Object? raw) {
    if (raw is! Map || raw['id'] is! String || raw['payload'] is! Map) return null;
    return PendingWorkout(
      id: raw['id'] as String,
      userId: raw['userId'] as String?,
      payload: Map<String, dynamic>.from(raw['payload'] as Map),
      refusal: raw['refusal'] as String?,
    );
  }
}

/// Keeps every finished workout on the phone until the server has it.
///
/// A workout used to live only in the request that saved it, so finishing a
/// run with no signal lost the run. Now it is written down first and sent
/// afterwards: straight away, then every minute, and whenever the app opens or
/// comes back to the front.
class WorkoutOutbox extends ChangeNotifier {
  WorkoutOutbox._();
  static final WorkoutOutbox _instance = WorkoutOutbox._();
  factory WorkoutOutbox() => _instance;

  static const _name = 'workouts_to_upload';
  static const retryEvery = Duration(minutes: 1);

  final List<PendingWorkout> _waiting = [];

  /// What the server answered for workouts sent since the app opened.
  final Map<String, Map<String, dynamic>> _uploaded = {};
  final Set<String> _removed = {};

  Future<void>? _loading;
  Future<void>? _uploading;
  Timer? _retry;

  /// The signed-in athlete's workouts that are still only on this phone,
  /// newest first.
  List<PendingWorkout> get waiting =>
      _waiting.where(_isMine).toList().reversed.toList();

  bool get isUploading => _uploading != null;

  /// The saved workout, once the server has [id].
  Map<String, dynamic>? uploaded(String id) => _uploaded[id];

  PendingWorkout? find(String id) {
    for (final w in _waiting) {
      if (w.id == id) return w;
    }
    return null;
  }

  static bool _isMine(PendingWorkout w) =>
      w.userId == null || w.userId == SessionService().userId;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final text = await PhoneStore.read(_name);
    if (text == null) return;
    try {
      final known = _waiting.map((w) => w.id).toSet();
      final stored = (jsonDecode(text) as List)
          .map(PendingWorkout.fromJson)
          .whereType<PendingWorkout>()
          .where((w) => !known.contains(w.id));
      _waiting.insertAll(0, stored);
      notifyListeners();
    } catch (e) {
      debugPrint('WorkoutOutbox could not read what was waiting: $e');
    }
  }

  Future<void> _save() => _waiting.isEmpty
      ? PhoneStore.delete(_name)
      : PhoneStore.write(_name, jsonEncode(_waiting.map((w) => w.toJson()).toList()));

  /// Writes a finished workout down and returns its id. Sending it is
  /// [upload]'s job.
  Future<String> add(LiveSessionSummary summary) async {
    await load();
    final id = _newId();
    _waiting.add(PendingWorkout(
      id: id,
      userId: SessionService().userId,
      payload: payloadFor(summary, id),
    ));
    await _save();
    notifyListeners();
    return id;
  }

  static Map<String, dynamic> payloadFor(LiveSessionSummary summary, String id) {
    final covers = ActivityKinds.tracksDistance(summary.activityType);
    final seconds = summary.elapsed.inSeconds;
    final km = covers ? summary.distanceKm : 0.0;
    return {
      'clientId': id,
      'title': summary.title,
      'type': summary.activityType,
      'duration': seconds,
      'distance': km * 1000,
      'calories': summary.calories,
      if (km > 0) 'avgPace': (seconds / 60) / km,
      'avgHeartRate': ?summary.averageHeartRate,
      'startTime': summary.startedAt.toUtc().toIso8601String(),
      'endTime': summary.endedAt.toUtc().toIso8601String(),
      if (covers && summary.route.length > 1) 'routeData': summary.route,
    };
  }

  /// Sends everything that is waiting. Calls made while it is already sending
  /// share that run, and go round once more for anything added since.
  Future<void> upload() async {
    await load();
    while (_uploading != null) {
      await _uploading;
    }
    if (!_waiting.any(_canSend)) return;
    final run = _uploading = _sendAll();
    notifyListeners();
    await run;
  }

  bool _canSend(PendingWorkout w) => _isMine(w) && w.refusal == null;

  Future<void> _sendAll() async {
    try {
      for (final workout in _waiting.where(_canSend).toList()) {
        if (!_waiting.contains(workout)) continue;
        if (!await _send(workout)) break;
      }
    } finally {
      _uploading = null;
      _retry?.cancel();
      _retry = _waiting.any(_canSend) ? Timer(retryEvery, upload) : null;
      notifyListeners();
    }
  }

  /// Sends one. False when there is no point trying the next one yet.
  Future<bool> _send(PendingWorkout workout) async {
    try {
      final saved = await ApiService.logActivity(workout.payload);
      _waiting.remove(workout);
      await _save();
      if (_removed.remove(workout.id)) {
        // Deleted while it was on its way.
        final id = saved?['id'];
        if (id is String) await ApiService.deleteActivity(id);
        return true;
      }
      _uploaded[workout.id] = saved ?? const {};
      notifyListeners();
      // So a badge it earned appears right away.
      unawaited(AchievementService().sync().catchError((_) {}));
      return true;
    } on ApiException catch (e) {
      debugPrint('WorkoutOutbox: the server answered ${e.statusCode}: ${e.message}');
      // Signed out, rate limited or a server in trouble all pass. Anything
      // else is about this workout, and sending it again changes nothing.
      final passes = const {401, 408, 429}.contains(e.statusCode) || e.statusCode >= 500;
      if (passes) return false;
      workout.refusal = e.message;
      await _save();
      return true;
    } catch (e) {
      debugPrint('WorkoutOutbox: not sent yet: $e');
      return false;
    }
  }

  /// Drops a workout that has not been uploaded, because the athlete deleted
  /// it.
  Future<void> remove(String id) async {
    final workout = find(id);
    if (workout == null) return;
    if (isUploading) _removed.add(id);
    _waiting.remove(workout);
    await _save();
    notifyListeners();
  }

  /// A random version 4 UUID.
  static String _newId() {
    final random = Random.secure();
    final b = List.generate(16, (_) => random.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final hex = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}'
        '-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  @visibleForTesting
  void resetForTests() {
    _retry?.cancel();
    _retry = null;
    _waiting.clear();
    _uploaded.clear();
    _removed.clear();
    _loading = null;
    _uploading = null;
  }
}
