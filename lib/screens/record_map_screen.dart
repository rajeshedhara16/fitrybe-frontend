import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:latlong2/latlong.dart';

import '../models/trybe_activity_options.dart';
import '../services/feature_flags.dart';
import '../services/live_session.dart';
import '../services/location_tracker.dart';
import '../services/solo_recorder.dart';
import '../services/units.dart';
import '../services/when_format.dart';
import '../widgets/gps_notice.dart';
import '../widgets/workout_map.dart';
import 'record_screen.dart';
import 'subscription_screen.dart';

/// The recorder with a map behind it.
///
/// It records nothing itself. The workout is the one [RecordScreen] shows, so
/// opening or closing the map changes nothing about it.
class RecordMapScreen extends StatefulWidget {
  static const routeName = '/RecordMapScreen';
  const RecordMapScreen({super.key});

  @override
  State<RecordMapScreen> createState() => _RecordMapScreenState();
}

class _RecordMapScreenState extends State<RecordMapScreen>
    with TickerProviderStateMixin {
  static const Color _accent = Color(0xFFFF5722);
  static const Color _surfaceHigh = Color(0xFF242429);
  static const double _zoom = 16.5;

  /// Shown, zoomed right out, until the phone says where it is.
  static const LatLng _nowhere = LatLng(20, 0);

  final SoloRecorder _recorder = SoloRecorder();
  final LiveSession _session = LiveSession();
  final MapController _mapController = MapController();
  final GlobalKey _sheetKey = GlobalKey();

  // The map is free while there is no Pro to buy.
  bool _isSubscribed = !FeatureFlags.paywall;
  bool _isSheetMinimized = false;

  /// Whether the map keeps the athlete in view. Dragging it away stops that
  /// until the locate button is pressed.
  bool _isFollowing = true;
  bool _isMapReady = false;
  bool _isLocating = false;

  /// Where the phone is before a workout supplies its own positions.
  LatLng? _fix;
  LocationDenial? _denial;
  LatLng? _lastFollowed;

  late final AnimationController _pulse;
  late final Listenable _changes =
      Listenable.merge([_session.notifier, _recorder, Units.notifier]);

  bool get _isRecording => _recorder.isRecording;
  bool get _isPaused => _recorder.isPaused;
  LiveSessionState get _live => _session.state;
  double get _km => _isRecording ? _live.distanceKm : 0;

  LatLng? get _here =>
      (_isRecording ? _session.tracker.lastPosition : null) ?? _fix;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
    _changes.addListener(_follow);
    _locate();
  }

  @override
  void dispose() {
    _changes.removeListener(_follow);
    _pulse.dispose();
    _mapController.dispose();
    super.dispose();
  }

  // ── Where the athlete is ─────────────────────────────────────────────────

  Future<void> _locate() async {
    // A workout being recorded has the GPS on and moves the map itself.
    if (_isLocating || (_isRecording && _session.tracker.lastPosition != null)) {
      return;
    }
    setState(() => _isLocating = true);
    LocationDenial? denial;
    LatLng? fix;
    try {
      await LocationTracker.ensurePermission();
      fix = await LocationTracker.currentFix();
    } on LocationDeniedException catch (e) {
      denial = e.reason;
    } catch (e) {
      debugPrint('Record map location error: $e');
    }
    if (!mounted) return;
    setState(() {
      _isLocating = false;
      _denial = denial;
      _fix = fix ?? _fix;
    });
    _follow();
  }

  void _recentre() {
    HapticFeedback.lightImpact();
    setState(() => _isFollowing = true);
    _lastFollowed = null;
    _follow();
    if (_here == null || !_isRecording) _locate();
  }

  /// Brings the map to the athlete, unless they have dragged it elsewhere.
  void _follow() {
    final here = _here;
    if (!mounted || !_isMapReady || !_isFollowing || here == null) return;
    if (here == _lastFollowed) return;
    final isFirst = _lastFollowed == null;
    _lastFollowed = here;
    // Centred in the part of the map the sheet leaves uncovered.
    final sheet = _sheetKey.currentContext?.size?.height ?? 0;
    final top = MediaQuery.paddingOf(context).top + 60;
    _mapController.move(
      here,
      isFirst ? _zoom : _mapController.camera.zoom,
      offset: Offset(0, (top - sheet) / 2),
    );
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

  /// Ends the workout and goes back to the recorder, which shows how it went.
  Future<void> _onStop() async {
    HapticFeedback.heavyImpact();
    final navigator = Navigator.of(context);
    if (await stopWorkout(context) && mounted) navigator.pop();
  }

  // ── Map ──────────────────────────────────────────────────────────────────

  Widget _buildMap() {
    final here = _here;
    final route = _isRecording ? _session.tracker.route : const <LatLng>[];
    return FlutterMap(
      mapController: _mapController,
      options: MapOptions(
        backgroundColor: Colors.black,
        initialCenter: here ?? _nowhere,
        initialZoom: here == null ? 2 : _zoom,
        onMapReady: () {
          _isMapReady = true;
          // The sheet's height is known once this frame is laid out.
          WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
        },
        onPositionChanged: (_, byHand) {
          if (byHand && _isFollowing) setState(() => _isFollowing = false);
        },
      ),
      children: [
        ...MapTiles.layers(context),
        ...routeLayers([...route, if (route.isNotEmpty && here != null) here]),
        if (here != null)
          MarkerLayer(
            markers: [
              Marker(point: here, width: 44, height: 44, child: _buildHereDot()),
            ],
          ),
      ],
    );
  }

  Widget _buildHereDot() {
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, dot) => Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 44 * _pulse.value,
            height: 44 * _pulse.value,
            decoration: BoxDecoration(
              color: _accent.withValues(alpha: 0.4 * (1 - _pulse.value)),
              shape: BoxShape.circle,
            ),
          ),
          ?dot,
        ],
      ),
      child: Container(
        width: 14,
        height: 14,
        decoration: BoxDecoration(
          color: _accent,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 2.5),
        ),
      ),
    );
  }

  // ── Build Locked Map Placeholder (For Non-Subscribed Users) ────────────────
  Widget _buildNonSubscribedMapPlaceholder() {
    return Stack(
      fit: StackFit.expand,
      children: [
        // Real Dark Street Map Tile Layer (Non-functional/Non-interactive)
        FlutterMap(
          options: MapOptions(
            initialCenter: _here ?? _nowhere,
            initialZoom: 15.0,
            interactionOptions:
                const InteractionOptions(flags: InteractiveFlag.none),
          ),
          children: [
            ...MapTiles.layers(context),
          ],
        ),

        // Translucent Glassmorphic Lock Upgrade Card
        Align(
          alignment: const Alignment(0.0, -0.32),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 36, sigmaY: 36),
                child: Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2A2A2E).withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.18),
                      width: 1.2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.5),
                        blurRadius: 35,
                        spreadRadius: 5,
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 54,
                        height: 54,
                        decoration: BoxDecoration(
                          color: _accent.withValues(alpha: 0.18),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _accent.withValues(alpha: 0.5),
                          ),
                        ),
                        child: Icon(
                          Icons.lock_rounded,
                          color: _accent,
                          size: 26,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'TRYBE PREMIUM',
                        style: GoogleFonts.hankenGrotesk(
                          color: _accent,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Unlock GPS Route Mapping',
                        style: GoogleFonts.hankenGrotesk(
                          color: Colors.white,
                          fontSize: 19,
                          fontWeight: FontWeight.bold,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Interactive map trace, elevation profiles and live GPS route tracking are available exclusively for Subscribed members.',
                        style: GoogleFonts.hankenGrotesk(
                          color: Colors.white60,
                          fontSize: 12.5,
                          height: 1.4,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton(
                          onPressed: () async {
                            HapticFeedback.heavyImpact();
                            final result = await Navigator.push<bool>(
                              context,
                              MaterialPageRoute(
                                builder: (context) => const SubscriptionScreen(),
                              ),
                            );
                            if (result == true && mounted) {
                              setState(() {
                                _isSubscribed = true;
                              });
                            }
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _accent,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: const StadiumBorder(),
                          ),
                          child: Text(
                            'UNLOCK MAPS WITH PREMIUM',
                            style: GoogleFonts.hankenGrotesk(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ── Sheet ────────────────────────────────────────────────────────────────

  /// What stands in the way of measuring, or of showing where the athlete is.
  Widget? _buildNotice() {
    if (_isRecording) {
      final warning = _live.locationWarning;
      return warning == null
          ? null
          : GpsNotice(message: warning, denial: _live.locationDenial);
    }
    final denial = _denial;
    if (denial != null) {
      return GpsNotice(
        message: LocationDeniedException(denial).message,
        denial: denial,
      );
    }
    if (_here != null) return null;
    return GpsNotice(
      message: _isLocating
          ? 'Finding your location…'
          : "Couldn't find your location. Try again outdoors.",
    );
  }

  void _setMinimized(bool value) {
    if (_isSheetMinimized == value) return;
    HapticFeedback.lightImpact();
    setState(() => _isSheetMinimized = value);
    // Re-centre once the sheet has finished changing height.
    Future.delayed(const Duration(milliseconds: 340), () {
      _lastFollowed = null;
      _follow();
    });
  }

  Widget _buildSheet() {
    final notice = _buildNotice();
    return GestureDetector(
      onTap: _isSheetMinimized ? () => _setMinimized(false) : null,
      onVerticalDragEnd: (details) {
        final speed = details.primaryVelocity ?? 0;
        if (speed.abs() > 100) _setMinimized(speed > 0);
      },
      child: ClipRRect(
        key: _sheetKey,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 36, sigmaY: 36),
          child: Container(
            color: const Color(0xFF141417).withValues(alpha: 0.55),
            // Never over the header: past this the figures scroll instead.
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height -
                  MediaQuery.paddingOf(context).top -
                  90,
            ),
            padding: EdgeInsets.fromLTRB(
              20,
              12,
              20,
              MediaQuery.paddingOf(context).bottom +
                  (_isSheetMinimized ? 12 : 20),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 42,
                  height: 4.5,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    child: AnimatedCrossFade(
                  crossFadeState: _isSheetMinimized
                      ? CrossFadeState.showSecond
                      : CrossFadeState.showFirst,
                  duration: const Duration(milliseconds: 300),
                  firstChild: Column(
                    children: [
                      if (notice != null) ...[
                        notice,
                        const SizedBox(height: 14),
                      ],
                      _buildFigures(),
                      const SizedBox(height: 24),
                      _buildControls(),
                    ],
                  ),
                  secondChild: _buildSmallFigures(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String get _distanceText => Units.fromKm(_km).toStringAsFixed(2);
  String get _timeText =>
      WhenFormat.stopwatch(_isRecording ? _live.elapsedSeconds : 0);

  Widget _buildFigures() {
    final heartRate = _isRecording ? _live.heartRate : 0;
    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: _bigFigure(
                  'DISTANCE', _distanceText, Units.distanceUnit.toUpperCase()),
            ),
            const SizedBox(width: 12),
            Expanded(child: _bigFigure('DURATION', _timeText, null)),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _buildBentoCard(
                'AVG PACE',
                Units.paceClock(
                    _isRecording ? livePace(_live.elapsedSeconds, _km) : null),
                Units.paceUnit,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildBentoCard(
                'CALORIES',
                _isRecording ? '${_live.calories}' : '0',
                'kcal',
                hasAccentBorder: true,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildBentoCard(
                'HEART RATE',
                heartRate > 0 ? '$heartRate' : '--',
                'bpm',
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _bigFigure(String label, String value, String? unit,
      {double size = 42, double labelSize = 11}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: GoogleFonts.hankenGrotesk(
            color: Colors.white38,
            fontSize: labelSize,
            fontWeight: FontWeight.bold,
            letterSpacing: 1,
          ),
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text.rich(
            TextSpan(
              text: value,
              style: GoogleFonts.hankenGrotesk(
                color: Colors.white,
                fontSize: size,
                fontWeight: FontWeight.w800,
              ),
              children: [
                if (unit != null)
                  TextSpan(
                    text: ' $unit',
                    style: GoogleFonts.hankenGrotesk(
                      color: Colors.white38,
                      fontSize: math.max(11, size / 3),
                      fontWeight: FontWeight.bold,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSmallFigures() {
    return Row(
      children: [
        Expanded(
          child: _bigFigure('DISTANCE', _distanceText, Units.distanceUnit,
              size: 24, labelSize: 8),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: _bigFigure('TIME', _timeText, null, size: 24, labelSize: 8),
        ),
        const SizedBox(width: 16),
        GestureDetector(
          onTap: _isRecording ? _onTogglePause : _onStart,
          child: Container(
            width: 46,
            height: 46,
            decoration:
                const BoxDecoration(color: _accent, shape: BoxShape.circle),
            child: Icon(
              _isRecording && !_isPaused
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
              color: Colors.white,
              size: 24,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildControls() {
    if (!_isRecording) {
      return _button('START ACTIVITY',
          icon: Icons.play_arrow_rounded, onPressed: _onStart);
    }
    if (!_isPaused) {
      return _button('PAUSE',
          icon: Icons.pause_rounded, onPressed: _onTogglePause);
    }
    return Row(
      children: [
        Expanded(
          child: _button('RESUME',
              onPressed: _onTogglePause,
              color: Colors.white,
              textColor: Colors.black),
        ),
        const SizedBox(width: 14),
        Expanded(child: _button('FINISH & SAVE', onPressed: _onStop)),
      ],
    );
  }

  Widget _button(
    String label, {
    IconData? icon,
    required VoidCallback onPressed,
    Color color = _accent,
    Color textColor = Colors.white,
  }) {
    return SizedBox(
      width: double.infinity,
      height: 56,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: color,
          foregroundColor: textColor,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          shape: const StadiumBorder(),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, color: textColor, size: 22),
                const SizedBox(width: 8),
              ],
              Text(
                label,
                style: GoogleFonts.hankenGrotesk(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBentoCard(
    String label,
    String value,
    String unit, {
    bool hasAccentBorder = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
      decoration: BoxDecoration(
        color: _surfaceHigh,
        borderRadius: BorderRadius.circular(20),
        border: hasAccentBorder
            ? const Border(
                bottom: BorderSide(color: Color(0xFFFF5722), width: 3),
              )
            : Border.all(color: Colors.white.withValues(alpha: 0.04)),
      ),
      child: Column(
        children: [
          Text(
            label,
            style: GoogleFonts.hankenGrotesk(
              color: Colors.white38,
              fontSize: 10,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: GoogleFonts.hankenGrotesk(
              color: Colors.white,
              fontSize: 19,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            unit,
            style: GoogleFonts.hankenGrotesk(
              color: Colors.white38,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  // ── Header ───────────────────────────────────────────────────────────────

  Widget _buildHeader() {
    return Row(
      children: [
        _round(Icons.arrow_back_rounded, 'Back', () => Navigator.pop(context)),
        const SizedBox(width: 10),
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: _surfaceHigh.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(activityIconFor(_recorder.activity),
                      color: _accent, size: 18),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      _recorder.activity.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.hankenGrotesk(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        _round(
          _isFollowing ? Icons.my_location_rounded : Icons.location_searching_rounded,
          'Show where I am',
          _recentre,
        ),
      ],
    );
  }

  Widget _round(IconData icon, String label, VoidCallback onPressed) {
    return IconButton(
      tooltip: label,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(44),
        backgroundColor: _surfaceHigh.withValues(alpha: 0.9),
      ),
      icon: Icon(icon, color: Colors.white, size: 20),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sheet = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(0, 0, 12, 4),
          child: MapCredit(),
        ),
        ListenableBuilder(listenable: _changes, builder: (_, _) => _buildSheet()),
      ],
    );
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: _isSubscribed
                ? ListenableBuilder(
                    listenable: _changes, builder: (_, _) => _buildMap())
                : _buildNonSubscribedMapPlaceholder(),
          ),
          Positioned(
            top: MediaQuery.paddingOf(context).top + 10,
            left: 16,
            right: 16,
            child: ListenableBuilder(
                listenable: _changes, builder: (_, _) => _buildHeader()),
          ),
          Positioned(left: 0, right: 0, bottom: 0, child: sheet),
        ],
      ),
    );
  }
}
