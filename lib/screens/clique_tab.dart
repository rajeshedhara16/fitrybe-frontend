import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'clique_live_activity_screen.dart';
import 'synergy_orbit.dart';
import '../models/activity_kinds.dart';
import '../services/api_service.dart';
import '../services/session_service.dart';
import '../services/socket_service.dart';
import '../services/units.dart';
import '../services/when_format.dart';
import '../widgets/state_views.dart';
import '../widgets/user_avatar.dart';

class CliqueTab extends StatefulWidget {
  final ValueChanged<int>? onSubTabChanged;
  const CliqueTab({super.key, this.onSubTabChanged});

  @override
  State<CliqueTab> createState() => _CliqueTabState();
}

class _CliqueTabState extends State<CliqueTab>
    with TickerProviderStateMixin {
  final Color _accent = const Color(0xFFFF5722);
  final Color _cardBg = const Color(0xFF1E1E22);

  /// Challenges have no backend yet, so the tab is kept out of the app rather
  /// than showing an empty screen under its own heading. Everything for it is
  /// still written below: set this to true when the feature lands.
  static const bool _challengesEnabled = false;

  int _activeSegmentTab = 0; // 0: Activity, 1: Challenges (hidden), 2: Synergy
  final String _selectedCategory = 'All';

  final Set<String> _joinedUpcomingIds = {};

  List<Map<String, dynamic>> _liveActivities = [];
  List<Map<String, dynamic>> _upcomingActivities = [];
  List<Map<String, dynamic>> _completedActivities = [];

  /// Sessions whose room this tab has already joined.
  final Set<String> _watchedSessions = {};
  bool _isActivitiesLoading = true;
  String? _activitiesError;

  late AnimationController _liveBlinkController;

  @override
  void initState() {
    super.initState();
    _liveBlinkController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..repeat(reverse: true);
    _loadSessions();
    _listenForLobbyChanges();
  }

  /// Refreshes the session list when a lobby changes or a host starts one, so
  /// participant counts and LIVE/UPCOMING placement stay current.
  void _listenForLobbyChanges() {
    final socket = SocketService();
    socket.connect();
    socket.on('clique:lobby_updated', _onRemoteCliqueChange);
    socket.on('clique:started', _onRemoteCliqueChange);
    // Without this the list went on saying LIVE after a session had ended.
    socket.on('clique:status_updated', _onRemoteCliqueChange);
  }

  /// Rooms are per session, so this tab has to be in each one to hear that a
  /// session went live or finished while the list is on screen.
  void _watchSessions(List<Map<String, dynamic>> sessions) {
    final socket = SocketService();
    for (final session in sessions) {
      final id = session['id'];
      if (id is String && id.isNotEmpty && _watchedSessions.add(id)) {
        socket.joinRoom('clique:join', id);
      }
    }
  }

  void _onRemoteCliqueChange(dynamic _) {
    if (mounted) _loadSessions();
  }

  Future<void> _loadSessions() async {
    if (mounted) setState(() => _activitiesError = null);
    try {
      // Finished sessions are asked for separately, so a long history cannot
      // crowd out what is live or still to come.
      final results = await Future.wait([
        ApiService.getCliques(),
        ApiService.getCliques(status: 'COMPLETED'),
      ]);
      final sessions = results[0];
      final completed = results[1];
      if (!mounted) return;
      setState(() {
        _liveActivities = sessions
            .where((s) => '${s['status']}'.toUpperCase() == 'LIVE')
            .map(_toActivityCard)
            .toList();
        _completedActivities = completed
            .where((s) => '${s['status']}'.toUpperCase() == 'COMPLETED')
            .toList();
        _upcomingActivities = sessions
            .where((s) => '${s['status']}'.toUpperCase() == 'UPCOMING')
            .map(_toActivityCard)
            .toList();
        _isActivitiesLoading = false;
      });
      // Hear about these sessions going live or ending while the list is up.
      _watchSessions(sessions);
    } catch (e) {
      debugPrint('CliqueTab load error: $e');
      if (!mounted) return;
      setState(() {
        _isActivitiesLoading = false;
        _activitiesError = 'We could not load group activities.';
      });
    }
  }

  static const Map<String, IconData> _activityIcons = {
    'run': Icons.directions_run_rounded,
    'running': Icons.directions_run_rounded,
    'cycling': Icons.directions_bike_rounded,
    'ride': Icons.directions_bike_rounded,
    'walking': Icons.directions_walk_rounded,
    'walk': Icons.directions_walk_rounded,
    'swimming': Icons.pool_rounded,
    'open water swimming': Icons.pool_rounded,
    'hike': Icons.hiking_rounded,
    'hiking': Icons.hiking_rounded,
    'rowing': Icons.rowing_rounded,
    'kayaking': Icons.kayaking_rounded,
    'yoga': Icons.self_improvement_rounded,
    'yoga (outdoor)': Icons.self_improvement_rounded,
    'lifting': Icons.fitness_center_rounded,
    'boxing': Icons.sports_mma_rounded,
    'martial arts': Icons.sports_martial_arts_rounded,
    'tennis': Icons.sports_tennis_rounded,
    'basketball': Icons.sports_basketball_rounded,
    'football': Icons.sports_soccer_rounded,
    'soccer': Icons.sports_soccer_rounded,
    'football/soccer': Icons.sports_soccer_rounded,
    'cricket': Icons.sports_cricket_rounded,
    'skiing': Icons.downhill_skiing_rounded,
    'snowboarding': Icons.snowboarding_rounded,
    'skateboarding': Icons.skateboarding_rounded,
  };

  static IconData _iconFor(String type) =>
      _activityIcons[type.trim().toLowerCase()] ?? Icons.fitness_center_rounded;

  static String _capitalise(String s) =>
      s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

  static num _num(Object? v) => v is num ? v : 0;

  /// The squad's goal in a few words ("5 km", "30 min", "300 kcal"), or null
  /// for a session without one.
  static String? _goalText(Map session) {
    final km = _num(session['targetDistance']).toDouble();
    final secs = _num(session['targetDuration']).toInt();
    final kcal = _num(session['targetCalories']).toInt();
    if (km > 0) {
      // "5 km", but "3.1 mi" for the same goal read in miles.
      final whole = Units.fromKm(km) % 1 == 0;
      return Units.distanceKm(km, decimals: whole ? 0 : 1);
    }
    if (secs > 0) {
      return secs < 60 ? '$secs s' : WhenFormat.duration(Duration(seconds: secs));
    }
    if (kcal > 0) return '$kcal kcal';
    return null;
  }

  /// Whether [mine] reached the session's goal; null when there was none.
  static bool? _metGoal(Map session, Map mine) {
    final km = _num(session['targetDistance']).toDouble();
    final secs = _num(session['targetDuration']).toInt();
    final kcal = _num(session['targetCalories']).toInt();
    if (km > 0) return _num(mine['currentDistance']) / 1000 >= km * 0.99;
    if (secs > 0) return _num(mine['currentDuration']) >= secs - 1;
    if (kcal > 0) return _num(mine['currentCalories']) >= kcal;
    return null;
  }

  /// Everyone who actually took part: not the unanswered invites, nor those
  /// who left.
  static List<Map<String, dynamic>> _takingPart(Object? participants) =>
      ((participants as List?) ?? const [])
          .whereType<Map>()
          .map((p) => Map<String, dynamic>.from(p))
          .where((p) => const ['JOINED', 'ACTIVE', 'COMPLETED']
              .contains('${p['status'] ?? ''}'.toUpperCase()))
          .toList();

  /// "4:05" or "1:02:30".
  static String _clock(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = (seconds % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
  }

  /// "Started 12m ago", worked out from the server's start time.
  static String _sinceText(Object? startedAt) {
    final start = DateTime.tryParse('${startedAt ?? ''}')?.toLocal();
    if (start == null) return 'In progress';
    final mins = DateTime.now().difference(start).inMinutes;
    if (mins < 1) return 'Just started';
    if (mins < 60) return 'Started ${mins}m ago';
    return 'Started ${mins ~/ 60}h ${mins % 60}m ago';
  }

  /// Who did the most, in the measure that suits the activity. Only worth
  /// naming when there was someone to beat.
  static Map<String, dynamic>? _leader(
      List<Map<String, dynamic>> taking, bool tracksDistance) {
    if (taking.length < 2) return null;
    final key = tracksDistance ? 'currentDistance' : 'currentCalories';
    Map<String, dynamic>? best;
    for (final p in taking) {
      if (_num(p[key]) <= 0) continue;
      if (best == null || _num(p[key]) > _num(best[key])) best = p;
    }
    return best;
  }

  static String _firstName(Map participant) {
    final user = participant['user'];
    final name = user is Map ? '${user['firstName'] ?? ''}'.trim() : '';
    return name.isEmpty ? 'Athlete' : name;
  }

  static const List<String> _monthLabels = [
    'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
    'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
  ];

  /// Maps an API clique session onto the card shape the tab renders.
  Map<String, dynamic> _toActivityCard(Map<String, dynamic> session) {
    final type = '${session['activityType'] ?? 'Running'}';
    final participants = (session['participants'] as List?) ?? const [];
    final scheduled =
        DateTime.tryParse('${session['scheduledAt'] ?? ''}')?.toLocal() ??
            DateTime.now();
    final targetKm = (session['targetDistance'] as num?)?.toDouble() ?? 0;
    final targetSeconds = (session['targetDuration'] as num?)?.toInt() ?? 0;
    final targetKcal = (session['targetCalories'] as num?)?.toInt() ?? 0;

    // Live progress is whoever is furthest along, measured the goal's way.
    double best(String key) {
      double top = 0;
      for (final p in participants.whereType<Map>()) {
        final v = (p[key] as num?)?.toDouble() ?? 0;
        if (v > top) top = v;
      }
      return top;
    }

    final unit = Units.distanceUnit.toUpperCase();
    double progress = 0;
    String progressText;
    String target;
    if (targetKm > 0) {
      final coveredKm = best('currentDistance') / 1000;
      progress = coveredKm / targetKm;
      progressText = '${Units.fromKm(coveredKm).toStringAsFixed(1)} / '
          '${Units.fromKm(targetKm).toStringAsFixed(1)} $unit';
      target = '${Units.fromKm(targetKm).toStringAsFixed(1)} $unit Distance';
    } else if (targetSeconds > 0) {
      final goalMin = (targetSeconds / 60).round();
      final doneMin = (best('currentDuration') / 60).floor();
      progress = best('currentDuration') / targetSeconds;
      progressText = '$doneMin / $goalMin MIN';
      target = '$goalMin MIN Duration';
    } else if (targetKcal > 0) {
      final burned = best('currentCalories').round();
      progress = burned / targetKcal;
      progressText = '$burned / $targetKcal KCAL';
      target = '$targetKcal KCAL Calories';
    } else {
      // No goal: distance where it means something, otherwise calories.
      progressText = ActivityKinds.tracksDistance(type)
          ? '${Units.fromKm(best('currentDistance') / 1000).toStringAsFixed(1)} $unit'
          : '${best('currentCalories').round()} KCAL';
      target = '$type session';
    }
    final hour12 = scheduled.hour % 12 == 0 ? 12 : scheduled.hour % 12;
    final counts = (session['counts'] is Map)
        ? Map<String, dynamic>.from(session['counts'])
        : const <String, dynamic>{};

    return {
      'id': '${session['id']}',
      'title': '${session['title'] ?? 'Group activity'}',
      'clique': '${session['meetingLocation'] ?? 'Fitrybe Clique'}',
      'category': type,
      'type': type,
      'icon': _iconFor(type),
      'goal': _goalText(session),
      'hasGoal': targetKm > 0 || targetSeconds > 0 || targetKcal > 0,
      'startedAt': session['startedAt'],
      'location': '${session['meetingLocation'] ?? ''}'.trim(),
      'progress': progress.clamp(0.0, 1.0),
      'progressText': progressText,
      // Server-computed so every device agrees on the figures.
      'participantsCount': (counts['joinedCount'] as num?)?.toInt() ??
          participants.length,
      'maxParticipants': (counts['participantCount'] as num?)?.toInt() ??
          participants.length,
      'readyCount': (counts['readyCount'] as num?)?.toInt() ?? 0,
      'invitedCount': (counts['invitedCount'] as num?)?.toInt() ?? 0,
      'dateDay': '${scheduled.day}',
      'dateMonth': _monthLabels[scheduled.month - 1],
      'time':
          '$hour12:${scheduled.minute.toString().padLeft(2, '0')} ${scheduled.hour < 12 ? 'AM' : 'PM'}',
      'target': target,
      'isParticipant': participants.whereType<Map>().any(
          (p) => '${p['userId']}' == SessionService().userId),
      'participants': participants
          .whereType<Map>()
          .map((p) => Map<String, dynamic>.from(p))
          .toList(),
    };
  }

  @override
  void dispose() {
    SocketService()
      ..off('clique:lobby_updated')
      ..off('clique:started');
    _liveBlinkController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: _activeSegmentTab == 2 ? Colors.black : Colors.transparent,
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Sub-Tab Selector (Flat under-line style)
            Padding(
              padding: const EdgeInsets.only(top: 16, bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: _buildSegmentItem(0, 'Activity')),
                      if (_challengesEnabled)
                        Expanded(child: _buildSegmentItem(1, 'Challenges')),
                      Expanded(child: _buildSegmentItem(2, 'Synergy')),
                    ],
                  ),
                  Container(
                    height: 1,
                    width: double.infinity,
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ],
              ),
            ),

            // Conditional Content
            _activeSegmentTab == 0
                ? _buildActivityTab()
                : _activeSegmentTab == 1 && _challengesEnabled
                    ? _buildChallengesTab()
                    : _buildSynergyTabSection(),
          ],
        ),
      ),
    );
  }

  Widget _buildSegmentItem(int index, String label) {
    final bool isActive = _activeSegmentTab == index;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() {
          _activeSegmentTab = index;
        });
        widget.onSubTabChanged?.call(index);
      },
      child: Container(
        padding: const EdgeInsets.only(bottom: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: isActive ? _accent : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.hankenGrotesk(
            color: isActive ? _accent : Colors.white38,
            fontSize: 14,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  // --- ACTIVITY TAB ---
  Widget _buildActivityTab() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Clique Activity',
                    style: GoogleFonts.hankenGrotesk(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Move together. Stay motivated.',
                    style: GoogleFonts.hankenGrotesk(
                      color: Colors.white38,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 24),

          // Render No Activity State directly
          if (_isActivitiesLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 60),
              child: LoadingStateView(),
            )
          else if (_activitiesError != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 40),
              child: ErrorStateView(
                message: _activitiesError!,
                onRetry: _loadSessions,
              ),
            )
          else if (_liveActivities.isEmpty &&
              _upcomingActivities.isEmpty &&
              _completedActivities.isEmpty)
            _buildEmptyActivityState()
          else ...[
            if (_getFilteredLiveActivities().isNotEmpty) ...[
              // Live Activities Section
              Text(
                'LIVE NOW',
                style: GoogleFonts.hankenGrotesk(
                  color: Colors.white38,
                  fontSize: 10.5,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 12),

              // Render filtered Live Activities
              ..._getFilteredLiveActivities().map((act) => Padding(
                    padding: const EdgeInsets.only(bottom: 20),
                    child: _buildLiveActivityCardDynamic(act),
                  )),
            ],
            if (_getFilteredUpcomingActivities().isNotEmpty) ...[
              // Upcoming Section
              Text(
                'UPCOMING',
                style: GoogleFonts.hankenGrotesk(
                  color: Colors.white38,
                  fontSize: 10.5,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 12),

              // Render filtered Upcoming Activities
              ..._getFilteredUpcomingActivities().map((act) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _buildUpcomingActivityCardDynamic(act),
                  )),
            ],
            if (_completedActivities.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'COMPLETED',
                style: GoogleFonts.hankenGrotesk(
                  color: Colors.white38,
                  fontSize: 10.5,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 12),
              ..._completedActivities.map((act) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _buildCompletedActivityCard(act),
                  )),
            ],
          ],
          const SizedBox(height: 100),
        ],
      ),
    );
  }

  /// One finished session: what it was, what the goal was, what this athlete
  /// did, and who else was there.
  Widget _buildCompletedActivityCard(Map<String, dynamic> act) {
    final type = '${act['activityType'] ?? 'Activity'}';
    final tracksDistance = ActivityKinds.tracksDistance(type);
    final taking = _takingPart(act['participants']);
    final myId = SessionService().userId;
    final mine = taking.firstWhere(
      (p) => '${p['userId'] ?? ''}' == myId,
      orElse: () => <String, dynamic>{},
    );
    final iFinished = '${mine['status'] ?? ''}'.toUpperCase() == 'COMPLETED';
    final myMetres = _num(mine['currentDistance']);
    final mySeconds = _num(mine['currentDuration']).toInt();
    final myCalories = _num(mine['currentCalories']).toInt();
    final finished = taking
        .where((p) => '${p['status'] ?? ''}'.toUpperCase() == 'COMPLETED')
        .length;
    final endedAt =
        DateTime.tryParse('${act['endedAt'] ?? act['scheduledAt'] ?? ''}')
            ?.toLocal();
    final goal = _goalText(act);
    final met = iFinished ? _metGoal(act, mine) : null;
    final leader = _leader(taking, tracksDistance);

    // The status in the corner: how it went for this athlete.
    final (String chipText, Color chipColor, IconData? chipIcon) = !iFinished
        ? ('ENDED', Colors.white38, null)
        : met == true
            ? ('GOAL MET', const Color(0xFF4ADE80), Icons.check_rounded)
            : ('FINISHED', _accent, null);

    return GestureDetector(
      onTap: () async {
        HapticFeedback.lightImpact();
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => CliqueLiveActivityScreen(
              sessionId: act['id'] as String?,
              activityName: '${act['title'] ?? 'Activity'}',
              activityType: type,
              isUpcoming: false,
            ),
          ),
        );
        if (mounted) _loadSessions();
      },
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: _cardBg.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _buildActivityIconTile(type, size: 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _capitalise('${act['title'] ?? 'Activity'}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.hankenGrotesk(
                          color: Colors.white,
                          fontSize: 15.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        [
                          _capitalise(type),
                          if (endedAt != null) WhenFormat.day(endedAt),
                          if (endedAt != null) WhenFormat.time(endedAt),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.hankenGrotesk(
                          color: Colors.white38,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _buildStatusChip(chipText, chipColor, icon: chipIcon),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.035),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  _buildStat(
                    tracksDistance ? 'DISTANCE' : 'CALORIES',
                    tracksDistance
                        ? (myMetres > 0 ? Units.distance(myMetres) : '—')
                        : (myCalories > 0 ? '$myCalories kcal' : '—'),
                  ),
                  _buildStatDivider(),
                  _buildStat('TIME', mySeconds > 0 ? _clock(mySeconds) : '—'),
                  _buildStatDivider(),
                  _buildStat('GOAL', goal ?? 'Open'),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                _buildAvatarStack(taking),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '$finished of ${taking.length} finished',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.hankenGrotesk(
                      color: Colors.white54,
                      fontSize: 12,
                    ),
                  ),
                ),
                if (leader != null) ...[
                  const Icon(Icons.emoji_events_rounded,
                      color: Colors.white38, size: 15),
                  const SizedBox(width: 4),
                  Text(
                    '${leader['userId']}' == myId ? 'You' : _firstName(leader),
                    style: GoogleFonts.hankenGrotesk(
                      color: Colors.white70,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActivityIconTile(String type, {double size = 44}) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: _accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(size * 0.3),
        ),
        child: Icon(_iconFor(type), color: _accent, size: size * 0.5),
      );

  Widget _buildStatusChip(String text, Color color, {IconData? icon}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, color: color, size: 12),
              const SizedBox(width: 3),
            ],
            Text(
              text,
              style: GoogleFonts.hankenGrotesk(
                color: color,
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
              ),
            ),
          ],
        ),
      );

  Widget _buildStat(String label, String value) => Expanded(
        child: Column(
          children: [
            Text(
              label,
              style: GoogleFonts.hankenGrotesk(
                color: Colors.white38,
                fontSize: 9.5,
                fontWeight: FontWeight.bold,
                letterSpacing: 1,
              ),
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  style: GoogleFonts.hankenGrotesk(
                    color: Colors.white,
                    fontSize: 14.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ],
        ),
      );

  Widget _buildStatDivider() => Container(
        width: 1,
        height: 26,
        color: Colors.white.withValues(alpha: 0.08),
      );

  /// Overlapping faces of the people in a session, with "+N" past [max].
  Widget _buildAvatarStack(List<Map<String, dynamic>> people,
      {int max = 4, double radius = 13}) {
    if (people.isEmpty) return const SizedBox.shrink();
    final shown = people.take(max).toList();
    final extra = people.length - shown.length;
    final diameter = radius * 2 + 3; // avatar plus its ring
    final step = radius * 1.45;
    final slots = shown.length + (extra > 0 ? 1 : 0);
    return SizedBox(
      height: diameter,
      width: (slots - 1) * step + diameter,
      child: Stack(
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(
              left: i * step,
              child: _buildStackedAvatar(shown[i], radius: radius),
            ),
          if (extra > 0)
            Positioned(
              left: shown.length * step,
              child: Container(
                width: diameter,
                height: diameter,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFF2A2A2D),
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFF19191C), width: 1.5),
                ),
                child: Text(
                  '+$extra',
                  style: GoogleFonts.hankenGrotesk(
                    color: Colors.white70,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> _getFilteredLiveActivities() {
    if (_selectedCategory == 'All') return _liveActivities;
    return _liveActivities
        .where((a) => a['category'] == _selectedCategory)
        .toList();
  }

  List<Map<String, dynamic>> _getFilteredUpcomingActivities() {
    if (_selectedCategory == 'All') return _upcomingActivities;
    return _upcomingActivities
        .where((a) => a['category'] == _selectedCategory)
        .toList();
  }

  Widget _buildEmptyActivityState() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // Glowing Icon Badge
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              color: _accent.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.directions_run_rounded,
              color: _accent,
              size: 40,
            ),
          ),
          const SizedBox(height: 20),

          Text(
            'No Clique Activities Yet',
            style: GoogleFonts.hankenGrotesk(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            'Join a group workout with your friends or schedule your first Clique activity to track live together.',
            style: GoogleFonts.hankenGrotesk(
              color: Colors.white54,
              fontSize: 13.5,
              height: 1.4,
            ),
            textAlign: TextAlign.center,
          ),

        ],
      ),
    );
  }

  Widget _buildLiveActivityCardDynamic(Map<String, dynamic> act) {
    final String title = act['title'] as String;
    final String actType = act['type'] as String? ?? 'Running';
    final IconData icon = act['icon'] as IconData;
    final double progress = (act['progress'] as num).toDouble();
    final String progressText = act['progressText'] as String;
    final String? goal = act['goal'] as String?;
    final bool hasGoal = act['hasGoal'] == true;
    final String location = act['location'] as String? ?? '';
    final taking = _takingPart(act['participants']);

    int withStatus(String status) => taking
        .where((p) => '${p['status'] ?? ''}'.toUpperCase() == status)
        .length;
    final moving = withStatus('ACTIVE');
    final done = withStatus('COMPLETED');
    final waiting = withStatus('JOINED');
    final squad = [
      if (moving > 0) '$moving moving',
      if (done > 0) '$done finished',
      if (waiting > 0) '$waiting not started',
    ];

    return Container(
      decoration: BoxDecoration(
        color: _cardBg.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: _accent.withValues(alpha: 0.25)),
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: _accent.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  children: [
                    FadeTransition(
                      opacity: _liveBlinkController,
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: _accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'LIVE',
                      style: GoogleFonts.hankenGrotesk(
                        color: _accent,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              const Icon(Icons.schedule_rounded, color: Colors.white38, size: 13),
              const SizedBox(width: 4),
              Text(
                _sinceText(act['startedAt']),
                style: GoogleFonts.hankenGrotesk(
                  color: Colors.white54,
                  fontSize: 11.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              _buildActivityIconTile(actType, size: 50),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _capitalise(title),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.hankenGrotesk(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      [
                        _capitalise(actType),
                        goal != null ? 'Goal $goal' : 'No goal',
                      ].join(' · '),
                      style: GoogleFonts.hankenGrotesk(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                    if (location.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          const Icon(Icons.place_rounded,
                              color: Colors.white38, size: 12),
                          const SizedBox(width: 3),
                          Expanded(
                            child: Text(
                              location,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.hankenGrotesk(
                                color: Colors.white38,
                                fontSize: 11.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                hasGoal ? '${(progress * 100).toInt()}% of goal' : 'Best so far',
                style: GoogleFonts.hankenGrotesk(
                  color: hasGoal ? _accent : Colors.white70,
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                progressText,
                style: GoogleFonts.hankenGrotesk(
                  color: Colors.white54,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          if (hasGoal) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                backgroundColor: Colors.white10,
                valueColor: AlwaysStoppedAnimation<Color>(_accent),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              _buildAvatarStack(taking, max: 5),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  squad.isEmpty ? '${taking.length} in the squad' : squad.join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.hankenGrotesk(
                    color: Colors.white54,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton(
              onPressed: () async {
                HapticFeedback.heavyImpact();
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => CliqueLiveActivityScreen(
                      sessionId: act['id'] as String?,
                      activityName: title,
                      activityType: actType,
                      activityIcon: icon,
                    ),
                  ),
                );
                _loadSessions();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: _accent,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: const StadiumBorder(),
              ),
              child: Text(
                'Open Live Session',
                style: GoogleFonts.hankenGrotesk(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStackedAvatar(Map participant, {double radius = 14}) {
    final user = (participant['user'] is Map)
        ? Map<String, dynamic>.from(participant['user'])
        : const <String, dynamic>{};
    final name = '${user['firstName'] ?? ''} ${user['lastName'] ?? ''}'.trim();

    return Container(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0xFF19191C), width: 1.5),
      ),
      child: UserAvatar(
        url: ApiService.media(user['avatarUrl'] as String?),
        fallbackName: name.isEmpty ? 'Athlete' : name,
        radius: radius,
      ),
    );
  }

  Widget _buildUpcomingActivityCardDynamic(Map<String, dynamic> act) {
    final String id = act['id'] as String;
    final String title = act['title'] as String;
    final String actType = act['type'] as String? ?? 'Walking';
    final IconData icon = act['icon'] as IconData;
    final String dateDay = act['dateDay'] as String;
    final String dateMonth = act['dateMonth'] as String;
    final String time = act['time'] as String;
    final int pCount = act['participantsCount'] as int;
    // Membership comes from the server; the local set only covers joins made
    // in this session before the list refreshes.
    final bool isJoined =
        act['isParticipant'] == true || _joinedUpcomingIds.contains(id);
    final int displayPCount =
        (act['isParticipant'] != true && _joinedUpcomingIds.contains(id))
            ? pCount + 1
            : pCount;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardBg.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isJoined ? _accent.withValues(alpha: 0.3) : Colors.white.withValues(alpha: 0.03),
        ),
      ),
      child: Row(
        children: [
          // Date badge
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF2A2A2D),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  dateDay,
                  style: GoogleFonts.anybody(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  dateMonth,
                  style: GoogleFonts.hankenGrotesk(
                    color: Colors.white38,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),

          // Details
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _capitalise(title),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.hankenGrotesk(
                    color: Colors.white,
                    fontSize: 14.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    _capitalise(actType),
                    if (act['goal'] != null) 'Goal ${act['goal']}',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.hankenGrotesk(
                    color: Colors.white38,
                    fontSize: 11.5,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    const Icon(Icons.schedule, color: Colors.white38, size: 13),
                    const SizedBox(width: 4),
                    Text(
                      time,
                      style: GoogleFonts.hankenGrotesk(
                        color: Colors.white54,
                        fontSize: 11.5,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '• $displayPCount joined',
                      style: GoogleFonts.hankenGrotesk(
                        color: isJoined ? Colors.greenAccent : Colors.white38,
                        fontSize: 11.5,
                        fontWeight: isJoined ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // View Lobby / Join CTA
          GestureDetector(
            onTap: () async {
              HapticFeedback.lightImpact();
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => CliqueLiveActivityScreen(
                    sessionId: id,
                    isUpcoming: true,
                    scheduledTime: '$dateMonth $dateDay, $time',
                    activityName: title,
                    activityType: actType,
                    activityIcon: icon,
                  ),
                ),
              );
              _loadSessions();
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: isJoined ? _accent.withValues(alpha: 0.2) : const Color(0xFF2A2A2D),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: isJoined ? _accent : Colors.transparent,
                ),
              ),
              child: Text(
                isJoined ? 'LOBBY ✓' : 'LOBBY',
                style: GoogleFonts.hankenGrotesk(
                  color: isJoined ? _accent : Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // --- CHALLENGES TAB ---
  Widget _buildChallengesTab() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Text(
            'Challenges',
            style: GoogleFonts.hankenGrotesk(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Compete. Complete. Achieve.',
            style: GoogleFonts.hankenGrotesk(
              color: Colors.white38,
              fontSize: 12.5,
            ),
          ),
          const SizedBox(height: 20),

          // Challenges are not part of the backend yet, so this stays an
          // honest empty state instead of showing invented competitions.
          EmptyStateView(
            padding: const EdgeInsets.symmetric(vertical: 40),
            icon: Icons.emoji_events_rounded,
            title: 'No challenges yet',
            message:
                'Group challenges are coming soon. In the meantime, start a live Clique activity or chase your weekly goal.',
            actionLabel: 'See live activities',
            onAction: () {
              HapticFeedback.selectionClick();
              setState(() => _activeSegmentTab = 0);
              widget.onSubTabChanged?.call(0);
            },
          ),
          const SizedBox(height: 100),
        ],
      ),
    );
  }

  /// The Synergy tab lives in its own widget, which owns its animations and
  /// only runs them while this tab is showing.
  Widget _buildSynergyTabSection() => const SynergyOrbit();
}
