import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'edit_profile_screen.dart';
import 'achievements_screen.dart';
import '../services/api_service.dart';
import '../services/units.dart';
import '../services/session_service.dart';
import '../widgets/state_views.dart';
import '../widgets/activity_heatmap.dart';
import '../widgets/user_avatar.dart';
import '../models/achievement_model.dart';
import '../widgets/achievement_badge_widget.dart';
import '../services/health_service.dart';
import '../services/achievement_service.dart';
import 'package:share_plus/share_plus.dart';
import 'post_detail_screen.dart';
import '../widgets/post_options_sheet.dart';


class ProfileTab extends StatefulWidget {
  final String? userId;
  const ProfileTab({super.key, this.userId});

  @override
  State<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<ProfileTab> with SingleTickerProviderStateMixin {
  final Color _accent = const Color(0xFFFF5722);
  final Color _cardBg = const Color(0xFF1F1F22);

  // Post Likes state
  /// Posts with a like or unlike still on its way to the server.
  final Set<String> _likeBusy = {};

  late AnimationController _streakController;

  Map<String, dynamic> _stats = const {};

  /// Whether [_stats] holds real counts. Until then the header shows a dash:
  /// a zero there reads as "no followers", not "still loading".
  bool _statsLoaded = false;

  /// The last counts seen for each profile, so reopening one shows them at
  /// once while fresh ones load, rather than starting from nothing.
  static final Map<String, Map<String, dynamic>> _statsCache = {};

  Map<String, dynamic> _analytics = const {};
  List<Map<String, dynamic>> _myPosts = [];
  Map<String, dynamic> _otherUser = {};
  bool _isFollowing = false;
  bool _blockedByMe = false;
  bool _isLoading = true;

  bool get _isOwnProfile =>
      widget.userId == null || widget.userId == SessionService().userId;

  /// Someone else's profile whose owner has hidden their workouts. The server
  /// already withholds the data; this is about not drawing an empty grid that
  /// reads as though they never train.
  bool get _workoutsHidden =>
      !_isOwnProfile && _otherUser['activitiesVisible'] == false;

  String? get _targetUserId =>
      _isOwnProfile ? SessionService().userId : widget.userId;

  String? get _bannerUrl {
    if (_isOwnProfile) return SessionService().bannerUrl;
    return ApiService.media(_otherUser['bannerUrl'] as String? ?? _otherUser['banner'] as String?);
  }

  String? get _avatarUrl {
    if (_isOwnProfile) return SessionService().avatarUrl;
    return ApiService.media(_otherUser['avatarUrl'] as String? ?? _otherUser['avatar'] as String?);
  }

  String get _displayName {
    if (_isOwnProfile) return SessionService().displayName;
    final fn = '${_otherUser['firstName'] ?? ''}'.trim();
    final ln = '${_otherUser['lastName'] ?? ''}'.trim();
    final full = '$fn $ln'.trim();
    if (full.isNotEmpty) return full;
    return '${_otherUser['name'] ?? _otherUser['username'] ?? 'Fitrybe Athlete'}';
  }

  String? get _location {
    final value = _isOwnProfile
        ? (SessionService().user?['location'] as String?)?.trim()
        : (_otherUser['location'] as String?)?.trim();
    return (value == null || value.isEmpty) ? null : value;
  }

  String? get _bio {
    final value = _isOwnProfile
        ? (SessionService().user?['bio'] as String?)?.trim()
        : (_otherUser['bio'] as String?)?.trim();
    return (value == null || value.isEmpty) ? null : value;
  }



  /// The activities picked during onboarding, straight from the profile.
  ///
  /// These are a stated preference, not a derived one — the athlete chose them,
  /// so they are shown as chosen rather than inferred from whatever happens to
  /// be logged most.
  List<String> get _favouriteActivities {
    final Object? raw;
    if (_isOwnProfile) {
      raw = SessionService().user?['activityInterests'];
    } else {
      raw = _otherUser['activityInterests'];
    }
    if (raw is! List) return const [];
    return raw.map((e) => '$e'.trim()).where((e) => e.isNotEmpty).toList();
  }

  /// Opens the profile editor, refreshing on the way back so a changed
  /// selection shows immediately.
  Future<void> _openEditProfile() async {
    HapticFeedback.lightImpact();
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const EditProfileScreen()),
    );
    if (mounted) setState(() {});
  }

  String get _joinedLabel {
    final raw = _isOwnProfile
        ? (SessionService().user == null ? null : SessionService().user!['createdAt'])
        : _otherUser['createdAt'];
    final created = DateTime.tryParse('${raw ?? ''}');
    if (created == null) return 'New member';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return 'Joined ${months[created.month - 1]} ${created.year}';
  }

  @override
  void initState() {
    super.initState();
    HealthService().fetchTodayHealthData();
    _streakController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    );
    // Trigger progress circle animation on load
    _streakController.forward();
    final cached = _statsCache[_targetUserId];
    if (cached != null) {
      _stats = cached;
      _statsLoaded = true;
    }
    _load();
    if (_isOwnProfile) {
      AchievementService().sync();
    }
  }

  /// Loads the header counts, the activity figures and the posts, each on its
  /// own. They used to load as one: a hiccup in any of the three left all of
  /// them unset, and a failed profile request came back empty, so the header
  /// showed 0 followers, 0 following and 0 posts until a manual refresh.
  Future<void> _load() async {
    final userId = _targetUserId;
    if (userId == null) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }
    final own = _isOwnProfile;
    await Future.wait([
      _loadProfile(userId, own: own),
      _loadAnalytics(userId, own: own),
      _loadPosts(userId),
    ]);
  }

  /// The counts, and for someone else's profile who they are and whether you
  /// follow them. A failed request keeps what is on screen and tries again a
  /// couple of times, rather than showing zeros as if they were real.
  Future<void> _loadProfile(String userId, {required bool own}) async {
    const retryAfter = [Duration(seconds: 2), Duration(seconds: 5)];
    for (var attempt = 0;; attempt++) {
      try {
        final profile =
            await ApiService.getUserProfile(userId, throwOnError: true);
        if (!mounted) return;
        final user = (profile['user'] as Map?)?.cast<String, dynamic>();
        final stats = (profile['stats'] as Map?)?.cast<String, dynamic>();
        if (own && user != null) SessionService().update(user);
        setState(() {
          if (stats != null) {
            _stats = stats;
            _statsLoaded = true;
            _statsCache[userId] = stats;
          }
          if (!own) {
            _otherUser = user ?? const {};
            _isFollowing = profile['isFollowing'] == true;
            _blockedByMe = profile['blockedByMe'] == true;
          }
        });
        return;
      } catch (e) {
        debugPrint('ProfileTab: profile load failed (attempt ${attempt + 1}): $e');
        // A missing or hidden profile will not appear by asking again; a
        // dropped connection, a busy server or a rate limit may clear.
        final gaveUp = e is ApiException &&
            e.statusCode >= 400 &&
            e.statusCode < 500 &&
            e.statusCode != 429;
        if (gaveUp || attempt >= retryAfter.length) return;
        await Future.delayed(retryAfter[attempt]);
        if (!mounted) return;
      }
    }
  }

  /// Their own figures, filtered by the server to what they let others see.
  /// Without the user id the grid fell back to the viewer's own phone data
  /// and presented it as this person's. A failed request leaves what is shown.
  Future<void> _loadAnalytics(String userId, {required bool own}) async {
    try {
      final analytics =
          await ApiService.getAnalytics(userId: own ? null : userId);
      if (mounted && analytics.isNotEmpty) {
        setState(() => _analytics = analytics);
      }
    } catch (e) {
      debugPrint('ProfileTab: analytics load failed: $e');
    }
  }

  Future<void> _loadPosts(String userId) async {
    try {
      final posts = await ApiService.getFeed(authorId: userId, limit: 30);
      if (mounted) setState(() => _myPosts = posts);
    } catch (e) {
      debugPrint('ProfileTab: posts load failed: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _toggleFollow() async {
    final targetId = widget.userId;
    if (targetId == null) return;
    HapticFeedback.lightImpact();
    final newStatus = !_isFollowing;
    setState(() {
      _isFollowing = newStatus;
      final currentFollowers = (_stats['followerCount'] as num?)?.toInt() ?? 0;
      final updatedStats = Map<String, dynamic>.from(_stats);
      updatedStats['followerCount'] =
          newStatus ? currentFollowers + 1 : (currentFollowers - 1).clamp(0, 999999);
      _stats = updatedStats;
      _statsCache[targetId] = updatedStats;
    });
    final success = await ApiService.setFollowing(targetId, newStatus);
    if (!success && mounted) {
      _load();
    }
  }

  /// Likes or unlikes a post on this profile. Shown straight away, saved to the
  /// server, and put back if the server refuses. The like used to change only
  /// on screen and vanish on the next refresh.
  Future<void> _toggleProfilePostLike(Map<String, dynamic> post) async {
    final postId = '${post['id'] ?? ''}';
    if (postId.isEmpty || _likeBusy.contains(postId)) return;

    HapticFeedback.lightImpact();
    final wasLiked = post['likedByMe'] == true;
    final count = (post['likeCount'] as num?)?.toInt() ?? 0;
    setState(() {
      _likeBusy.add(postId);
      post['likedByMe'] = !wasLiked;
      post['likeCount'] = wasLiked ? (count - 1).clamp(0, count) : count + 1;
    });

    final ok = await ApiService.setLiked(postId, !wasLiked);
    if (!mounted) return;
    setState(() {
      _likeBusy.remove(postId);
      if (!ok) {
        post['likedByMe'] = wasLiked;
        post['likeCount'] = count;
      }
    });
  }

  /// Blocks or unblocks this person. Blocking asks first; unblocking does not,
  /// since it only undoes something the athlete chose.
  Future<void> _toggleBlock() async {
    final targetId = widget.userId;
    if (targetId == null) return;
    final blocking = !_blockedByMe;
    if (blocking && !await PostOptions.confirmBlock(context, _displayName)) return;
    if (!mounted) return;

    HapticFeedback.mediumImpact();
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ApiService.setBlocked(targetId, blocking);
      messenger.showSnackBar(SnackBar(
        backgroundColor: _cardBg,
        content: Text(
          blocking ? '$_displayName is blocked.' : '$_displayName is unblocked.',
          style: GoogleFonts.hankenGrotesk(color: Colors.white70),
        ),
      ));
      if (!mounted) return;
      setState(() => _isLoading = true);
      await _load();
    } catch (e) {
      messenger.showSnackBar(SnackBar(
        backgroundColor: _cardBg,
        content: Text(
          e is ApiException ? e.message : 'Could not update the block. Try again.',
          style: GoogleFonts.hankenGrotesk(color: Colors.white70),
        ),
      ));
    }
  }

  void _showProfileMenu() {
    HapticFeedback.mediumImpact();
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1B1B1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  _blockedByMe ? Icons.lock_open_rounded : Icons.block_rounded,
                  color: _blockedByMe ? Colors.white70 : Colors.redAccent,
                ),
                title: Text(
                  _blockedByMe ? 'Unblock $_displayName' : 'Block $_displayName',
                  style: GoogleFonts.hankenGrotesk(
                    color: _blockedByMe ? Colors.white : Colors.redAccent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _toggleBlock();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Formats large follower counts as "1.2k".
  /// A header count, or a dash until the real one has loaded.
  String _headerCount(String key) =>
      _statsLoaded ? _compact(_stats[key] as num?) : '–';

  static String _compact(num? value) {
    final v = (value ?? 0).toInt();
    if (v < 1000) return '$v';
    return '${(v / 1000).toStringAsFixed(1)}k';
  }

  @override
  void dispose() {
    _streakController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 16),

          // Profile Header Banner & Avatar Stack
          _buildProfileHeaderCard(),
          const SizedBox(height: 24),

          // Fitness Summary Title
          Text(
            'Fitness Summary',
            style: GoogleFonts.anybody(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),

          // Bento Grid Layout
          if (_workoutsHidden) _buildWorkoutsHiddenCard() else _buildBentoGrid(),
          const SizedBox(height: 24),

          // Achievements Showcase. Only on your own profile: the badge list is the
          // signed-in athlete's, so on anyone else's profile it showed your
          // badges as if they were theirs.
          if (_isOwnProfile) ...[
            _buildAchievementsSection(),
            const SizedBox(height: 24),
          ],

          // Consistency Heatmap
          if (!_workoutsHidden) ...[
            _buildConsistencySection(),
            const SizedBox(height: 24),
          ],

          // Favorite Activities
          _buildFavoritesSection(),
          const SizedBox(height: 24),

          // My Posts (from PostStore)
          _buildMyPostsSection(),
          const SizedBox(height: 100),
        ],
      ),
    );
  }

  Widget _buildProfileHeaderCard() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: _cardBg.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.04)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Stack(
          children: [
            // Banner Background Image
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 120,
              child: Opacity(
                opacity: 0.3,
                child: _bannerUrl == null
                    ? Container(color: _accent.withValues(alpha: 0.35))
                    : Image.network(
                        _bannerUrl!,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            Container(color: _accent.withValues(alpha: 0.35)),
                      ),
              ),
            ),

            // Content Column
            Padding(
              padding: const EdgeInsets.all(20.0),
              child: Column(
                children: [
                  const SizedBox(height: 60),

                  // Avatar
                  Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.black, width: 4),
                      boxShadow: [
                        BoxShadow(
                          color: _accent.withValues(alpha: 0.2),
                          blurRadius: 16,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    child: UserAvatar(
                      url: _avatarUrl,
                      fallbackName: _displayName,
                      radius: 44,
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Profile details
                  Text(
                    _displayName,
                    style: GoogleFonts.anybody(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),

                  // Metadata tags
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (_location != null) ...[
                        const Icon(Icons.location_on_rounded, color: Colors.white38, size: 14),
                        const SizedBox(width: 4),
                        Text(
                          _location!,
                          style: GoogleFonts.hankenGrotesk(color: Colors.white54, fontSize: 12),
                        ),
                        const SizedBox(width: 12),
                      ],
                      const Icon(Icons.calendar_month_rounded, color: Colors.white38, size: 14),
                      const SizedBox(width: 4),
                      Text(
                        _joinedLabel,
                        style: GoogleFonts.hankenGrotesk(color: Colors.white54, fontSize: 12),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Bio, only when there is one: no placeholder line.
                  if (_bio != null) ...[
                    Text(
                      _bio!,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.hankenGrotesk(
                        color: Colors.white70,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 16),
                  ] else
                    const SizedBox(height: 4),

                  // CTAs
                  Row(
                    children: [
                      if (_isOwnProfile) ...[
                        Expanded(
                          child: GestureDetector(
                            onTap: () {
                              HapticFeedback.lightImpact();
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => const EditProfileScreen(),
                                ),
                              );
                            },
                            child: Container(
                              height: 40,
                              decoration: BoxDecoration(
                                color: _accent,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                'Edit Profile',
                                style: GoogleFonts.hankenGrotesk(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                      ] else ...[
                        Expanded(
                          child: GestureDetector(
                            onTap: _blockedByMe ? _toggleBlock : _toggleFollow,
                            child: Container(
                              height: 40,
                              decoration: BoxDecoration(
                                color: _isFollowing || _blockedByMe ? Colors.transparent : _accent,
                                borderRadius: BorderRadius.circular(20),
                                border: _isFollowing || _blockedByMe ? Border.all(color: Colors.white24) : null,
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                _blockedByMe ? 'Unblock' : _isFollowing ? 'Following' : 'Follow',
                                style: GoogleFonts.hankenGrotesk(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        child: GestureDetector(
                          onTap: () {
                            HapticFeedback.lightImpact();
                            SharePlus.instance.share(ShareParams(
                              text: "Check out $_displayName's profile on FiTrybe! 💪",
                            ));
                          },
                          child: Container(
                            height: 40,
                            decoration: BoxDecoration(
                              color: Colors.transparent,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: Colors.white12),
                            ),
                            alignment: Alignment.center,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.share_rounded, color: Colors.white70, size: 14),
                                const SizedBox(width: 6),
                                Text(
                                  'Share',
                                  style: GoogleFonts.hankenGrotesk(
                                    color: Colors.white70,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (!_isOwnProfile) ...[
                        const SizedBox(width: 12),
                        GestureDetector(
                          onTap: _showProfileMenu,
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: Colors.white12),
                            ),
                            child: const Icon(Icons.more_horiz_rounded, color: Colors.white70, size: 18),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (_blockedByMe) ...[
                    const SizedBox(height: 14),
                    Text(
                      'You blocked $_displayName. You will not see each other\'s posts, and neither of you can follow or message the other.',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.hankenGrotesk(color: Colors.white54, fontSize: 12.5, height: 1.4),
                    ),
                  ],
                  const SizedBox(height: 20),

                  // Divider
                  Container(
                    height: 1,
                    color: Colors.white.withValues(alpha: 0.04),
                  ),
                  const SizedBox(height: 16),

                  // Stats metrics
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _buildHeaderStat(
                          _headerCount('followerCount'), 'FOLLOWERS'),
                      _buildHeaderStat(
                          _headerCount('followingCount'), 'FOLLOWING'),
                      _buildHeaderStat(_headerCount('postCount'), 'POSTS'),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeaderStat(String num, String label) {
    return Column(
      children: [
        Text(
          num,
          style: GoogleFonts.anybody(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: GoogleFonts.hankenGrotesk(
            color: Colors.white38,
            fontSize: 9,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.5,
          ),
        ),
      ],
    );
  }

  Map<String, dynamic> get _summary =>
      (_analytics['summary'] as Map?)?.cast<String, dynamic>() ?? const {};

  /// Dates (day-precision) on which the athlete recorded an activity.
  Set<DateTime> get _activityDays {
    final raw = (_analytics['recentActivities'] as List?) ?? const [];
    return raw
        .whereType<Map>()
        .map((a) => DateTime.tryParse('${a['createdAt'] ?? ''}')?.toLocal())
        .whereType<DateTime>()
        .map((d) => DateTime(d.year, d.month, d.day))
        .toSet();
  }

  /// Consecutive days ending today (or yesterday, so a rest-day-so-far
  /// morning does not read as a broken streak).
  int get _currentStreak {
    final days = _activityDays;
    if (days.isEmpty) return 0;
    final now = DateTime.now();
    var cursor = DateTime(now.year, now.month, now.day);
    if (!days.contains(cursor)) {
      cursor = cursor.subtract(const Duration(days: 1));
      if (!days.contains(cursor)) return 0;
    }
    var streak = 0;
    while (days.contains(cursor)) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    return streak;
  }

  int get _bestStreak {
    final days = _activityDays.toList()..sort();
    if (days.isEmpty) return 0;
    var best = 1;
    var run = 1;
    for (var i = 1; i < days.length; i++) {
      if (days[i].difference(days[i - 1]).inDays == 1) {
        run++;
        best = run > best ? run : best;
      } else {
        run = 1;
      }
    }
    return best;
  }

  Widget _buildWorkoutsHiddenCard() {
    return _buildBentoCard(
      child: Row(
        children: [
          Icon(Icons.lock_outline_rounded, color: _accent, size: 22),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              'This athlete keeps their workouts private.',
              style: GoogleFonts.hankenGrotesk(
                color: Colors.white70,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBentoGrid() {
    return Builder(
      builder: (context) {
        // Activities only. The phone's health distance is the day's walking,
        // not activities, so it never stands in, not even while loading.
        final totalDistanceKm =
            (_summary['totalDistanceKm'] as num?)?.toDouble() ?? 0.0;
        final totalWorkouts = (_summary['totalWorkouts'] as num?)?.toInt() ?? 0;
        final totalHours =
            (_summary['totalDurationHours'] as num?)?.toDouble() ?? 0;

        return Column(
          children: [
            // Total Distance card
            _buildBentoCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.route_rounded, color: _accent, size: 18),
                          const SizedBox(width: 8),
                          Text(
                            'TOTAL DISTANCE',
                            style: GoogleFonts.hankenGrotesk(
                              color: Colors.white38,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  RichText(
                    text: TextSpan(
                      text: '${Units.fromKm(totalDistanceKm).toStringAsFixed(1)} ',
                      style: GoogleFonts.anybody(
                        color: Colors.white,
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                      ),
                      children: [
                        TextSpan(
                          text: Units.distanceUnit,
                          style: GoogleFonts.hankenGrotesk(
                            color: Colors.white38,
                            fontSize: 14,
                            fontWeight: FontWeight.normal,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        const SizedBox(height: 10),

        // Row of stats and streak
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Left column with Activities & Active Hours
              Expanded(
                child: Column(
                  children: [
                    Expanded(
                      child: _buildBentoCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              'ACTIVITIES',
                              style: GoogleFonts.hankenGrotesk(
                                color: Colors.white38,
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '$totalWorkouts',
                              style: GoogleFonts.anybody(
                                color: Colors.white,
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: _buildBentoCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              'ACTIVE HOURS',
                              style: GoogleFonts.hankenGrotesk(
                                color: Colors.white38,
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${totalHours.toStringAsFixed(1)}h',
                              style: GoogleFonts.anybody(
                                color: Colors.white,
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),

              // Right column — Streak card (dark + fire watermark)
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: _cardBg.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: Colors.white.withValues(alpha: 0.03)),
                  ),
                  child: Stack(
                    children: [
                      // Fire watermark — bottom-right
                      Positioned(
                        right: -8,
                        bottom: -8,
                        child: Opacity(
                          opacity: 0.06,
                          child: Icon(
                            Icons.local_fire_department_rounded,
                            color: _accent,
                            size: 88,
                          ),
                        ),
                      ),

                      // Content
                      Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Label
                          Text(
                            'CURRENT STREAK',
                            style: GoogleFonts.hankenGrotesk(
                              color: Colors.white38,
                              fontSize: 8.5,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 0.5,
                            ),
                          ),
                          // Fire icon + streak count
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.local_fire_department_rounded,
                                color: _accent,
                                size: 28,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '$_currentStreak ${_currentStreak == 1 ? 'Day' : 'Days'}',
                                style: GoogleFonts.anybody(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                          // Best streak
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Best',
                                style: GoogleFonts.hankenGrotesk(
                                  color: Colors.white38,
                                  fontSize: 9.5,
                                ),
                              ),
                              Text(
                                '$_bestStreak ${_bestStreak == 1 ? 'Day' : 'Days'}',
                                style: GoogleFonts.anybody(
                                  color: Colors.white54,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  },
);
}

  Widget _buildBentoCard({required Widget child, double? height}) {
    return Container(
      height: height,
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardBg.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.03)),
      ),
      child: child,
    );
  }

  Widget _buildAchievementsSection() {
    return ValueListenableBuilder<List<AchievementBadge>>(
      valueListenable: AchievementService().badgesNotifier,
      builder: (context, allBadges, _) =>
          _buildAchievementsContent(allBadges),
    );
  }

  Widget _buildAchievementsContent(List<AchievementBadge> allBadges) {
    final showcaseBadges = allBadges.where((b) => b.unlocked).take(8).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Achievements',
              style: GoogleFonts.anybody(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const AchievementsScreen()),
                );
              },
              child: Text(
                'View All (${showcaseBadges.isNotEmpty ? allBadges.where((b) => b.unlocked).length : 0}/${allBadges.length})',
                style: GoogleFonts.hankenGrotesk(
                  color: _accent,
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (showcaseBadges.isEmpty)
          EmptyStateView(
            padding: const EdgeInsets.symmetric(vertical: 20),
            icon: Icons.emoji_events_rounded,
            title: 'No badges yet',
            message:
                'Log workouts, build streaks, and join Trybes to start unlocking badges.',
            actionLabel: 'Browse badges',
            onAction: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const AchievementsScreen()),
            ),
          )
        else
        SizedBox(
          height: 154,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: showcaseBadges.length,
            itemBuilder: (context, index) {
              final badge = showcaseBadges[index];
              return Padding(
                padding: const EdgeInsets.only(right: 14),
                child: AchievementBadgeWidget(
                  badge: badge,
                  size: 72,
                  showLabel: true,
                  showStatusText: false,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (context) => const AchievementsScreen()),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildConsistencySection() {
    return ActivityHeatmap(
      activities: (_analytics['recentActivities'] as List?) ?? const [],
      title: 'Training Consistency',
      titleStyle: GoogleFonts.anybody(
        color: Colors.white,
        fontSize: 16,
        fontWeight: FontWeight.bold,
      ),
      accent: _accent,
      cardColor: _cardBg.withValues(alpha: 0.6),
    );
  }

  /// Icon for an activity type name coming from the API.
  static IconData _iconForActivity(String type) =>
      switch (type.toLowerCase()) {
        'run' || 'running' => Icons.directions_run_rounded,
        'ride' || 'cycling' || 'bike' => Icons.pedal_bike_rounded,
        'walk' || 'walking' => Icons.directions_walk_rounded,
        'hike' || 'hiking' => Icons.hiking_rounded,
        'swim' || 'swimming' => Icons.pool_rounded,
        'yoga' => Icons.self_improvement_rounded,
        _ => Icons.fitness_center_rounded,
      };

  Widget _buildFavoritesSection() {
    // What the athlete said they are into when they signed up, not what they
    // happen to have logged most. Deriving it from session counts meant a week
    // of one activity rewrote a stated preference.
    final favourites = _favouriteActivities;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Favorite Activities',
                style: GoogleFonts.anybody(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (_isOwnProfile && favourites.isNotEmpty)
              GestureDetector(
                onTap: _openEditProfile,
                child: Text(
                  'Edit',
                  style: GoogleFonts.hankenGrotesk(
                    color: _accent,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (favourites.isEmpty)
          EmptyStateView(
            padding: const EdgeInsets.symmetric(vertical: 16),
            icon: Icons.fitness_center_rounded,
            title: _isOwnProfile
                ? 'No favourites picked'
                : 'No favourites shared',
            message: _isOwnProfile
                ? 'Choose the activities you are into and they will show up here.'
                : 'This athlete has not picked any activities yet.',
            actionLabel: _isOwnProfile ? 'Pick activities' : null,
            onAction: _isOwnProfile ? _openEditProfile : null,
          )
        else
          // Wraps rather than sitting in a fixed row of three: someone can pick
          // as many as they like at sign-up, and the rest should not vanish.
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: favourites
                .map(
                  (activity) => Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: _cardBg.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                          color: Colors.white.withValues(alpha: 0.05)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(_iconForActivity(activity),
                            color: _accent, size: 16),
                        const SizedBox(width: 7),
                        Text(
                          activity,
                          style: GoogleFonts.hankenGrotesk(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
      ],
    );
  }

  Widget _buildPostAction(IconData icon, String label, VoidCallback onTap, {Color? color}) {
    return GestureDetector(
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color ?? Colors.white38, size: 16),
          if (label.isNotEmpty) ...[
            const SizedBox(width: 6),
            Text(
              label,
              style: GoogleFonts.hankenGrotesk(
                color: color ?? Colors.white38,
                fontWeight: color != null ? FontWeight.bold : FontWeight.normal,
                fontSize: 12.5,
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── My Posts section ────────────────────────────────────────────────────────
  Widget _buildMyPostsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _isOwnProfile ? 'My Posts' : 'Posts',
          style: GoogleFonts.anybody(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 12),
        if (_isLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: LoadingStateView(),
          )
        else if (_myPosts.isEmpty)
          EmptyStateView(
            padding: const EdgeInsets.symmetric(vertical: 20),
            icon: Icons.post_add_rounded,
            title: _isOwnProfile ? 'You have not posted yet' : 'No posts yet',
            message: _isOwnProfile
                ? 'Share a workout, a milestone, or a photo and it will appear here.'
                : 'This user has not created any posts yet.',
          )
        else
          ..._myPosts.map((post) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _buildPostCard(post),
              )),
      ],
    );
  }

  Widget _buildPostCard(Map<String, dynamic> post) {
    // Type badge color
    final Map<String, Color> typeColors = {
      'Activity': const Color(0xFF4CAF50),
      'Milestone': const Color(0xFFFFB300),
      'Challenge': const Color(0xFFFF5722),
      'Update': const Color(0xFF2196F3),
    };
    final postType = '${post['type'] ?? 'Update'}';
    final postId = '${post['id'] ?? ''}';
    final caption = '${post['caption'] ?? ''}';
    final locationTag = post['locationTag'] as String?;
    final imagePaths = (post['imageUrls'] is List)
        ? List<dynamic>.from(post['imageUrls'])
            .map((u) => ApiService.media('$u'))
            .whereType<String>()
            .toList()
        : <String>[];
    final badgeColor = typeColors[postType] ?? _accent;

    // Relative time
    final createdAt =
        DateTime.tryParse('${post['createdAt'] ?? ''}') ?? DateTime.now();
    final diff = DateTime.now().difference(createdAt);
    String timeAgo;
    if (diff.inMinutes < 1) {
      timeAgo = 'Just now';
    } else if (diff.inMinutes < 60) {
      timeAgo = '${diff.inMinutes}m ago';
    } else if (diff.inHours < 24) {
      timeAgo = '${diff.inHours}h ago';
    } else {
      timeAgo = '${diff.inDays}d ago';
    }

    final isAuthorMe = _isOwnProfile || post['authorId'] == SessionService().userId;

    return GestureDetector(
      onTap: () => PostDetailScreen.navigate(context, post),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 20),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
          ),
        ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header row
          Row(
            children: [
              UserAvatar(
                url: _avatarUrl,
                fallbackName: _displayName,
                radius: 20,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          _displayName,
                          style: GoogleFonts.hankenGrotesk(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: badgeColor.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            postType,
                            style: GoogleFonts.hankenGrotesk(
                              color: badgeColor,
                              fontSize: 9.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Text(
                          '$timeAgo • $postType',
                          style: GoogleFonts.hankenGrotesk(
                            color: Colors.white54,
                            fontSize: 12,
                          ),
                        ),
                        if (locationTag != null) ...[
                          const SizedBox(width: 6),
                          Icon(Icons.location_on_rounded,
                              color: _accent, size: 10),
                          const SizedBox(width: 2),
                          Text(
                            locationTag,
                            style: GoogleFonts.hankenGrotesk(
                              color: _accent,
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              // Three-dot menu
              if (isAuthorMe)
                PopupMenuButton<String>(
                  onSelected: (value) async {
                    HapticFeedback.lightImpact();
                    if (value == 'delete') {
                      // Drop it locally first, then reconcile with the server.
                      setState(() => _myPosts
                          .removeWhere((p) => '${p['id']}' == postId));
                      final ok = await ApiService.deletePost(postId);
                      if (!ok) _load();
                    }
                  },
                  color: const Color(0xFF1E1E22),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  icon: const Icon(
                    Icons.more_vert_rounded,
                    color: Colors.white30,
                    size: 18,
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(Icons.delete_outline_rounded, color: _accent, size: 16),
                          const SizedBox(width: 10),
                          Text(
                            'Delete Post',
                            style: GoogleFonts.hankenGrotesk(color: _accent, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
            ],
          ),

          // Caption
          if (caption.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              caption,
              style: GoogleFonts.hankenGrotesk(
                color: Colors.white70,
                fontSize: 14,
                height: 1.4,
              ),
            ),
          ],

          // Photo grid
          if (imagePaths.isNotEmpty) ...[
            const SizedBox(height: 12),
            _buildPostPhotoGrid(imagePaths),
          ],

          const SizedBox(height: 16),

          // Interaction row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Builder(
                    builder: (context) {
                      // Straight from the server's post, which the toggle
                      // updates in place, so a refresh shows the same thing.
                      final isLiked = post['likedByMe'] == true;
                      final count = (post['likeCount'] as num?)?.toInt() ?? 0;
                      return _buildPostAction(
                        isLiked ? Icons.favorite_rounded : Icons.favorite_outline_rounded,
                        '$count',
                        () => _toggleProfilePostLike(post),
                        color: isLiked ? _accent : Colors.white60,
                      );
                    },
                  ),
                  const SizedBox(width: 24),
                  _buildPostAction(Icons.chat_bubble_outline_rounded, '${post['commentCount'] ?? 0}', () {
                    HapticFeedback.lightImpact();
                    PostDetailScreen.navigate(context, post);
                  }),
                  const SizedBox(width: 24),
                  // Audience info
                  Row(
                    children: [
                      Icon(
                        '${post['audience'] ?? 'EVERYONE'}' == 'Everyone'
                            ? Icons.public_rounded
                            : Icons.group_rounded,
                        color: Colors.white38,
                        size: 14,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${post['audience'] ?? 'EVERYONE'}',
                        style: GoogleFonts.hankenGrotesk(
                          color: Colors.white38,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              IconButton(
                icon: const Icon(
                  Icons.share_outlined,
                  color: Colors.white60,
                  size: 20,
                ),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                onPressed: () {
                  HapticFeedback.lightImpact();
                  SharePlus.instance.share(ShareParams(text: "Check out my post on FiTrybe! 💪\n\n$caption"));
                },
              ),
            ],
          ),
        ],
      ),
    ),
  );
  }

  /// Post photos are served by the API, so these are network images.
  Widget _buildPostPhotoGrid(List<String> paths) {
    Widget photo(String url, {BoxFit fit = BoxFit.cover}) => Image.network(
          url,
          fit: fit,
          errorBuilder: (_, _, _) => Container(
            color: _cardBg,
            child: const Icon(Icons.broken_image_rounded,
                color: Colors.white24, size: 24),
          ),
        );

    if (paths.length == 1) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: AspectRatio(
          aspectRatio: 4 / 3,
          child: SizedBox(width: double.infinity, child: photo(paths[0])),
        ),
      );
    }
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 4,
        mainAxisSpacing: 4,
        childAspectRatio: 1,
      ),
      itemCount: paths.length > 5 ? 5 : paths.length,
      itemBuilder: (context, i) => ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: photo(paths[i]),
      ),
    );
  }
}
