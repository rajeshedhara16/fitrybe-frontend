import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'activity_analytics_tab.dart';
import 'record_screen.dart';
import 'trybes_tab.dart';
import '../services/clique_highlight.dart';
import '../services/chat_unread_service.dart';
import '../services/clique_finisher.dart';
import 'challenge_detail_screen.dart';
import 'clique_tab.dart';
import 'profile_tab.dart';
import 'notifications_tab.dart';
import 'create_post_screen.dart';
import 'create_trybe_screen.dart';
import 'create_clique_activity_screen.dart';
import 'customize_goal_screen.dart';
import 'messaging_screen.dart';
import 'user_profile_screen.dart';
import 'post_detail_screen.dart';
import 'settings_screen.dart';
import 'clique_live_activity_screen.dart';

import '../services/socket_service.dart';
import '../models/challenge.dart';
import '../services/api_service.dart';
import '../services/challenge_service.dart';
import '../widgets/challenge_card.dart';
import '../services/goal_progress.dart';
import '../services/activity_totals.dart';
import '../services/units.dart';
import '../services/workout_outbox.dart';
import '../services/when_format.dart';
import '../services/workout_figure.dart';
import '../models/trybe_activity_options.dart';
import '../services/activity_events.dart';
import '../services/health_import.dart';
import '../services/health_service.dart';
import '../services/session_service.dart';
import '../services/notification_service.dart';
import '../services/notification_router.dart';
import '../services/push_service.dart';
import '../services/app_navigator.dart';
import '../services/live_session.dart';
import '../widgets/live_session_banner.dart';
import '../widgets/post_options_sheet.dart';
import '../widgets/state_views.dart';
import '../widgets/user_avatar.dart';
import 'package:share_plus/share_plus.dart';

class HomeScreen extends StatefulWidget {
  static const routeName = '/HomeScreen';
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  int _currentNavIndex = 0;
  int _activeTrybesSubTab = 0; // 0: Trybe, 1: Friends
  int _activeCliqueSubTab = 0; // 0: Activity, 1: Challenges, 2: Synergy
  final Color _accent = const Color(0xFFFF5722);
  final Color _cardBg = const Color(0xFF1F1F22);
  final Color _bg = Colors.black;

  /// Avatar shown for the signed-in user across the feed chrome.
  String? get _userProfileUrl => SessionService().avatarUrl;

  final Set<String> _followedUsers = {};

  /// Users explicitly unfollowed this session, so a server `isFollowing: true`
  /// does not immediately undo the tap.
  final Set<String> _unfollowedUsers = {};
  final Set<String> _hiddenUserPostIds = {};

  /// Comment threads keyed by post id, filled from the API on demand.
  final Map<String, List<Map<String, String>>> _postComments = {};

  /// Optimistic like state for posts touched this session. Cleared whenever the
  /// feed is reloaded so the server's `likedByMe` and `likeCount` win again.
  final Map<String, int> _userPostLikes = {};
  final Set<String> _likedUserPostIds = {};

  /// Posts unliked this session. Without this, a post the server still reports
  /// as liked would spring back to liked on the next rebuild.
  final Set<String> _unlikedUserPostIds = {};

  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  /// Debounced feed search. Athletes come from the API; posts are filtered
  /// out of the feed already in memory, so typing stays responsive.
  Timer? _searchDebounce;
  String _searchQuery = '';
  List<Map<String, dynamic>> _searchedUsers = [];
  bool _isSearchLoading = false;
  List<Map<String, dynamic>> _backendPosts = [];
  List<Map<String, dynamic>> _suggestedUsers = [];
  Map<String, dynamic> _analytics = const {};
  /// The single Clique session the home card shows, or null for the
  /// "Start a Clique" prompt. See [CliqueHighlight] for how it is chosen.
  Map<String, dynamic>? _highlightedClique;
  Challenge? _highlightedChallenge;
  bool _isFeedLoading = true;
  String? _feedError;

  final PageController _progressPageController = PageController();
  int _progressPageIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final socket = SocketService();
    socket.connect();
    socket.on('clique:lobby_updated', _onLobbyChanged);
    socket.on('clique:started', _onLobbyChanged);
    // A session finishing or expiring takes it off the home card.
    socket.on('clique:status_updated', _onLobbyChanged);
    // Seeds the notifications badge and keeps it live while the app is open.
    NotificationService().start();
    // And the messages badge, kept live the same way.
    ChatUnreadService().start();
    // Registers this phone for push and picks up a notification that was
    // tapped to launch the app, which arrives before any screen exists.
    PushService().start().then((_) => NotificationRouter.flushPending());
    // A tapped notification that points at a tab rather than a screen.
    AppNavigator.requestedTab.addListener(_onTabRequested);
    _loadBackendFeed();
    _loadSuggestedUsers();
    _loadAnalytics();
    _loadLiveSessions();
    HealthService().fetchTodayHealthData();
    // Workouts recorded on a watch arrive on their own, without the athlete
    // having to open a settings screen to ask for them.
    HealthImport().syncIfDue();
    // Home's own figures follow every saved, imported or deleted workout.
    ActivityEvents.changed.addListener(_onActivityChanged);
    ChallengeService.changed.addListener(_loadChallenge);
    // A workout interrupted by the app being killed is picked back up.
    LiveSession().restore();
    // Workouts finished with no signal are sent now that there may be some.
    WorkoutOutbox().upload();
    // Ends a Clique whose goal is met, or which closes, while its screen is
    // not open.
    CliqueFinisher().start();
  }

  void _onLobbyChanged(dynamic _) {
    if (mounted) _loadLiveSessions();
  }

  void _onActivityChanged() {
    if (!mounted) return;
    _loadAnalytics();
    _loadChallenge();
  }

  DateTime? _lastResumeRefresh;

  /// Back in the foreground: what happened while the app was away is brought
  /// in. Today's health figures are re-read, a watch workout is imported if
  /// one is due, and screens showing workouts reload. Switching apps for a
  /// few seconds does not count.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    WorkoutOutbox().upload();
    final now = DateTime.now();
    final last = _lastResumeRefresh;
    if (last != null && now.difference(last) < const Duration(seconds: 30)) {
      return;
    }
    _lastResumeRefresh = now;
    HealthService().fetchTodayHealthData();
    // An import that finds something announces it itself; the general refresh
    // below covers what changed on the server from elsewhere.
    HealthImport().syncIfDue();
    ActivityEvents.notifyChanged();
  }

  /// Brings forward a tab something else asked for — a tapped invite wanting
  /// the notifications list, for instance.
  void _onTabRequested() {
    if (!mounted) return;
    final index = AppNavigator.requestedTab.value.tab;
    if (index == _currentNavIndex) return;
    setState(() => _currentNavIndex = index);
  }

  void _openRecorder() => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const RecordScreen()),
      );

  Future<void> _loadLiveSessions() async {
    try {
      final sessions = await ApiService.getCliques();
      if (!mounted) return;
      final live = LiveSession();
      setState(() {
        _highlightedClique = CliqueHighlight.pick(
          sessions,
          myUserId: SessionService().userId,
          recordingSessionId:
              live.isActive && live.mode == LiveMode.clique ? live.sessionId : null,
        );
      });
    } catch (_) {}
  }

  int _challengeLoadId = 0;

  /// The challenge the home slide follows. A failure keeps the last one shown.
  Future<void> _loadChallenge() async {
    final id = ++_challengeLoadId;
    try {
      final challenges = await ChallengeService.load();
      if (!mounted || id != _challengeLoadId) return;
      setState(() => _highlightedChallenge = ChallengeService.highlight(challenges));
    } catch (e) {
      debugPrint('Home challenge load error: $e');
    }
  }

  Future<void> _loadAnalytics() async {
    final analytics = await ApiService.getAnalytics();
    if (!mounted) return;
    setState(() => _analytics = analytics);
  }

  Future<void> _loadBackendFeed() async {
    if (mounted) setState(() => _feedError = null);
    try {
      final posts = await ApiService.getFeed();
      if (!mounted) return;
      setState(() {
        _backendPosts = posts;
        _isFeedLoading = false;
        // The response is the truth now. Dropping this session's optimistic
        // overrides means a like that silently failed cannot keep showing as
        // applied after a refresh.
        _likedUserPostIds.clear();
        _unlikedUserPostIds.clear();
        _userPostLikes.clear();
        _postComments.clear();
      });
      _loadLiveSessions();
      _loadAnalytics();
      _loadChallenge();
    } catch (e) {
      debugPrint('Fitrybe feed load error: $e');
      if (!mounted) return;
      setState(() {
        _isFeedLoading = false;
        _feedError = 'We could not load your feed. Pull down to retry.';
      });
    }
  }

  Future<void> _loadSuggestedUsers() async {
    final users = await ApiService.searchUsers('', suggested: true, limit: 10);
    if (!mounted) return;
    setState(() => _suggestedUsers = users);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    AppNavigator.requestedTab.removeListener(_onTabRequested);
    WidgetsBinding.instance.removeObserver(this);
    ActivityEvents.changed.removeListener(_onActivityChanged);
    ChallengeService.changed.removeListener(_loadChallenge);
    _progressPageController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    setState(() => _searchQuery = value.trim());
    _searchDebounce?.cancel();
    if (_searchQuery.isEmpty) {
      setState(() {
        _searchedUsers = [];
        _isSearchLoading = false;
      });
      return;
    }
    setState(() => _isSearchLoading = true);
    _searchDebounce =
        Timer(const Duration(milliseconds: 350), _runSearch);
  }

  Future<void> _runSearch() async {
    final query = _searchQuery;
    if (query.isEmpty) return;
    final users = await ApiService.searchUsers(query, limit: 15);
    // A slower earlier request must not overwrite newer results.
    if (!mounted || query != _searchQuery) return;
    setState(() {
      _searchedUsers = users;
      _isSearchLoading = false;
    });
  }

  void _closeSearch() {
    _searchDebounce?.cancel();
    setState(() {
      _searchController.clear();
      _searchQuery = '';
      _searchedUsers = [];
      _isSearchLoading = false;
      _isSearching = false;
    });
  }

  /// Feed posts matching the query by caption, author, or location tag.
  List<Map<String, dynamic>> get _matchingPosts {
    final needle = _searchQuery.toLowerCase();
    if (needle.isEmpty) return const [];
    return _backendPosts.where((p) {
      if (_hiddenUserPostIds.contains(p['id'])) return false;
      final author = (p['author'] is Map)
          ? Map<String, dynamic>.from(p['author'])
          : const <String, dynamic>{};
      final haystack = [
        p['caption'],
        p['locationTag'],
        p['type'],
        author['firstName'],
        author['lastName'],
      ].where((v) => v != null).join(' ').toLowerCase();
      return haystack.contains(needle);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final bool isSynergyOrbit = _currentNavIndex == 3 && _activeCliqueSubTab == 2;
    final String tabTitle = const ['Home', 'Trybes', 'Activity', 'Clique', 'Notification'][_currentNavIndex];
    return Scaffold(
      backgroundColor: isSynergyOrbit ? Colors.black : _bg,
      appBar: AppBar(
        backgroundColor: isSynergyOrbit
            ? Colors.black
            : _bg.withValues(alpha: 0.9),
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        titleSpacing: 16,
        title: _isSearching
            ? Container(
                height: 40,
                decoration: BoxDecoration(
                  color: _cardBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 12),
                    const Icon(Icons.search, color: Colors.white54, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        focusNode: _searchFocusNode,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        onChanged: _onSearchChanged,
                        style: GoogleFonts.hankenGrotesk(
                          color: Colors.white,
                          fontSize: 14,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Search athletes and posts...',
                          hintStyle: GoogleFonts.hankenGrotesk(
                            color: Colors.white38,
                            fontSize: 14,
                          ),
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.close,
                        color: Colors.white54,
                        size: 18,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: _closeSearch,
                    ),
                    const SizedBox(width: 12),
                  ],
                ),
              )
            : Stack(
                alignment: Alignment.center,
                children: [
                  // Left: Logo + Tab title
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SvgPicture.asset(
                          'assets/images/fitrybe-mark.svg',
                          height: 28,
                          colorFilter: const ColorFilter.mode(
                            Color(0xFFFF5722),
                            BlendMode.srcIn,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          tabTitle,
                          style: GoogleFonts.hankenGrotesk(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Center: Record button
                  if (_currentNavIndex == 0)
                    Align(
                      alignment: Alignment.center,
                      child: GestureDetector(
                        onTap: () {
                          HapticFeedback.mediumImpact();
                          _openRecorder();
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFF5722).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Symbols.circle_rounded,
                                color: Color(0xFFFF5722),
                                size: 10,
                                fill: 1.0,
                                weight: 700,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'RECORD',
                                style: GoogleFonts.hankenGrotesk(
                                  color: const Color(0xFFFF5722),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // Right: Search + Message (Inbox) + User Profile (Rightmost)
                  Align(
                    alignment: Alignment.centerRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_currentNavIndex == 0) ...[
                          GestureDetector(
                            onTap: () {
                              setState(() {
                                _isSearching = true;
                              });
                            },
                            child: SvgPicture.string(
                              '''<svg xmlns="http://www.w3.org/2000/svg" width="104" height="100" viewBox="0 0 104 100">
                                <defs>
                                  <mask id="search-cutout">
                                    <rect width="104" height="100" fill="white" />
                                    <circle cx="44" cy="40" r="20" fill="black" />
                                  </mask>
                                </defs>
                                <g fill="currentColor" stroke="currentColor" mask="url(#search-cutout)">
                                  <path d="M60 56 L86 82" stroke-width="17" stroke-linecap="round" fill="none"/>
                                  <circle cx="44" cy="40" r="34" stroke="none" fill="currentColor"/>
                                </g>
                              </svg>''',
                              height: 22,
                              colorFilter: const ColorFilter.mode(
                                Colors.white70,
                                BlendMode.srcIn,
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                        ],
                        GestureDetector(
                          onTap: () async {
                            HapticFeedback.lightImpact();
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => const MessagingScreen(),
                              ),
                            );
                            ChatUnreadService().refresh();
                          },
                          child: _withUnreadBadge(SvgPicture.string(
                            '''<svg xmlns="http://www.w3.org/2000/svg" width="120" height="88" viewBox="0 0 120 88">
                              <defs>
                                <mask id="cutout">
                                  <rect width="120" height="88" fill="white" />
                                  <rect x="36" y="24" width="48" height="12" rx="6" fill="black" />
                                  <rect x="36" y="42" width="32" height="12" rx="6" fill="black" />
                                </mask>
                              </defs>
                              <g fill="currentColor" mask="url(#cutout)">
                                <ellipse cx="60" cy="40" rx="42" ry="33"/>
                                <path d="M24 56 L17 68 Q14 73 20 73 L60 73 Z"/>
                              </g>
                            </svg>''',
                            height: 22,
                            colorFilter: const ColorFilter.mode(
                              Colors.white70,
                              BlendMode.srcIn,
                            ),
                          )),
                        ),
                        const SizedBox(width: 16),
                        GestureDetector(
                          onTap: () {
                            HapticFeedback.lightImpact();
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => Scaffold(
                                  backgroundColor: Colors.black,
                                  appBar: AppBar(
                                    backgroundColor: Colors.black,
                                    elevation: 0,
                                    scrolledUnderElevation: 0,
                                    leading: IconButton(
                                      icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                                      onPressed: () => Navigator.pop(context),
                                    ),
                                    title: Text(
                                      'Profile',
                                      style: GoogleFonts.anybody(
                                        color: Colors.white,
                                        fontSize: 18,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    actions: [
                                      IconButton(
                                        icon: SvgPicture.string(
                                          // A filled gear drawn as one smooth
                                          // curve, so it has no sharp corners,
                                          // in the chunky style of the search
                                          // and message icons.
                                          '''<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" viewBox="0 0 100 100">
                                            <defs>
                                              <mask id="gear-hole">
                                                <rect width="100" height="100" fill="white"/>
                                                <circle cx="50" cy="50" r="14" fill="black"/>
                                              </mask>
                                            </defs>
                                            <path fill="currentColor" mask="url(#gear-hole)" d="M50.0 3.0 51.6 3.0 53.3 3.2 54.9 3.4 56.5 3.7 58.0 4.4 59.4 5.6 60.5 7.7 61.2 10.9 61.6 14.2 62.1 16.7 62.8 18.3 63.7 19.3 64.6 20.0 65.6 20.6 66.6 21.2 67.6 21.8 68.7 22.3 69.8 22.8 71.1 23.0 72.8 22.9 75.2 22.0 78.3 20.7 81.4 19.7 83.8 19.6 85.5 20.2 86.8 21.2 87.9 22.4 88.9 23.7 89.9 25.1 90.7 26.5 91.5 27.9 92.2 29.4 92.8 30.9 93.3 32.5 93.5 34.2 93.2 36.0 91.9 38.0 89.5 40.2 86.8 42.2 84.9 43.9 83.9 45.2 83.5 46.5 83.3 47.7 83.3 48.8 83.2 50.0 83.3 51.2 83.3 52.3 83.5 53.5 83.9 54.8 84.9 56.1 86.8 57.8 89.5 59.8 91.9 62.0 93.2 64.0 93.5 65.8 93.3 67.5 92.8 69.1 92.2 70.6 91.5 72.1 90.7 73.5 89.9 74.9 88.9 76.3 87.9 77.6 86.8 78.8 85.5 79.8 83.8 80.4 81.4 80.3 78.3 79.3 75.2 78.0 72.8 77.1 71.1 77.0 69.8 77.2 68.7 77.7 67.6 78.2 66.6 78.8 65.6 79.4 64.6 80.0 63.7 80.7 62.8 81.7 62.1 83.3 61.6 85.8 61.2 89.1 60.5 92.3 59.4 94.4 58.0 95.6 56.5 96.3 54.9 96.6 53.3 96.8 51.6 97.0 50.0 97.0 48.4 97.0 46.7 96.8 45.1 96.6 43.5 96.3 42.0 95.6 40.6 94.4 39.5 92.3 38.8 89.1 38.4 85.8 37.9 83.3 37.2 81.7 36.3 80.7 35.4 80.0 34.4 79.4 33.4 78.8 32.4 78.2 31.3 77.7 30.2 77.2 28.9 77.0 27.2 77.1 24.8 78.0 21.7 79.3 18.6 80.3 16.2 80.4 14.5 79.8 13.2 78.8 12.1 77.6 11.1 76.3 10.1 74.9 9.3 73.5 8.5 72.1 7.8 70.6 7.2 69.1 6.7 67.5 6.5 65.8 6.8 64.0 8.1 62.0 10.5 59.8 13.2 57.8 15.1 56.1 16.1 54.8 16.5 53.5 16.7 52.3 16.7 51.2 16.8 50.0 16.7 48.8 16.7 47.7 16.5 46.5 16.1 45.2 15.1 43.9 13.2 42.2 10.5 40.2 8.1 38.0 6.8 36.0 6.5 34.2 6.7 32.5 7.2 30.9 7.8 29.4 8.5 27.9 9.3 26.5 10.1 25.1 11.1 23.7 12.1 22.4 13.2 21.2 14.5 20.2 16.2 19.6 18.6 19.7 21.7 20.7 24.8 22.0 27.2 22.9 28.9 23.0 30.2 22.8 31.3 22.3 32.4 21.8 33.4 21.2 34.4 20.6 35.4 20.0 36.3 19.3 37.2 18.3 37.9 16.7 38.4 14.2 38.8 10.9 39.5 7.7 40.6 5.6 42.0 4.4 43.5 3.7 45.1 3.4 46.7 3.2 48.4 3.0Z"/>
                                          </svg>''',
                                          height: 22,
                                          colorFilter: const ColorFilter.mode(
                                            Colors.white70,
                                            BlendMode.srcIn,
                                          ),
                                        ),
                                        onPressed: () {
                                          HapticFeedback.lightImpact();
                                          Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                              builder: (context) => const SettingsScreen(),
                                            ),
                                          );
                                        },
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                  ),
                                  body: const SingleChildScrollView(
                                    physics: BouncingScrollPhysics(),
                                    child: ProfileTab(),
                                  ),
                                ),
                              ),
                            );
                          },
                          child: UserAvatar(
                            url: _userProfileUrl,
                            fallbackName: SessionService().displayName,
                            radius: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
      body: Column(
        children: [
          // A workout left running on another screen keeps a way back.
          LiveSessionBanner(
            onOpenSolo: _openRecorder,
          ),
          Expanded(child: _buildCurrentTab()),
        ],
      ),
      floatingActionButton: _currentNavIndex == 2
          ? SizedBox(
              height: 48,
              child: FloatingActionButton.extended(
                onPressed: () {
                  HapticFeedback.lightImpact();
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const CustomizeGoalScreen(),
                    ),
                  );
                },
                backgroundColor: _accent,
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
                icon: const Icon(
                  Symbols.track_changes_rounded,
                  size: 24,
                  weight: 800,
                  grade: 200,
                ),
                label: Text(
                  'Customize Goal',
                  style: GoogleFonts.hankenGrotesk(
                    fontWeight: FontWeight.bold,
                    fontSize: 13.5,
                  ),
                ),
              ),
            )
          : _currentNavIndex == 3
              ? (_activeCliqueSubTab == 0
                  ? SizedBox(
                      height: 48,
                      child: FloatingActionButton.extended(
                        onPressed: () {
                          HapticFeedback.lightImpact();
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) =>
                                  const CreateCliqueActivityScreen(),
                            ),
                          );
                        },
                        backgroundColor: _accent,
                        foregroundColor: Colors.white,
                        shape: const StadiumBorder(),
                        icon: const Icon(
                          Symbols.add_rounded,
                          size: 26,
                          weight: 900,
                          grade: 200,
                        ),
                        label: Text(
                          'Create Activity',
                          style: GoogleFonts.hankenGrotesk(
                            fontWeight: FontWeight.bold,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    )
                  : null)
          : _currentNavIndex == 1
              ? (_activeTrybesSubTab == 0
                  ? SizedBox(
                      height: 48,
                      child: FloatingActionButton.extended(
                        onPressed: () {
                          HapticFeedback.lightImpact();
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => const CreateTrybeScreen(),
                            ),
                          );
                        },
                        backgroundColor: _accent,
                        foregroundColor: Colors.white,
                        shape: const StadiumBorder(),
                        icon: const Icon(
                          Symbols.group_add_rounded,
                          size: 20,
                          fill: 1.0,
                          weight: 700,
                          grade: 200,
                          opticalSize: 24,
                        ),
                        label: Text(
                          'Create Trybe',
                          style: GoogleFonts.hankenGrotesk(
                            fontWeight: FontWeight.bold,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    )
                  : null)
              : _currentNavIndex == 4
                  ? null
                  : FloatingActionButton(
                      onPressed: () async {
                        HapticFeedback.lightImpact();
                        final res = await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => const CreatePostScreen(),
                          ),
                        );
                        if (res == true || mounted) {
                          _loadBackendFeed();
                        }
                      },
                      backgroundColor: _accent,
                      foregroundColor: Colors.white,
                      shape: const CircleBorder(),
                      elevation: 6,
                      child: const Icon(
                        Symbols.add_rounded,
                        size: 28,
                        fill: 1.0,
                        weight: 700,
                        grade: 200,
                        opticalSize: 24,
                      ),
                    ),
      bottomNavigationBar: _buildBottomNavigationBar(),
      // The page runs on under the glass nav bar, so it has something to
      // blur. Each tab pads its end by the bar's height (the body's bottom
      // padding), so the last item still scrolls clear of it.
      extendBody: true,
    );
  }





  Widget _buildCurrentTab() {
    // Search takes over the body while it is open, on whichever tab.
    if (_isSearching && _searchQuery.isNotEmpty) {
      return _buildSearchResults();
    }

    switch (_currentNavIndex) {
      case 0:
        return RefreshIndicator(
          onRefresh: _loadBackendFeed,
          color: _accent,
          backgroundColor: _cardBg,
          child: Builder(
            builder: (context) {
              final visiblePosts = _backendPosts
                  .where((p) => !_hiddenUserPostIds.contains(p['id']))
                  .toList();

              return SingleChildScrollView(
                physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                // Room to scroll the last post clear of the glass nav bar.
                padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildProgressCarousel(),
                    _buildGrowYourTrybeSection(),
                    if (_isFeedLoading)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 60),
                        child: LoadingStateView(message: 'Loading your feed…'),
                      )
                    else if (_feedError != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: ErrorStateView(
                          message: _feedError!,
                          onRetry: _loadBackendFeed,
                        ),
                      )
                    else if (visiblePosts.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: EmptyStateView(
                          icon: Symbols.dynamic_feed_rounded,
                          title: 'Your feed is quiet',
                          message:
                              'Follow other athletes or share your first workout to get the feed moving.',
                          actionLabel: 'Create a post',
                          onAction: () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const CreatePostScreen(),
                              ),
                            );
                            _loadBackendFeed();
                          },
                        ),
                      )
                    else
                      ...visiblePosts.map(_buildBackendPostCard),
                    const SizedBox(height: 100),
                  ],
                ),
              );
            },
          ),
        );
      case 2:
        return const ActivityAnalyticsTab();
      case 1:
        return TrybesTab(
          onSubTabChanged: (subIdx) {
            setState(() {
              _activeTrybesSubTab = subIdx;
            });
          },
        );
      case 3:
        return CliqueTab(
          initialSubTab: _activeCliqueSubTab,
          onSubTabChanged: (subIdx) {
            setState(() {
              _activeCliqueSubTab = subIdx;
            });
          },
        );
      case 4:
        return const NotificationsTab();
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildBackendPostCard(Map<String, dynamic> post) {
    final String postId = post['id'] ?? '';
    final String caption = post['caption'] ?? '';
    final Map<String, dynamic> author = (post['author'] is Map) ? Map<String, dynamic>.from(post['author']) : {};
    final String authorName = '${author['firstName'] ?? ''} ${author['lastName'] ?? ''}'.trim();
    final String? avatarUrl = ApiService.media(author['avatarUrl'] as String?);
    final List imageUrls = (post['imageUrls'] is List) ? post['imageUrls'] : [];
    final Map<String, dynamic>? activity = (post['activity'] is Map) ? Map<String, dynamic>.from(post['activity']) : null;

    // Local sets hold only what this session changed; anything untouched falls
    // back to what the server said. Both are cleared on refresh so a reload
    // cannot be overridden by stale optimistic state.
    final bool isLiked = _likedUserPostIds.contains(postId) ||
        (!_unlikedUserPostIds.contains(postId) && post['likedByMe'] == true);
    final int kudosCount = (_userPostLikes[postId] ?? (post['likeCount'] as int? ?? 0));

    // Once the thread has been opened its local length is authoritative, since
    // it includes anything just posted. Until then the feed shows the server's
    // count rather than zero.
    final int commentCount =
        _postComments[postId]?.length ?? (post['commentCount'] as int? ?? 0);

    return Container(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(0, 14, 0, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                GestureDetector(
                  onTap: () => UserProfileScreen.navigate(
                    context,
                    author['id'] as String? ?? post['authorId'] as String?,
                  ),
                  child: UserAvatar(
                    url: avatarUrl,
                    fallbackName: authorName,
                    radius: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: GestureDetector(
                    onTap: () => UserProfileScreen.navigate(
                      context,
                      author['id'] as String? ?? post['authorId'] as String?,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          authorName.isEmpty ? 'Fitrybe Athlete' : authorName,
                          style: GoogleFonts.hankenGrotesk(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          [
                            if (post['trybe'] is Map)
                              'In ${(post['trybe'] as Map)['name']}',
                            WhenFormat.ago(post['createdAt']),
                            '${post['locationTag'] ?? ''}'.trim(),
                          ].where((part) => part.isNotEmpty).join(' • '),
                          style: GoogleFonts.hankenGrotesk(
                            color: Colors.white54,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.more_horiz, color: Colors.white54),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: () {
                    final authorId = author['id'] as String? ?? post['authorId'] as String?;
                    if (authorId != null && authorId == SessionService().userId) {
                      _showPostOptions(
                        context: context,
                        isOwnPost: true,
                        postId: postId,
                        authorName: authorName,
                        onHide: () {},
                      );
                      return;
                    }
                    // Someone else's post: hide, report and block are all real
                    // and stored on the server.
                    final index = _backendPosts.indexOf(post);
                    PostOptions.open(
                      context,
                      postId: postId,
                      authorName: authorName.isEmpty ? 'this athlete' : authorName,
                      authorId: authorId,
                      onRemove: () {
                        if (mounted) setState(() => _backendPosts.remove(post));
                      },
                      onRestore: () {
                        if (!mounted || _backendPosts.contains(post)) return;
                        setState(() => _backendPosts.insert(
                            index.clamp(0, _backendPosts.length), post));
                      },
                      onAuthorBlocked: (id) {
                        if (!mounted) return;
                        setState(() => _backendPosts.removeWhere((p) =>
                            (p['author'] as Map?)?['id'] == id || p['authorId'] == id));
                      },
                    );
                  },
                ),
              ],
            ),
          ),

          // Caption & Description (Tighter gap below author name)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => PostDetailScreen.navigate(context, post),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (caption.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
                    child: Text(
                      caption,
                      style: GoogleFonts.hankenGrotesk(
                        color: Colors.white,
                        fontSize: 14.5,
                        height: 1.4,
                      ),
                    ),
                  ),

                // Activity image - rendered ONLY if an image is present.
                Builder(
                  builder: (context) {
                    final String? displayImageUrl = imageUrls.isEmpty
                        ? null
                        : ApiService.media('${imageUrls.first}');
                    final String activityTitle = (activity?['title'] ?? activity?['type'] ?? activity?['name'] ?? post['type'] ?? 'Workout').toString();

                    if (displayImageUrl == null) {
                      // If there's no image but there's a real activity attached, show a clean metrics card.
                      if (activity != null) {
                        final figure = workoutFigure(activity);
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            decoration: BoxDecoration(
                              color: _cardBg,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
                            ),
                            child: Row(
                              children: [
                                Icon(activityIconFor(activity['type'] as String?), color: _accent, size: 24),
                                const SizedBox(width: 12),
                                ...[
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(activityTitle.toUpperCase(), style: GoogleFonts.hankenGrotesk(fontSize: 9.5, color: _accent, fontWeight: FontWeight.bold, letterSpacing: 0.5)),
                                      const SizedBox(height: 1),
                                      Text(figure.label, style: GoogleFonts.hankenGrotesk(fontSize: 8.5, color: Colors.white54, fontWeight: FontWeight.bold, letterSpacing: 0.5)),
                                      Text(figure.value, style: GoogleFonts.anybody(fontSize: 16, color: Colors.white, fontWeight: FontWeight.bold)),
                                    ],
                                  ),
                                  const SizedBox(width: 24),
                                ],
                                if (activity['avgPace'] != null) ...[
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('PACE', style: GoogleFonts.hankenGrotesk(fontSize: 9, color: Colors.white54, fontWeight: FontWeight.bold, letterSpacing: 0.5)),
                                      Text(Units.pace(activity['avgPace'] as num?), style: GoogleFonts.anybody(fontSize: 16, color: Colors.white, fontWeight: FontWeight.bold)),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      }
                      return const SizedBox.shrink();
                    }

                    return Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: AspectRatio(
                          aspectRatio: 4 / 3,
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: Image.network(
                                  displayImageUrl,
                                  fit: BoxFit.cover,
                                  errorBuilder: (context, error, stackTrace) => Container(
                                    color: _cardBg,
                                    child: const Center(
                                      child: Icon(Icons.broken_image_rounded, color: Colors.white24, size: 48),
                                    ),
                                  ),
                                ),
                              ),
                              Positioned.fill(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.transparent,
                                        Colors.black.withValues(alpha: 0.5),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              if (activity != null)
                                Positioned(
                                  bottom: 20,
                                  left: 16,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: Colors.black.withValues(alpha: 0.5),
                                            borderRadius: BorderRadius.circular(10),
                                            border: Border.all(color: Colors.white10),
                                          ),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                activityTitle.toUpperCase(),
                                                style: GoogleFonts.hankenGrotesk(
                                                  fontSize: 9.5,
                                                  color: _accent,
                                                  fontWeight: FontWeight.bold,
                                                  letterSpacing: 0.5,
                                                ),
                                              ),
                                              const SizedBox(height: 1),
                                              Text(
                                                workoutFigure(activity).label,
                                                style: GoogleFonts.hankenGrotesk(
                                                  fontSize: 8.5,
                                                  color: Colors.white70,
                                                  fontWeight: FontWeight.bold,
                                                  letterSpacing: 0.5,
                                                ),
                                              ),
                                              Text(
                                                workoutFigure(activity).value,
                                                style: GoogleFonts.anybody(
                                                  fontSize: 16,
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      if (activity['avgPace'] != null) ...[
                                        const SizedBox(height: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: Colors.black.withValues(alpha: 0.5),
                                            borderRadius: BorderRadius.circular(10),
                                            border: Border.all(color: Colors.white10),
                                          ),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                'PACE',
                                                style: GoogleFonts.hankenGrotesk(
                                                  fontSize: 9,
                                                  color: Colors.white70,
                                                  fontWeight: FontWeight.bold,
                                                  letterSpacing: 0.5,
                                                ),
                                              ),
                                              Text(
                                                Units.pace(activity['avgPace'] as num?),
                                                style: GoogleFonts.anybody(
                                                  fontSize: 16,
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),

          const SizedBox(height: 8),

          // Interaction Bar (Like, Comment, Share with reduced bottom spacing)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    GestureDetector(
                      onTap: () async {
                        HapticFeedback.lightImpact();
                        final newLiked = !isLiked;
                        setState(() {
                          if (newLiked) {
                            _likedUserPostIds.add(postId);
                            _unlikedUserPostIds.remove(postId);
                            _userPostLikes[postId] = kudosCount + 1;
                          } else {
                            _likedUserPostIds.remove(postId);
                            _unlikedUserPostIds.add(postId);
                            _userPostLikes[postId] = (kudosCount - 1).clamp(0, 999999);
                          }
                        });
                        // Roll the optimistic update back if the server rejects it.
                        final ok = await ApiService.setLiked(postId, newLiked);
                        if (!ok && mounted) {
                          setState(() {
                            if (newLiked) {
                              _likedUserPostIds.remove(postId);
                              _unlikedUserPostIds.add(postId);
                              _userPostLikes[postId] = kudosCount;
                            } else {
                              _likedUserPostIds.add(postId);
                              _unlikedUserPostIds.remove(postId);
                              _userPostLikes[postId] = kudosCount;
                            }
                          });
                        }
                      },
                      child: Row(
                        children: [
                          Icon(
                            isLiked ? Icons.favorite_rounded : Icons.favorite_outline_rounded,
                            color: isLiked ? _accent : Colors.white60,
                            size: 20,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '$kudosCount',
                            style: GoogleFonts.hankenGrotesk(
                              color: isLiked ? _accent : Colors.white70,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 24),
                    GestureDetector(
                      onTap: () => PostDetailScreen.navigate(context, post),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.chat_bubble_outline_rounded,
                            color: Colors.white60,
                            size: 18,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '$commentCount',
                            style: GoogleFonts.hankenGrotesk(
                              color: Colors.white70,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                IconButton(
                  icon: const Icon(Icons.share_outlined, color: Colors.white60, size: 20),
                  onPressed: () {
                    SharePlus.instance.share(ShareParams(
                      text: 'Check out this workout post on Fitrybe! 🏃‍♂️🔥',
                    ));
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }


  Widget _buildProgressCarousel() {
    return ValueListenableBuilder<HealthDataSummary>(
      valueListenable: HealthService().healthNotifier,
      builder: (context, health, _) {
        final List<dynamic> activities =
            _analytics['recentActivities'] as List<dynamic>? ?? const [];

        final List<Widget> slides = [
          // Today first: it is what changes as you train.
          _buildDailySlide(health, activities),
          _buildWeeklySlide(health, activities),
          _buildStreakSlide(activities),
          _buildLiveOrChallengeSlide(_highlightedClique),
        ];

        return Container(
          color: const Color(0xFF1B1B1E).withValues(alpha: 0.5),
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 110,
                child: PageView(
                  // Keeps the slide when another tab is opened and closed again;
                  // without it the dots and the slide stop agreeing.
                  key: const PageStorageKey('home-progress'),
                  controller: _progressPageController,
                  physics: const BouncingScrollPhysics(),
                  onPageChanged: (index) {
                    setState(() => _progressPageIndex = index);
                  },
                  children: slides
                      .map((slide) => Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: slide,
                          ))
                      .toList(),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(slides.length, (index) {
                  final isCurrent = _progressPageIndex == index;
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: isCurrent ? 18 : 6,
                    height: 5,
                    decoration: BoxDecoration(
                      color: isCurrent
                          ? _accent
                          : Colors.white.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  );
                }),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDailySlide(HealthDataSummary health, List<dynamic> activities) {
    // Workouts only (watch workouts included once imported), not the
    // phone's all-day walking distance and active energy: next to a count of
    // activities, those would pass for workout distance and calories.
    final today = ActivityTotals.forDay(activities);
    final todayDistKm = today.distanceKm;
    final todayCalories = today.calories;
    final todayWorkouts = today.workouts;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    color: _accent,
                    shape: BoxShape.circle,
                  ),
                ),
                Text(
                  "TODAY'S PROGRESS",
                  style: GoogleFonts.hankenGrotesk(
                    color: Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                  ),
                ),
              ],
            ),
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                setState(() => _currentNavIndex = 2);
              },
              child: Text(
                'Details',
                style: GoogleFonts.hankenGrotesk(
                  color: _accent,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _buildStatsCard(
                'Activities',
                '$todayWorkouts',
                '',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _buildStatsCard(
                'Distance',
                Units.fromKm(todayDistKm).toStringAsFixed(2),
                ' ${Units.distanceUnit}',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _buildStatsCard(
                'Calories',
                '$todayCalories',
                ' kcal',
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildWeeklySlide(HealthDataSummary health, List<dynamic> activities) {
    // This week's workouts, Monday on, for the same reason as the daily
    // slide: the health store's weekly distance is every step walked.
    final logged = GoalProgress.weekToDateTotals(activities);
    final workouts = logged.workouts;
    final distanceKm = logged.distanceKm;
    final calories = logged.calories;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'WEEKLY PROGRESS',
              style: GoogleFonts.hankenGrotesk(
                color: Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
              ),
            ),
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                setState(() => _currentNavIndex = 2);
              },
              child: Text(
                'Details',
                style: GoogleFonts.hankenGrotesk(
                  color: _accent,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: _buildStatsCard('Activities', '$workouts', '')),
            const SizedBox(width: 10),
            Expanded(
              child: _buildStatsCard(
                'Distance',
                Units.fromKm(distanceKm).toStringAsFixed(2),
                ' ${Units.distanceUnit}',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _buildStatsCard(
                'Calories',
                '$calories',
                ' kcal',
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildStreakSlide(List<dynamic> activities) {
    final Set<DateTime> loggedDays = GoalProgress.activeDays(activities);
    final currentStreak = GoalProgress.currentStreak(loggedDays);
    final longestStreak = GoalProgress.longestStreak(loggedDays);

    final now = DateTime.now();
    final monday = now.subtract(Duration(days: now.weekday - 1));
    final weekdays = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'STREAK & CONSISTENCY',
              style: GoogleFonts.hankenGrotesk(
                color: Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
              ),
            ),
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                setState(() => _currentNavIndex = 2);
              },
              child: Text(
                'View',
                style: GoogleFonts.hankenGrotesk(
                  color: _accent,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            // Current streak flame card
            Expanded(
              flex: 4,
              child: Container(
                height: 72,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: _cardBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: _accent.withValues(alpha: 0.2)),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: _accent.withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.local_fire_department_rounded,
                        color: _accent,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '$currentStreak ${currentStreak == 1 ? 'DAY' : 'DAYS'}',
                              style: GoogleFonts.anybody(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          Text(
                            'Active streak',
                            style: GoogleFonts.hankenGrotesk(
                              color: Colors.white54,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            // 7-day consistency & Best streak
            Expanded(
              flex: 5,
              child: Container(
                height: 72,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: _cardBg,
                  borderRadius: BorderRadius.circular(16),
                  border:
                      Border.all(color: Colors.white.withValues(alpha: 0.05)),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'THIS WEEK',
                          style: GoogleFonts.hankenGrotesk(
                            color: Colors.white38,
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                          ),
                        ),
                        Text(
                          'BEST: ${longestStreak}D',
                          style: GoogleFonts.hankenGrotesk(
                            color: _accent,
                            fontSize: 9.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: List.generate(7, (i) {
                        final day = DateTime(
                            monday.year, monday.month, monday.day + i);
                        final isLogged = loggedDays.contains(day);
                        final isFuture = day
                            .isAfter(DateTime(now.year, now.month, now.day));
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 14,
                              height: 14,
                              decoration: BoxDecoration(
                                color: isLogged
                                    ? _accent
                                    : (isFuture
                                        ? const Color(0xFF141416)
                                        : const Color(0xFF2E2E32)),
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: isLogged
                                  ? const Icon(Icons.check,
                                      color: Colors.white, size: 9)
                                  : null,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              weekdays[i],
                              style: GoogleFonts.hankenGrotesk(
                                color: Colors.white38,
                                fontSize: 8.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        );
                      }),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// The messages icon with the number of unread conversations on it.
  Widget _withUnreadBadge(Widget icon) {
    return ValueListenableBuilder<int>(
      valueListenable: ChatUnreadService().unreadConversations,
      builder: (context, count, child) => Stack(
        clipBehavior: Clip.none,
        children: [
          child!,
          // A dot rather than a count: it says there is something to read,
          // which is all the icon needs to say.
          if (count > 0)
            Positioned(
              top: -2,
              right: -3,
              child: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: _accent,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.black, width: 1.5),
                ),
              ),
            ),
        ],
      ),
      child: icon,
    );
  }

  /// The challenge the athlete is closest to running out of time on.
  Widget _buildChallengeSlide(Challenge challenge) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'YOUR CHALLENGE',
              style: GoogleFonts.hankenGrotesk(
                color: Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
              ),
            ),
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                setState(() {
                  _activeCliqueSubTab = 1;
                  _currentNavIndex = 3;
                });
              },
              child: Text(
                'See all',
                style: GoogleFonts.hankenGrotesk(
                  color: _accent,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        GestureDetector(
          onTap: () {
            HapticFeedback.selectionClick();
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => ChallengeDetailScreen(
                  challengeId: challenge.id,
                  initial: challenge,
                ),
              ),
            );
          },
          child: Container(
            height: 72,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: _cardBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: _accent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(challenge.icon, color: _accent, size: 20),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        challenge.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.hankenGrotesk(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 5),
                      ChallengeProgressBar(challenge: challenge, height: 5),
                      const SizedBox(height: 5),
                      Text(
                        '${challenge.progressText()} • ${challenge.whenText()}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.hankenGrotesk(
                          color: Colors.white54,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLiveOrChallengeSlide(Map<String, dynamic>? liveSession) {
    if (liveSession != null) {
      final title = '${liveSession['title'] ?? 'Group Workout'}';
      final type = '${liveSession['activityType'] ?? 'Running'}';
      final isLive = '${liveSession['status']}'.toUpperCase() == 'LIVE';
      // People who actually joined, not everyone invited. Older payloads
      // without counts fall back to the roster length.
      final counts = liveSession['counts'];
      final participants = (counts is Map ? counts['joinedCount'] as num? : null)
              ?.toInt() ??
          (liveSession['participants'] as List?)?.length ??
          0;
      final live = LiveSession();
      final isRecordingThis = live.isActive &&
          live.mode == LiveMode.clique &&
          live.sessionId == '${liveSession['id']}';

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: isLive
                      ? Colors.redAccent.withValues(alpha: 0.2)
                      : _accent.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: isLive ? Colors.redAccent : _accent,
                    width: 0.8,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 5,
                      height: 5,
                      margin: const EdgeInsets.only(right: 5),
                      decoration: BoxDecoration(
                        color: isLive ? Colors.redAccent : _accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    Text(
                      isLive ? 'LIVE CLIQUE' : 'UPCOMING CLIQUE',
                      style: GoogleFonts.hankenGrotesk(
                        color: isLive ? Colors.redAccent : _accent,
                        fontSize: 9.5,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
              GestureDetector(
                onTap: () {
                  HapticFeedback.lightImpact();
                  setState(() => _currentNavIndex = 3);
                },
                child: Text(
                  'All Cliques',
                  style: GoogleFonts.hankenGrotesk(
                    color: _accent,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            height: 72,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: _cardBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: _accent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    activityIconFor(type),
                    color: _accent,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: GoogleFonts.hankenGrotesk(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$participants joined • $type',
                        style: GoogleFonts.hankenGrotesk(
                          color: Colors.white54,
                          fontSize: 11,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: () {
                    HapticFeedback.mediumImpact();
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => CliqueLiveActivityScreen(
                          sessionId: liveSession['id'] as String?,
                          activityName: title,
                          activityType: type,
                          isUpcoming: !isLive,
                        ),
                      ),
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _accent,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    elevation: 0,
                    minimumSize: const Size(60, 32),
                  ),
                  child: Text(
                    isRecordingThis
                        ? 'Open'
                        : isLive
                            ? 'Join Live'
                            : 'View Lobby',
                    style: GoogleFonts.hankenGrotesk(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    final challenge = _highlightedChallenge;
    if (challenge != null) return _buildChallengeSlide(challenge);

    // Nothing going on: a way to start something.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'LIVE CLIQUES',
              style: GoogleFonts.hankenGrotesk(
                color: Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
              ),
            ),
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                setState(() => _currentNavIndex = 3);
              },
              child: Text(
                'Explore',
                style: GoogleFonts.hankenGrotesk(
                  color: _accent,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          height: 72,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: _accent.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.bolt_rounded,
                  color: Color(0xFFFF5722),
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Start a Clique',
                      style: GoogleFonts.hankenGrotesk(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Train live with friends, wherever they are',
                      style: GoogleFonts.hankenGrotesk(
                        color: Colors.white54,
                        fontSize: 10.5,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: () {
                  HapticFeedback.mediumImpact();
                  setState(() => _currentNavIndex = 3);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: _accent,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  elevation: 0,
                  minimumSize: const Size(60, 32),
                ),
                child: Text(
                  'Join',
                  style: GoogleFonts.hankenGrotesk(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStatsCard(String label, String value, String unit) {
    return Container(
      height: 72,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label.toUpperCase(),
            style: GoogleFonts.hankenGrotesk(
              color: Colors.white54,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: RichText(
              text: TextSpan(
                style: GoogleFonts.hankenGrotesk(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
                children: [
                  TextSpan(text: value),
                  if (unit.isNotEmpty)
                    TextSpan(
                      text: unit,
                      style: GoogleFonts.hankenGrotesk(
                        fontSize: 11,
                        fontWeight: FontWeight.normal,
                        color: Colors.white60,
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








  void _showPostOptions({
    required BuildContext context,
    required bool isOwnPost,
    required String postId,
    required String authorName,
    required VoidCallback onHide,
  }) {
    HapticFeedback.mediumImpact();
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF131316),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                if (isOwnPost) ...[
                  ListTile(
                    leading: const Icon(Icons.edit_outlined, color: Colors.white70),
                    title: Text('Edit Post', style: GoogleFonts.hankenGrotesk(color: Colors.white)),
                    onTap: () {
                      Navigator.pop(context);
                      _showEditPostDialog(postId);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                    title: Text('Delete Post', style: GoogleFonts.hankenGrotesk(color: Colors.redAccent)),
                    onTap: () {
                      Navigator.pop(context);
                      _deletePost(postId);
                    },
                  ),
                ],
                // Posts have no web address yet, so this shares what the post
                // says rather than copying a link that goes nowhere. Someone
                // else's post gets the shared options menu instead of this one.
                ListTile(
                  leading: const Icon(Icons.share_outlined, color: Colors.white70),
                  title: Text('Share Post', style: GoogleFonts.hankenGrotesk(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(context);
                    final post = _backendPosts.firstWhere(
                      (p) => p['id'] == postId,
                      orElse: () => const <String, dynamic>{},
                    );
                    final caption = '${post['caption'] ?? ''}'.trim();
                    SharePlus.instance.share(ShareParams(
                      text: caption.isEmpty
                          ? 'Check out my latest workout on Fitrybe.'
                          : '$caption\n\nShared from Fitrybe.',
                    ));
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Edits a post's caption. The dialog is seeded from the loaded feed entry
  /// and the change is persisted before the card is refreshed in place.
  void _showEditPostDialog(String postId) {
    final post = _backendPosts.firstWhere(
      (p) => p['id'] == postId,
      orElse: () => const <String, dynamic>{},
    );
    if (post.isEmpty) return;

    final controller =
        TextEditingController(text: '${post['caption'] ?? ''}');

    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1E1E22),
          title: Text(
            'Edit Post',
            style: GoogleFonts.hankenGrotesk(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
          ),
          content: TextField(
            controller: controller,
            maxLines: 4,
            style: GoogleFonts.hankenGrotesk(color: Colors.white, fontSize: 14),
            decoration: InputDecoration(
              hintText: 'Edit your post...',
              hintStyle: GoogleFonts.hankenGrotesk(color: Colors.white38),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: _accent),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text('Cancel', style: GoogleFonts.hankenGrotesk(color: Colors.white54)),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                _saveEditedCaption(postId, controller.text.trim());
              },
              style: ElevatedButton.styleFrom(backgroundColor: _accent),
              child: Text('Save', style: GoogleFonts.hankenGrotesk(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );
  }

  Future<void> _saveEditedCaption(String postId, String caption) async {
    if (caption.isEmpty) return;
    try {
      final updated = await ApiService.updatePost(postId, caption: caption);
      if (!mounted || updated == null) return;
      setState(() {
        final index = _backendPosts.indexWhere((p) => p['id'] == postId);
        if (index != -1) _backendPosts[index] = updated;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: _cardBg,
          content: Text(
            e is ApiException ? e.message : 'Could not save your changes.',
            style: GoogleFonts.hankenGrotesk(color: Colors.white70),
          ),
        ),
      );
    }
  }

  /// Deletes a post server-side, then drops it from the feed. Previously this
  /// only removed it from an in-memory store the feed no longer used, so the
  /// post reported as deleted and came straight back on refresh.
  Future<void> _deletePost(String postId) async {
    final ok = await ApiService.deletePost(postId);
    if (!mounted) return;
    if (ok) {
      setState(() => _backendPosts.removeWhere((p) => p['id'] == postId));
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: ok ? _accent : _cardBg,
        content: Text(
          ok ? 'Post deleted.' : 'Could not delete this post.',
          style: GoogleFonts.hankenGrotesk(color: Colors.white),
        ),
      ),
    );
  }

  Widget _buildSearchResults() {
    final posts = _matchingPosts;
    final users = _searchedUsers;

    if (_isSearchLoading && users.isEmpty && posts.isEmpty) {
      return const LoadingStateView(message: 'Searching…');
    }

    if (users.isEmpty && posts.isEmpty) {
      return EmptyStateView(
        icon: Icons.search_off_rounded,
        title: 'Nothing matched',
        message: 'No athletes or posts found for "$_searchQuery".',
      );
    }

    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
      children: [
        if (users.isNotEmpty) ...[
          _buildSearchSectionHeader('ATHLETES', users.length),
          ...users.map(_buildSearchUserRow),
        ],
        if (posts.isNotEmpty) ...[
          _buildSearchSectionHeader('POSTS', posts.length),
          ...posts.map(_buildBackendPostCard),
        ],
      ],
    );
  }

  Widget _buildSearchSectionHeader(String label, int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
      child: Text(
        '$label · $count',
        style: GoogleFonts.hankenGrotesk(
          color: Colors.white38,
          fontSize: 11,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.2,
        ),
      ),
    );
  }

  Widget _buildSearchUserRow(Map<String, dynamic> user) {
    final userId = '${user['id'] ?? ''}';
    final name =
        '${user['firstName'] ?? ''} ${user['lastName'] ?? ''}'.trim();
    final displayName = name.isEmpty ? 'Fitrybe Athlete' : name;
    final subtitle = (user['location'] as String?)?.trim().isNotEmpty == true
        ? user['location'] as String
        : ((user['bio'] as String?)?.trim().isNotEmpty == true
            ? user['bio'] as String
            : '');
    // The server reports the real relationship; local toggles win once tapped.
    final isFollowing = _followedUsers.contains(userId) ||
        (user['isFollowing'] == true && !_unfollowedUsers.contains(userId));

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => UserProfileScreen.navigate(context, userId),
            child: UserAvatar(
              url: ApiService.media(user['avatarUrl'] as String?),
              fallbackName: displayName,
              radius: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: GestureDetector(
              onTap: () => UserProfileScreen.navigate(context, userId),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayName,
                    style: GoogleFonts.hankenGrotesk(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.hankenGrotesk(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          TextButton(
            onPressed: () => _toggleFollow(userId, !isFollowing),
            style: TextButton.styleFrom(
              backgroundColor:
                  isFollowing ? Colors.transparent : _accent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(
                  color: isFollowing ? Colors.white24 : Colors.transparent,
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
            ),
            child: Text(
              isFollowing ? 'Following' : 'Follow',
              style: GoogleFonts.hankenGrotesk(
                color: isFollowing ? Colors.white70 : Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Optimistically flips the follow state, reverting if the server refuses.
  Future<void> _toggleFollow(String userId, bool follow) async {
    HapticFeedback.lightImpact();
    setState(() {
      if (follow) {
        _followedUsers.add(userId);
        _unfollowedUsers.remove(userId);
      } else {
        _followedUsers.remove(userId);
        _unfollowedUsers.add(userId);
      }
    });
    final ok = await ApiService.setFollowing(userId, follow);
    if (!mounted || ok) return;
    setState(() {
      if (follow) {
        _followedUsers.remove(userId);
      } else {
        _unfollowedUsers.remove(userId);
      }
    });
  }


  Widget _buildGrowYourTrybeSection() {
    return Container(
      color: const Color(0xFF1B1B1E).withValues(alpha: 0.3),
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.lightImpact();
                setState(() {
                  _currentNavIndex = 1;
                });
              },
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Grow your trybe',
                    style: GoogleFonts.hankenGrotesk(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Icon(Icons.arrow_forward, color: _accent, size: 20),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_suggestedUsers.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                "You're following everyone on Fitrybe right now. Check back as the community grows.",
                style: GoogleFonts.hankenGrotesk(
                  color: Colors.white30,
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
            )
          else
            SizedBox(
              height: 180,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: _suggestedUsers.length,
                separatorBuilder: (_, _) => const SizedBox(width: 14),
                itemBuilder: (context, index) {
                  final user = _suggestedUsers[index];
                  final name =
                      '${user['firstName'] ?? ''} ${user['lastName'] ?? ''}'
                          .trim();
                  return _buildRecommendationCard(
                    user['id'] as String,
                    name.isEmpty ? 'Fitrybe Athlete' : name,
                    (user['location'] as String?)?.trim() ?? '',
                    ApiService.media(user['avatarUrl'] as String?),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildRecommendationCard(
    String userId,
    String name,
    String location,
    String? imgUrl,
  ) {
    final isFollowing = _followedUsers.contains(userId);
    return Container(
      width: 150,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        children: [
          GestureDetector(
            onTap: () => UserProfileScreen.navigate(context, userId),
            child: Column(
              children: [
                UserAvatar(url: imgUrl, fallbackName: name, radius: 28),
                const SizedBox(height: 8),
                Text(
                  name,
                  style: GoogleFonts.hankenGrotesk(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  location.toUpperCase(),
                  style: GoogleFonts.hankenGrotesk(
                    color: Colors.white38,
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
          const Spacer(),
          SizedBox(
            width: double.infinity,
            height: 32,
            child: ElevatedButton(
              onPressed: () async {
                HapticFeedback.mediumImpact();
                final shouldFollow = !isFollowing;
                setState(() {
                  if (shouldFollow) {
                    _followedUsers.add(userId);
                  } else {
                    _followedUsers.remove(userId);
                  }
                });
                final ok = await ApiService.setFollowing(userId, shouldFollow);
                if (!ok && mounted) {
                  // Revert so the button never lies about server state.
                  setState(() {
                    if (shouldFollow) {
                      _followedUsers.remove(userId);
                    } else {
                      _followedUsers.add(userId);
                    }
                  });
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: isFollowing ? Colors.white12 : _accent,
                foregroundColor: isFollowing ? Colors.white : Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: EdgeInsets.zero,
                elevation: 0,
              ),
              child: Text(
                isFollowing ? 'Following' : 'Follow',
                style: GoogleFonts.hankenGrotesk(
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }



  Widget _buildBottomNavigationBar() {
    // Clear of the home indicator / gesture bar on every phone, rather than a
    // fixed 24 that left the icons sitting on it on some.
    final systemInset = MediaQuery.viewPaddingOf(context).bottom;
    // Frosted glass: whatever scrolls underneath is blurred and darkened, with
    // a faint light sheen and a fine bright edge along the top.
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
      decoration: BoxDecoration(
        // One gradient for tint and sheen together: a box can't take both a
        // colour and a gradient. Slightly lighter at the top, like glass
        // catching the light.
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            const Color(0xFF26262A).withValues(alpha: 0.55),
            const Color(0xFF0A0A0B).withValues(alpha: 0.62),
          ],
        ),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.14), width: 0.6),
        ),
      ),
      padding: EdgeInsets.only(
        top: 6,
        bottom: (systemInset > 0 ? systemInset : 12) + 4,
      ),
      child: Row(
        children: [
          Expanded(child: _buildNavItem(0, Symbols.home_rounded, 'Home')),
          Expanded(child: _buildNavItem(1, Symbols.group_rounded, 'Trybes')),
          Expanded(child: _buildNavItem(2, Symbols.directions_run_rounded, 'Activity')),
          Expanded(child: _buildNavItem(3, Symbols.monitor_heart_rounded, 'Clique')),
          Expanded(
            child: _buildNavItem(4, Symbols.notifications_rounded, 'Notification',
                showBadge: true),
          ),
        ],
      ),
        ),
      ),
    );
  }

  Widget _buildNavItem(int index, IconData icon, String label,
      {bool showBadge = false}) {
    final active = _currentNavIndex == index;
    final inactive = Colors.white.withValues(alpha: 0.45);

    return Semantics(
      selected: active,
      button: true,
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() => _currentNavIndex = index);
        },
        behavior: HitTestBehavior.opaque,
        // A full 52pt-tall target, so a tap near an icon still lands.
        child: SizedBox(
          height: 52,
          child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  icon,
                  size: 24,
                  fill: 1.0,
                  weight: 700,
                  grade: 200,
                  opticalSize: 24,
                  color: active ? Colors.white : inactive,
                ),
                if (showBadge)
                  Positioned(
                    top: -4,
                    right: -6,
                    child: ValueListenableBuilder<int>(
                      valueListenable: NotificationService().unreadCount,
                      builder: (context, count, _) {
                        if (count <= 0) return const SizedBox.shrink();
                        return Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 5, vertical: 1),
                          constraints: const BoxConstraints(minWidth: 17),
                          decoration: BoxDecoration(
                            color: _accent,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: Colors.black, width: 1.5),
                          ),
                          child: Text(
                            count > 99 ? '99+' : '$count',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.hankenGrotesk(
                              color: Colors.white,
                              fontSize: 9.5,
                              fontWeight: FontWeight.bold,
                              height: 1.3,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ],
          ),
        ),
      ),
    );
  }

}
