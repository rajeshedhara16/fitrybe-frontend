import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../models/activity_kinds.dart';
import '../models/trybe_activity_options.dart';
import '../services/live_session.dart';
import '../services/solo_recorder.dart';
import '../services/units.dart';
import '../services/when_format.dart';
import '../services/workout_log.dart';
import '../services/workout_outbox.dart';
import '../widgets/activity_log_sheet.dart';
import '../widgets/activity_picker_sheet.dart';
import '../widgets/gps_notice.dart';
import '../widgets/live_session_banner.dart';
import 'create_post_screen.dart';
import 'record_map_screen.dart';

/// Records a workout on your own.
///
/// The workout itself lives in [LiveSession], so leaving this screen neither
/// stops the GPS nor resets the clock: Home shows a banner back to it.
class RecordScreen extends StatefulWidget {
  static const routeName = '/RecordScreen';
  const RecordScreen({super.key});

  @override
  State<RecordScreen> createState() => _RecordScreenState();
}

class _RecordScreenState extends State<RecordScreen> {
  static const Color _accent = Color(0xFFFF5722);
  static const Color _cardBg = Color(0xFF1A1A1E);

  final SoloRecorder _recorder = SoloRecorder();
  final WorkoutLog _log = WorkoutLog();
  late final Listenable _changes = Listenable.merge([
    LiveSession().notifier,
    _recorder,
    WorkoutOutbox(),
    _log,
    Units.notifier,
  ]);

  LiveSessionState get _live => LiveSession().state;
  bool get _isRecording => _recorder.isRecording;
  bool get _isPaused => _recorder.isPaused;

  /// Whether this workout is measured in distance, from the one list the
  /// whole app shares.
  bool get _showsDistance => ActivityKinds.tracksDistance(_recorder.activity);

  @override
  void initState() {
    super.initState();
    LiveSession().setViewOpen(LiveMode.solo, true);
    _recorder.load();
    _log.load();
    WorkoutOutbox().upload();
  }

  @override
  void dispose() {
    LiveSession().setViewOpen(LiveMode.solo, false);
    // A finished workout is off this screen once it has been left. It is in
    // the log, and can be shared from there.
    if (!_recorder.isRecording) {
      scheduleMicrotask(_recorder.dismissFinished);
    }
    _log.dispose();
    super.dispose();
  }

  // ── Actions ──────────────────────────────────────────────────────────────

  void _onStart() {
    HapticFeedback.heavyImpact();
    _recorder.start();
  }

  void _onTogglePause() {
    HapticFeedback.mediumImpact();
    _recorder.togglePause();
  }

  Future<void> _onStop() async {
    HapticFeedback.heavyImpact();
    await stopWorkout(context);
  }

  Future<void> _shareFinished() async {
    final saved = _recorder.finished?.saved;
    if (saved == null) return;
    HapticFeedback.mediumImpact();
    final posted = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => CreatePostScreen(activity: saved)),
    );
    if (posted == true) _recorder.dismissFinished();
  }

  Future<void> _pickActivity() async {
    if (_isRecording) return;
    HapticFeedback.mediumImpact();
    final name = await showActivityPicker(context, recent: _recorder.recent);
    if (name == null) return;
    // Choosing the next activity moves on from the last workout.
    if (_recorder.finished != null) _recorder.dismissFinished();
    _recorder.choose(name);
  }

  void _openLog() {
    HapticFeedback.mediumImpact();
    showActivityLog(context, _log);
  }

  void _openMap() {
    // The map would show a Clique's workout as if it could be controlled here.
    if (_recorder.isBusyWithClique) return;
    HapticFeedback.lightImpact();
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const RecordMapScreen()),
    );
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _changes,
          // Spread over the screen where there is room, and scrolled where
          // there is not, as on a small phone with large text.
          builder: (context, _) => LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight),
                child: IntrinsicHeight(
                  child: Column(
                    children: [
                      _buildTopBar(),
                      const SizedBox(height: 8),
                      _buildActivityPill(),
                      const SizedBox(height: 16),
                      const Spacer(),
                      _buildTimer(),
                      const SizedBox(height: 16),
                      const Spacer(),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: _recorder.finished != null
                            ? _buildFinishedSummary(_recorder.finished!)
                            : _buildMetrics(),
                      ),
                      const SizedBox(height: 16),
                      const Spacer(),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
                        child: _buildBottomActions(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    final logged = _log.saved.length + WorkoutOutbox().waiting.length;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          IconButton(
            // Leaving never ends a workout, and the arrow says so.
            tooltip: _isRecording ? 'Keep recording in the background' : 'Close',
            onPressed: () => Navigator.maybePop(context),
            icon: Icon(
              _isRecording
                  ? Icons.keyboard_arrow_down_rounded
                  : Icons.close_rounded,
              color: Colors.white,
              size: _isRecording ? 30 : 24,
            ),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 280),
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.centerLeft,
                children: [...previous, ?current],
              ),
              child: Text(
                _isPaused
                    ? 'Paused'
                    : _isRecording
                        ? 'Active Tracking'
                        : 'Record Activity',
                key: ValueKey((_isRecording, _isPaused)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.hankenGrotesk(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          if (_showsDistance && !_recorder.isBusyWithClique)
            _PressButton(
              onTap: _openMap,
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: Icon(
                  Symbols.map_rounded,
                  color: Colors.white,
                  size: 24,
                  weight: 800,
                  grade: 200,
                ),
              ),
            ),
          const SizedBox(width: 4),
          _PressButton(
            onTap: _openLog,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Icon(
                    Symbols.format_list_bulleted_rounded,
                    color: Colors.white,
                    size: 24,
                    weight: 800,
                    grade: 200,
                  ),
                ),
                if (logged > 0)
                  Positioned(
                    top: 2,
                    right: 2,
                    child: Container(
                      width: 16,
                      height: 16,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        color: _accent,
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        logged > 9 ? '9+' : '$logged',
                        textScaler: TextScaler.noScaling,
                        style: GoogleFonts.hankenGrotesk(
                          color: Colors.white,
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActivityPill() {
    return GestureDetector(
      onTap: _pickActivity,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 20),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFF1E1E22),
          borderRadius: BorderRadius.circular(30),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(activityIconFor(_recorder.activity), color: _accent, size: 18),
            const SizedBox(width: 9),
            Flexible(
              child: Text(
                _recorder.activity.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.hankenGrotesk(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.8,
                ),
              ),
            ),
            if (!_isRecording) ...[
              const SizedBox(width: 6),
              const Icon(
                Icons.keyboard_arrow_down_rounded,
                color: Colors.white54,
                size: 18,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTimer() {
    // Once stopped, the clock holds the finished time rather than snapping
    // back to zero.
    final seconds = _recorder.finished?.summary.elapsed.inSeconds ??
        (_isRecording ? _live.elapsedSeconds : 0);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              WhenFormat.stopwatch(seconds),
              style: GoogleFonts.anybody(
                color: Colors.white,
                fontSize: 72,
                fontWeight: FontWeight.w800,
                letterSpacing: 2,
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'DURATION',
          style: GoogleFonts.hankenGrotesk(
            color: Colors.white38,
            fontSize: 11,
            fontWeight: FontWeight.bold,
            letterSpacing: 2.0,
          ),
        ),
      ],
    );
  }

  Widget _buildMetrics() {
    final heartRate = _isRecording ? _live.heartRate : 0;
    final heart = _metricCard(
      label: 'HEART RATE',
      icon: Icons.favorite_outline_rounded,
      // Only from a watch, and only while the reading is recent.
      value: heartRate > 0 ? '$heartRate' : '--',
      unit: 'BPM',
    );
    final calories = _metricCard(
      label: 'CALORIES',
      icon: Icons.local_fire_department_outlined,
      value: _isRecording ? '${_live.calories}' : '0',
      unit: 'KCAL',
    );
    if (!_showsDistance) return _pair(calories, heart);

    final km = _isRecording ? _live.distanceKm : 0.0;
    final warning = _isRecording ? _live.locationWarning : null;
    return Column(
      children: [
        if (warning != null) ...[
          GpsNotice(message: warning, denial: _live.locationDenial),
          const SizedBox(height: 12),
        ],
        _pair(
          GestureDetector(
            onTap: _openMap,
            child: _metricCard(
              label: 'DISTANCE',
              icon: Icons.map_outlined,
              value: Units.fromKm(km).toStringAsFixed(2),
              unit: Units.distanceUnit.toUpperCase(),
            ),
          ),
          _metricCard(
            label: 'PACE',
            icon: Icons.speed_rounded,
            value: Units.paceClock(
                _isRecording ? livePace(_live.elapsedSeconds, km) : null),
            unit: Units.paceUnit.toUpperCase(),
          ),
        ),
        const SizedBox(height: 12),
        _pair(heart, calories),
      ],
    );
  }

  Widget _pair(Widget left, Widget right) => Row(
        children: [
          Expanded(child: left),
          const SizedBox(width: 12),
          Expanded(child: right),
        ],
      );

  Widget _buildBottomActions() {
    final Widget actions;
    final String state;
    if (_recorder.isBusyWithClique) {
      state = 'clique';
      actions = _buildCliqueNotice();
    } else if (!_isRecording) {
      state = 'idle';
      actions = _wideButton(
        'START ACTIVITY',
        icon: Icons.play_arrow_rounded,
        onTap: _onStart,
      );
    } else if (!_isPaused) {
      state = 'active';
      actions = _roundButton(
        Icons.pause_rounded,
        const Color(0xFF2A2A2D),
        _onTogglePause,
        label: 'Pause',
      );
    } else {
      state = 'paused';
      actions = Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _roundButton(
                Icons.play_arrow_rounded,
                const Color(0xFF1B8A3A),
                _onTogglePause,
                label: 'Resume',
              ),
              const SizedBox(width: 32),
              _roundButton(
                Icons.stop_rounded,
                const Color(0xFF7A1B1B),
                _onStop,
                label: 'Finish and save',
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => confirmDiscardWorkout(context),
            child: Text(
              'Discard workout',
              style: GoogleFonts.hankenGrotesk(
                color: Colors.white54,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      );
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      child: KeyedSubtree(key: ValueKey(state), child: actions),
    );
  }

  Widget _buildCliqueNotice() {
    return Column(
      children: [
        Text(
          "You're recording a Clique. Finish it before starting your own workout.",
          textAlign: TextAlign.center,
          style: GoogleFonts.hankenGrotesk(
            color: Colors.white70,
            fontSize: 13,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 14),
        _wideButton('OPEN CLIQUE', onTap: () => openLiveClique(context, _live)),
      ],
    );
  }

  Widget _wideButton(String label, {IconData? icon, required VoidCallback onTap}) {
    return _PressButton(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        height: 56,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: _accent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, color: Colors.white, size: 22),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  style: GoogleFonts.hankenGrotesk(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _roundButton(
    IconData icon,
    Color color,
    VoidCallback onTap, {
    required String label,
  }) {
    return Semantics(
      button: true,
      label: label,
      child: _PressButton(
        onTap: onTap,
        child: Container(
          width: 70,
          height: 70,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          child: Icon(icon, color: Colors.white, size: 30),
        ),
      ),
    );
  }

  /// The just-finished workout, with the option to share it as a post.
  Widget _buildFinishedSummary(FinishedWorkout finished) {
    final summary = finished.summary;
    final outbox = WorkoutOutbox();
    final isSaved = finished.saved != null;
    final refusal = outbox.find(finished.id)?.refusal;
    final isSending = !isSaved && refusal == null && outbox.isUploading;
    final km = _showsDistance ? summary.distanceKm : 0.0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(activityIconFor(summary.activityType), color: _accent, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${summary.activityType} complete',
                  style: GoogleFonts.hankenGrotesk(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              if (isSending)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white38),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              if (km > 0) ...[
                Expanded(
                  child: _summaryStat(
                      'DISTANCE',
                      Units.fromKm(km).toStringAsFixed(2),
                      Units.distanceUnit.toUpperCase()),
                ),
                Expanded(
                  child: _summaryStat(
                      'PACE',
                      Units.paceClock(livePace(summary.elapsed.inSeconds, km)),
                      Units.paceUnit.toUpperCase()),
                ),
              ],
              Expanded(
                child: _summaryStat('CALORIES', '${summary.calories}', 'KCAL'),
              ),
            ],
          ),
          if (!isSaved && !isSending) ...[
            const SizedBox(height: 14),
            Text(
              refusal == null
                  ? "Saved on this phone. It uploads by itself when you're back online."
                  : 'Saved on this phone, but Fitrybe could not accept it: $refusal',
              style: GoogleFonts.hankenGrotesk(
                color: Colors.white54,
                fontSize: 12.5,
                height: 1.4,
              ),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    _recorder.dismissFinished();
                  },
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.white24),
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                  child: Text(
                    'Done',
                    style: GoogleFonts.hankenGrotesk(
                      color: Colors.white70,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: ElevatedButton.icon(
                  // A post is tagged with the id the server gives the workout,
                  // so sharing waits for it to be uploaded.
                  onPressed: isSaved ? _shareFinished : null,
                  icon: const Icon(Icons.ios_share_rounded, size: 18),
                  label: Text(
                    isSending ? 'Saving…' : 'Share as post',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.hankenGrotesk(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _accent,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: _accent.withValues(alpha: 0.3),
                    disabledForegroundColor: Colors.white54,
                    elevation: 0,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _summaryStat(String label, String value, String unit) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.hankenGrotesk(
            color: Colors.white38,
            fontSize: 9.5,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              value,
              style: GoogleFonts.anybody(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(width: 3),
            Text(
              unit,
              style: GoogleFonts.hankenGrotesk(
                color: Colors.white38,
                fontSize: 10,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        ),
      ],
    );
  }

  Widget _metricCard({
    required String label,
    required IconData icon,
    required String value,
    required String unit,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.hankenGrotesk(
                  color: Colors.white38,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.8,
                ),
              )),
              Icon(icon, color: _accent, size: 17),
            ],
          ),
          const SizedBox(height: 14),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: value,
                  style: GoogleFonts.anybody(
                    color: Colors.white,
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                TextSpan(
                  text: ' $unit',
                  style: GoogleFonts.hankenGrotesk(
                    color: Colors.white38,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          ),
        ],
      ),
    );
  }
}

/// Minutes per kilometre so far. Null until there is enough ground for it to
/// mean anything.
double? livePace(int seconds, double km) =>
    km < 0.05 || seconds <= 0 ? null : seconds / 60 / km;

/// Ends the running workout and saves it, asking first when it is so short
/// that it was probably started by accident. True when it was ended.
Future<bool> stopWorkout(BuildContext context) async {
  final recorder = SoloRecorder();
  final elapsed = LiveSession().elapsed;
  if (elapsed < SoloRecorder.shortWorkout) {
    final save = await _ask(
      context,
      title: 'Save this workout?',
      message: 'It is only ${elapsed.inSeconds} seconds long.',
      yes: 'Save',
      no: 'Discard',
      noIsDestructive: true,
    );
    if (save == null) return false;
    if (!save) {
      await recorder.discard();
      return true;
    }
  }
  await recorder.finish();
  return true;
}

/// Throws the running workout away once the athlete has confirmed it.
Future<bool> confirmDiscardWorkout(BuildContext context) async {
  HapticFeedback.mediumImpact();
  final discard = await _ask(
    context,
    title: 'Discard this workout?',
    message: 'Its time, distance and route are deleted. This cannot be undone.',
    yes: 'Discard',
    no: 'Keep it',
    yesIsDestructive: true,
  );
  if (discard != true) return false;
  await SoloRecorder().discard();
  return true;
}

/// Asks a yes or no question. Null when it was dismissed without an answer.
Future<bool?> _ask(
  BuildContext context, {
  required String title,
  required String message,
  required String yes,
  required String no,
  bool yesIsDestructive = false,
  bool noIsDestructive = false,
}) {
  Widget button(BuildContext ctx, String label, bool answer, bool destructive) =>
      TextButton(
        onPressed: () => Navigator.pop(ctx, answer),
        child: Text(
          label,
          style: GoogleFonts.hankenGrotesk(
            color: destructive
                ? Colors.redAccent
                : answer
                    ? const Color(0xFFFF5722)
                    : Colors.white54,
            fontWeight: FontWeight.bold,
          ),
        ),
      );
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1B1B1E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(
        title,
        style: GoogleFonts.hankenGrotesk(
          color: Colors.white,
          fontWeight: FontWeight.bold,
          fontSize: 17,
        ),
      ),
      content: Text(
        message,
        style: GoogleFonts.hankenGrotesk(
          color: Colors.white70,
          fontSize: 13.5,
          height: 1.4,
        ),
      ),
      actions: [
        button(ctx, no, false, noIsDestructive),
        button(ctx, yes, true, yesIsDestructive),
      ],
    ),
  );
}

// ── Reusable press-scale button widget ────────────────────────────────────────
class _PressButton extends StatefulWidget {
  final VoidCallback onTap;
  final Widget child;

  const _PressButton({required this.onTap, required this.child});

  @override
  State<_PressButton> createState() => _PressButtonState();
}

class _PressButtonState extends State<_PressButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 90),
      reverseDuration: const Duration(milliseconds: 220),
    );
    _scale = Tween<double>(begin: 1.0, end: 0.88).animate(
      CurvedAnimation(
        parent: _ctrl,
        curve: Curves.easeOut,
        reverseCurve: Curves.elasticOut,
      ),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _onDown(TapDownDetails _) => _ctrl.forward();
  void _onUp(TapUpDetails _) {
    _ctrl.reverse();
    widget.onTap();
  }
  void _onCancel() => _ctrl.reverse();

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: _onDown,
      onTapUp: _onUp,
      onTapCancel: _onCancel,
      child: ScaleTransition(scale: _scale, child: widget.child),
    );
  }
}
