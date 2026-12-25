import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/challenge.dart';
import '../services/activity_events.dart';
import '../services/api_service.dart';
import '../services/challenge_service.dart';
import '../services/session_service.dart';
import '../services/units.dart';
import '../services/when_format.dart';
import '../widgets/challenge_sheet.dart';
import '../widgets/state_views.dart';
import '../widgets/user_avatar.dart';
import 'create_post_screen.dart';
import 'trybe_detail_screen.dart';
import 'user_profile_screen.dart';

/// One challenge: how the athlete is doing, and everyone in it.
class ChallengeDetailScreen extends StatefulWidget {
  const ChallengeDetailScreen({super.key, required this.challengeId, this.initial});

  final String challengeId;

  /// What the list already knew, drawn while the rest loads.
  final Challenge? initial;

  @override
  State<ChallengeDetailScreen> createState() => _ChallengeDetailScreenState();
}

class _ChallengeDetailScreenState extends State<ChallengeDetailScreen> {
  static const Color _accent = Color(0xFFFF5722);
  static const Color _surface = Color(0xFF1B1B1E);

  /// About the height of the athlete's own row at the bottom.
  static const double _ownBarHeight = 62;

  final ScrollController _scroll = ScrollController();
  final GlobalKey _pageKey = GlobalKey();
  final GlobalKey _summaryKey = GlobalKey();
  final GlobalKey _ownKey = GlobalKey();
  bool _showOwnBar = false;
  bool _checkingOwnBar = false;

  Challenge? _challenge;
  List<ChallengeStanding>? _standings;
  String? _error;
  bool _gone = false;
  bool _busy = false;
  int _loadId = 0;

  @override
  void initState() {
    super.initState();
    _challenge = widget.initial;
    ActivityEvents.changed.addListener(_load);
    Units.notifier.addListener(_redraw);
    _scroll.addListener(_updateOwnBar);
    _load();
  }

  @override
  void dispose() {
    ActivityEvents.changed.removeListener(_load);
    Units.notifier.removeListener(_redraw);
    _scroll.dispose();
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  void _show(ChallengeDetail detail) {
    // Anything still loading is older than this.
    _loadId++;
    setState(() {
      _challenge = detail.challenge;
      _standings = detail.standings;
      _error = null;
    });
    // The list may have moved the athlete's row.
    _updateOwnBar();
  }

  Future<void> _load() async {
    final id = ++_loadId;
    try {
      final detail = await ChallengeService.detail(widget.challengeId);
      if (!mounted || id != _loadId) return;
      _show(detail);
    } catch (e) {
      debugPrint('Challenge load error: $e');
      if (!mounted || id != _loadId) return;
      setState(() {
        _gone = e is ApiException && e.statusCode == 404;
        _error = _gone
            ? 'This challenge is no longer available.'
            : e is ApiException
                ? e.message
                : 'We could not load this challenge. Check your connection.';
      });
    }
  }

  void _retry() {
    setState(() => _error = null);
    _load();
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        backgroundColor: const Color(0xFF26262A),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        content: Text(message, style: GoogleFonts.hankenGrotesk(color: Colors.white)),
      ));
  }

  // ── Actions ────────────────────────────────────────────────────────────────

  Future<void> _run(Future<ChallengeDetail> Function() action, String failure) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final detail = await action();
      if (mounted) _show(detail);
    } catch (e) {
      if (mounted) _snack(e is ApiException ? e.message : failure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _join(Challenge challenge) {
    HapticFeedback.mediumImpact();
    _run(() => ChallengeService.join(challenge), 'Could not join. Check your connection.');
  }

  Future<void> _leave(Challenge challenge) async {
    final sure = await _confirm(
      title: 'Leave ${challenge.title}?',
      message: 'You come off the leaderboard. Your workouts are not affected, and '
          'you can join again until it ends.',
      confirmLabel: 'Leave',
    );
    if (!sure || !mounted) return;
    await _run(() => ChallengeService.leave(challenge.id),
        'Could not leave. Check your connection.');
  }

  Future<void> _edit(Challenge challenge) async {
    final saved = await ChallengeSheet.edit(context, challenge: challenge);
    if (saved == null || !mounted) return;
    setState(() => _challenge = saved);
    _snack('Challenge updated.');
  }

  Future<void> _delete(Challenge challenge) async {
    if (_busy) return;
    final people = challenge.participantCount;
    final sure = await _confirm(
      title: 'Delete ${challenge.title}?',
      message: people > 1
          ? 'It is removed for everyone, with the progress of all $people people in it. '
              'This cannot be undone.'
          : 'It is removed for everyone. This cannot be undone.',
      confirmLabel: 'Delete',
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    try {
      await ChallengeService.delete(challenge.id);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack(e is ApiException ? e.message : 'Could not delete it. Check your connection.');
    }
  }

  void _shareCompletion(Challenge challenge) {
    HapticFeedback.lightImpact();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CreatePostScreen(
          initialCaption: challenge.shareCaption,
          initialType: 'Challenge',
        ),
      ),
    );
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String confirmLabel,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(title,
            style: GoogleFonts.hankenGrotesk(
                color: Colors.white, fontWeight: FontWeight.bold, fontSize: 17)),
        content: Text(message,
            style: GoogleFonts.hankenGrotesk(
                color: Colors.white70, fontSize: 13.5, height: 1.4)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: GoogleFonts.hankenGrotesk(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel,
                style: GoogleFonts.hankenGrotesk(
                    color: Colors.redAccent, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    return result == true;
  }

  // ── UI ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final challenge = _gone ? null : _challenge;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _topBar(challenge),
            Expanded(child: _body(challenge)),
          ],
        ),
      ),
    );
  }

  /// The name and what it takes, in the same header as a Clique session. Stays
  /// put while the page scrolls.
  Widget _topBar(Challenge? challenge) {
    return Padding(
      // The back button's touch area reaches 6 past the circle that shows.
      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back_rounded, color: Colors.white, size: 20),
            tooltip: 'Back',
            style: IconButton.styleFrom(
              backgroundColor: Colors.white.withValues(alpha: 0.06),
              minimumSize: const Size(36, 36),
              fixedSize: const Size(36, 36),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            onPressed: () => Navigator.pop(context),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: challenge == null
                ? const SizedBox.shrink()
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        challenge.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.hankenGrotesk(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Icon(challenge.icon, color: _accent, size: 13),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              '${challenge.goalText} · ${challenge.datesText()}'
                                  .toUpperCase(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.hankenGrotesk(
                                color: _accent,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.6,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
          if (challenge != null) _menu(challenge) ?? const SizedBox(width: 16),
        ],
      ),
    );
  }

  Widget _body(Challenge? challenge) {
    if (challenge == null) {
      return _error == null
          ? const LoadingStateView()
          : ErrorStateView(message: _error!, onRetry: _gone ? null : _retry);
    }
    return Stack(
      key: _pageKey,
      children: [
        RefreshIndicator(
          onRefresh: _load,
          color: _accent,
          backgroundColor: _surface,
          child: ListView(
            controller: _scroll,
            physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics()),
            padding: EdgeInsets.fromLTRB(20, 10, 20,
                _ownBarHeight + 24 + MediaQuery.paddingOf(context).bottom),
            children: [
              ..._about(challenge),
              _summary(challenge),
              ..._action(challenge),
              const SizedBox(height: 30),
              ..._leaderboard(challenge),
            ],
          ),
        ),
        ?_ownRowBar(challenge),
      ],
    );
  }

  Widget? _menu(Challenge challenge) {
    final canLeave =
        challenge.isJoined && challenge.statusAt() != ChallengeStatus.ended;
    if (!challenge.canManage && !canLeave) return null;
    PopupMenuItem<String> item(String value, IconData icon, String label, {bool red = false}) {
      final color = red ? Colors.redAccent : Colors.white;
      return PopupMenuItem(
        value: value,
        child: Row(
          children: [
            Icon(icon, color: color, size: 19),
            const SizedBox(width: 12),
            Text(label, style: GoogleFonts.hankenGrotesk(color: color, fontSize: 14)),
          ],
        ),
      );
    }

    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
      color: const Color(0xFF26262A),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      onSelected: (value) {
        switch (value) {
          case 'edit':
            _edit(challenge);
          case 'leave':
            _leave(challenge);
          case 'delete':
            _delete(challenge);
        }
      },
      itemBuilder: (_) => [
        if (challenge.canManage) item('edit', Icons.edit_outlined, 'Edit name and details'),
        if (canLeave) item('leave', Icons.logout_rounded, 'Leave challenge'),
        if (challenge.canManage)
          item('delete', Icons.delete_outline_rounded, 'Delete challenge', red: true),
      ],
    );
  }

  /// For a Trybe's own challenge, whose it is and what they wrote about it. An
  /// official one has nothing to add to its goal.
  List<Widget> _about(Challenge challenge) {
    final trybe = challenge.trybeName;
    final description = challenge.isOfficial ? null : challenge.description;
    if (trybe == null && description == null) return const [];
    return [
      if (trybe != null)
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _openTrybe(challenge),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                const Icon(Icons.group_rounded, color: Colors.white38, size: 16),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    trybe,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.hankenGrotesk(
                      color: Colors.white70,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: Colors.white38, size: 18),
              ],
            ),
          ),
        ),
      if (description != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            description,
            style: GoogleFonts.hankenGrotesk(
                color: Colors.white54, fontSize: 13.5, height: 1.4),
          ),
        ),
      const SizedBox(height: 14),
    ];
  }

  void _openTrybe(Challenge challenge) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TrybeDetailScreen(
            trybeId: challenge.trybeId, title: challenge.trybeName ?? ''),
      ),
    ).then((_) {
      // They may have joined or left the Trybe there.
      if (mounted) _load();
    });
  }

  // ── Where the athlete stands ───────────────────────────────────────────────

  Widget _summary(Challenge challenge) {
    final showProgress =
        challenge.isJoined && challenge.statusAt() != ChallengeStatus.upcoming;
    return Container(
      key: _summaryKey,
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E22).withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 26, 20, 22),
            child: Column(
              children: [
                if (showProgress)
                  _ring(challenge)
                else
                  _figure(
                    challenge.number(challenge.target),
                    challenge.unitFor(challenge.target),
                    size: 54,
                  ),
                SizedBox(height: showProgress ? 20 : 12),
                Text(
                  challenge.paceText(),
                  textAlign: TextAlign.center,
                  style: GoogleFonts.hankenGrotesk(
                    color: Colors.white70,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          Container(
            height: 1,
            margin: const EdgeInsets.symmetric(horizontal: 18),
            color: Colors.white.withValues(alpha: 0.06),
          ),
          _stats(challenge),
        ],
      ),
    );
  }

  Widget _ring(Challenge challenge) {
    return SizedBox(
      width: 178,
      height: 178,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox.expand(
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: challenge.progress()),
              duration: const Duration(milliseconds: 900),
              curve: Curves.easeOutCubic,
              builder: (_, value, _) => CircularProgressIndicator(
                value: value,
                strokeWidth: 13,
                // A round cap on nothing would draw a dot at the top.
                strokeCap: value > 0 ? StrokeCap.round : StrokeCap.butt,
                backgroundColor: Colors.white.withValues(alpha: 0.07),
                valueColor: const AlwaysStoppedAnimation<Color>(_accent),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 26),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (challenge.isCompleted)
                  const Icon(Icons.check_rounded, color: _accent, size: 24),
                _figure(
                  challenge.number(challenge.shownValue(),
                      roundDown: !challenge.isCompleted),
                  'of ${challenge.amount(challenge.target)}',
                  size: 42,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _figure(String number, String caption, {required double size}) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            number,
            style: GoogleFonts.anybody(
              color: Colors.white,
              fontSize: size,
              fontWeight: FontWeight.bold,
              height: 1.1,
            ),
          ),
          Text(
            caption,
            style: GoogleFonts.hankenGrotesk(color: Colors.white54, fontSize: 13.5),
          ),
        ],
      ),
    );
  }

  Widget _stats(Challenge challenge) {
    final now = DateTime.now();
    final rank = challenge.entry?.rank;
    final (timeLabel, timeValue) = switch (challenge.statusAt(now)) {
      ChallengeStatus.upcoming => ('LASTS', _days(challenge.totalDays)),
      ChallengeStatus.active => ('LEFT', _days(challenge.daysLeft(now))),
      ChallengeStatus.ended => (
          'ENDED',
          '${challenge.endsOn.day} ${WhenFormat.month(challenge.endsOn)}'
        ),
    };
    final stats = [
      // Nobody has a place before they join.
      if (challenge.isJoined) ('PLACE', rank == null ? '–' : '#$rank'),
      ('PEOPLE', '${challenge.participantCount}'),
      (timeLabel, timeValue),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 6),
      child: Row(
        children: [
          for (var i = 0; i < stats.length; i++) ...[
            if (i > 0)
              Container(width: 1, height: 30, color: Colors.white.withValues(alpha: 0.08)),
            Expanded(child: _stat(stats[i].$1, stats[i].$2)),
          ],
        ],
      ),
    );
  }

  static String _days(int days) => days == 1 ? '1 day' : '$days days';

  Widget _stat(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          children: [
            Text(
              label,
              style: GoogleFonts.hankenGrotesk(
                color: Colors.white38,
                fontSize: 10,
                fontWeight: FontWeight.bold,
                letterSpacing: 1,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: GoogleFonts.hankenGrotesk(
                  color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _action(Challenge challenge) {
    final ended = challenge.statusAt() == ChallengeStatus.ended;
    if (challenge.isCompleted) {
      return [
        const SizedBox(height: 16),
        _button('Share to feed', () => _shareCompletion(challenge)),
      ];
    }
    if (challenge.isJoined || ended) return const [];
    if (!challenge.canJoin) {
      return [
        const SizedBox(height: 16),
        _button('Open ${challenge.trybeName ?? 'the Trybe'}', () => _openTrybe(challenge)),
        const SizedBox(height: 10),
        _note('Join the Trybe to take part.'),
      ];
    }
    return [
      const SizedBox(height: 16),
      _button('Join challenge', () => _join(challenge)),
      if (SessionService().user?['activitiesVisible'] == false) ...[
        const SizedBox(height: 10),
        _note('Your name stays hidden on the leaderboard.'),
      ],
    ];
  }

  Widget _note(String text) => Text(
        text,
        textAlign: TextAlign.center,
        style: GoogleFonts.hankenGrotesk(color: Colors.white38, fontSize: 12.5),
      );

  Widget _button(String label, VoidCallback onPressed) {
    return SizedBox(
      width: double.infinity,
      height: 50,
      child: ElevatedButton(
        onPressed: _busy ? null : onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: _accent,
          disabledBackgroundColor: _accent.withValues(alpha: 0.5),
          foregroundColor: Colors.white,
          // The theme's own padding leaves too little height for the text.
          padding: const EdgeInsets.symmetric(horizontal: 20),
          elevation: 0,
          shape: const StadiumBorder(),
        ),
        child: _busy
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
              )
            : Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.hankenGrotesk(fontSize: 14.5, fontWeight: FontWeight.bold),
              ),
      ),
    );
  }

  // ── Leaderboard ────────────────────────────────────────────────────────────

  List<Widget> _leaderboard(Challenge challenge) {
    final ended = challenge.statusAt() == ChallengeStatus.ended;
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              'Leaderboard',
              style: GoogleFonts.hankenGrotesk(
                  color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
          if (ended)
            Text(
              challenge.isFinal ? 'Final' : 'Final soon',
              style: GoogleFonts.hankenGrotesk(
                  color: Colors.white38, fontSize: 12, fontWeight: FontWeight.w600),
            ),
        ],
      ),
      ..._standingsList(challenge, ended: ended),
    ];
  }

  List<Widget> _standingsList(Challenge challenge, {required bool ended}) {
    final standings = _standings;
    if (standings == null) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 28),
          child: _error == null
              ? const LoadingStateView()
              : Column(
                  children: [
                    _note(_error!),
                    TextButton(
                      onPressed: _retry,
                      child: Text('Try again',
                          style: GoogleFonts.hankenGrotesk(
                              color: _accent, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
        ),
      ];
    }
    if (standings.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 28),
          child: _note(ended ? 'Nobody took part.' : 'Nobody has joined yet. Be the first.'),
        ),
      ];
    }
    // A podium needs three people who have done something to stand on it.
    final hasPodium = standings.length >= 3 && standings[2].rank != null;
    final rows = hasPodium ? standings.sublist(3) : standings;
    return [
      if (hasPodium) ...[
        const SizedBox(height: 22),
        _podium(challenge, standings),
      ],
      const SizedBox(height: 6),
      for (var i = 0; i < rows.length; i++) ...[
        if (i > 0) Divider(color: Colors.white.withValues(alpha: 0.06), height: 1),
        _row(challenge, rows[i], key: rows[i].isMe ? _ownKey : null),
      ],
      if (challenge.participantCount > standings.length)
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: _note('Top ${standings.length} of ${challenge.participantCount}'),
        ),
    ];
  }

  /// First in the middle and highest, second to the left, third to the right.
  Widget _podium(Challenge challenge, List<ChallengeStanding> standings) {
    return Row(
      key: standings.take(3).any((s) => s.isMe) ? _ownKey : null,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(child: _step(challenge, standings[1], const Color(0xFFB0BEC5), 58)),
        const SizedBox(width: 8),
        Expanded(child: _step(challenge, standings[0], const Color(0xFFFFC107), 84)),
        const SizedBox(width: 8),
        Expanded(child: _step(challenge, standings[2], const Color(0xFFCD7F32), 42)),
      ],
    );
  }

  Widget _step(
      Challenge challenge, ChallengeStanding standing, Color medal, double height) {
    final first = standing.rank == 1;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _profileOf(standing),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: medal, width: 2),
            ),
            child: _avatar(standing, first ? 31 : 24),
          ),
          const SizedBox(height: 8),
          Text(
            // The first name is enough here, and what there is room for.
            standing.isMe
                ? 'You'
                : standing.isPrivate
                    ? 'Private'
                    : standing.name.split(' ').first,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.hankenGrotesk(
              color: _nameColor(standing),
              fontSize: 13.5,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 1),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              challenge.amount(standing.value, roundDown: !standing.completed),
              style: GoogleFonts.hankenGrotesk(
                  color: Colors.white54, fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 10),
          Container(
            height: height,
            width: double.infinity,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: medal.withValues(alpha: 0.13),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
              border: Border(top: BorderSide(color: medal, width: 2)),
            ),
            child: FittedBox(
              child: Text(
                '${standing.rank}',
                style: GoogleFonts.anybody(
                    color: medal, fontSize: first ? 30 : 22, fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
      ),
    );
  }

  VoidCallback? _profileOf(ChallengeStanding standing) =>
      standing.userId != null && !standing.isMe
          ? () => UserProfileScreen.navigate(context, standing.userId)
          : null;

  static Color _nameColor(ChallengeStanding standing) => standing.isMe
      ? _accent
      : standing.isPrivate
          ? Colors.white54
          : Colors.white;

  Widget _avatar(ChallengeStanding standing, double radius) => standing.isPrivate
      ? CircleAvatar(
          radius: radius,
          backgroundColor: Colors.white10,
          child: Icon(Icons.person_rounded, color: Colors.white38, size: radius * 1.1),
        )
      : UserAvatar(
          url: ApiService.media(standing.avatarUrl),
          fallbackName: standing.name,
          radius: radius,
        );

  Widget _row(Challenge challenge, ChallengeStanding standing, {Key? key}) {
    return InkWell(
      key: key,
      onTap: _profileOf(standing),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            SizedBox(
              width: 30,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  standing.rank == null ? '–' : '${standing.rank}',
                  style: GoogleFonts.hankenGrotesk(
                    color: standing.isMe ? _accent : Colors.white38,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
            _avatar(standing, 18),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          standing.isMe ? 'You' : standing.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.hankenGrotesk(
                            color: _nameColor(standing),
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      if (standing.completed) ...[
                        const Icon(Icons.check_circle_rounded, color: _accent, size: 15),
                        const SizedBox(width: 5),
                      ],
                      Text(
                        challenge.amount(standing.value, roundDown: !standing.completed),
                        style: GoogleFonts.hankenGrotesk(
                          color: standing.value == 0 ? Colors.white38 : Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: (standing.value / challenge.target).clamp(0.0, 1.0),
                      minHeight: 4,
                      backgroundColor: Colors.white.withValues(alpha: 0.07),
                      valueColor: AlwaysStoppedAnimation<Color>(
                          standing.isMe || standing.completed ? _accent : Colors.white38),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The athlete's own row, slid in at the bottom while neither it nor the
  /// summary above is on screen.
  Widget? _ownRowBar(Challenge challenge) {
    final entry = challenge.entry;
    if (entry?.rank == null || _standings == null) return null;
    final session = SessionService();
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: !_showOwnBar,
        child: ExcludeSemantics(
          excluding: !_showOwnBar,
          child: AnimatedSlide(
            offset: Offset(0, _showOwnBar ? 0 : 1),
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            child: Container(
              decoration: const BoxDecoration(
                color: _surface,
                border: Border(top: BorderSide(color: Colors.white10)),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: _row(
                    challenge,
                    ChallengeStanding(
                      rank: entry!.rank,
                      value: entry.value,
                      completed: entry.isCompleted,
                      isMe: true,
                      name: session.displayName,
                      avatarUrl: session.avatarUrl,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Whether any of [key]'s widget is in the part of the page above the bar.
  bool _onScreen(GlobalKey key) {
    final box = key.currentContext?.findRenderObject();
    final page = _pageKey.currentContext?.findRenderObject();
    if (box is! RenderBox || page is! RenderBox || !box.attached || !box.hasSize) {
      return false;
    }
    final top = box.localToGlobal(Offset.zero, ancestor: page).dy;
    final pageBottom =
        page.size.height - _ownBarHeight - MediaQuery.paddingOf(context).bottom;
    return top + box.size.height > 0 && top < pageBottom;
  }

  /// Looks once the frame is laid out: while scrolling, everything is still
  /// where it was on the frame before.
  void _updateOwnBar() {
    if (_checkingOwnBar) return;
    _checkingOwnBar = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkingOwnBar = false;
      if (!mounted) return;
      final show = !_onScreen(_summaryKey) && !_onScreen(_ownKey);
      if (show != _showOwnBar) setState(() => _showOwnBar = show);
    });
  }
}
