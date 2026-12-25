import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'activity_events.dart';
import 'package:http_parser/http_parser.dart' show MediaType;
import 'api_client.dart';

/// Single facade over the Fitrybe REST API.
///
/// Every call routes through [ApiClient] so auth headers and access-token
/// refresh are handled in one place. Read helpers degrade to empty
/// collections/null so screens can render an empty state instead of crashing,
/// while write helpers surface failures via [ApiException].
class ApiException implements Exception {
  final int statusCode;
  final String message;
  ApiException(this.statusCode, this.message);

  @override
  String toString() => message;
}

class ApiService {
  static final ApiClient _client = ApiClient();

  static String get baseUrl => _client.baseUrl;

  static String? media(String? path) => _client.resolveMediaUrl(path);

  // ── internals ──────────────────────────────────────────────────────────────

  static Map<String, dynamic> _decodeMap(http.Response res) {
    if (res.body.isEmpty) return const {};
    try {
      final decoded = jsonDecode(res.body);
      return decoded is Map<String, dynamic> ? decoded : {'data': decoded};
    } on FormatException {
      // Not JSON: a proxy's error page, or a limiter's plain-text reply.
      // Read as a failure with a sentence a person can act on, rather than
      // showing them a parser error.
      return {'error': _plainError(res.statusCode)};
    }
  }

  static String _plainError(int status) {
    if (status == 429) {
      return 'Too many attempts. Wait a few minutes and try again.';
    }
    if (status >= 500) {
      return 'Fitrybe is having trouble right now. Try again shortly.';
    }
    return 'Something went wrong (error $status). Try again.';
  }

  /// Throws [ApiException] carrying the backend's `error` message on non-2xx.
  static Map<String, dynamic> _ensureOk(http.Response res) {
    final body = _decodeMap(res);
    if (res.statusCode >= 300) {
      throw ApiException(
        res.statusCode,
        (body['error'] as String?) ?? 'Request failed (${res.statusCode})',
      );
    }
    return body;
  }

  static List<Map<String, dynamic>> _listOf(
      http.Response res, String key) {
    if (res.statusCode >= 300) return const [];
    final body = _decodeMap(res);
    final raw = body[key];
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static String _query(Map<String, dynamic> params) {
    final entries = params.entries
        .where((e) => e.value != null && '${e.value}'.isNotEmpty)
        .map((e) =>
            '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent('${e.value}')}');
    return entries.isEmpty ? '' : '?${entries.join('&')}';
  }

  /// Content type for an upload, derived from its extension.
  ///
  /// `MultipartFile.fromPath` does not sniff — it labels every file
  /// `application/octet-stream`, which the server has no reason to treat as an
  /// image. Sending the real type is what lets an upload be recognised.
  static MediaType _mediaTypeFor(String path) {
    final ext = path.toLowerCase().split('.').last;
    switch (ext) {
      case 'png':
        return MediaType('image', 'png');
      case 'webp':
        return MediaType('image', 'webp');
      case 'gif':
        return MediaType('image', 'gif');
      case 'heic':
      case 'heif':
        return MediaType('image', 'heic');
      case 'jpg':
      case 'jpeg':
      default:
        return MediaType('image', 'jpeg');
    }
  }

  static Future<List<http.MultipartFile>> _filesFrom(
    String field,
    List<File> files,
  ) async {
    final out = <http.MultipartFile>[];
    for (final f in files) {
      out.add(await http.MultipartFile.fromPath(
        field,
        f.path,
        filename: f.path.split(Platform.pathSeparator).last,
        contentType: _mediaTypeFor(f.path),
      ));
    }
    return out;
  }

  // ── 1. AUTH & ONBOARDING ───────────────────────────────────────────────────

  static Future<Map<String, dynamic>> register(
      String email, String password) async {
    final res = await _client
        .post('/auth/register', body: {'email': email, 'password': password});
    final data = _ensureOk(res);
    if (data['accessToken'] != null) {
      await _client.saveTokens(data['accessToken'], data['refreshToken'] ?? '');
    }
    return data;
  }

  static Future<Map<String, dynamic>> login(
      String email, String password) async {
    final res = await _client
        .post('/auth/login', body: {'email': email, 'password': password});
    final data = _ensureOk(res);
    if (data['accessToken'] != null) {
      await _client.saveTokens(data['accessToken'], data['refreshToken'] ?? '');
    }
    return data;
  }

  /// Exchanges a provider ID token for a Fitrybe session.
  ///
  /// The server verifies the token against the provider before it issues
  /// anything, so this call carries no email or name of its own — whatever the
  /// app claimed would be unsigned, and the token already says it.
  ///
  /// [firstName] and [lastName] exist only for Apple, which puts no name in its
  /// token and volunteers one exactly once. The server uses them to fill a
  /// blank on a new account and nothing else.
  static Future<Map<String, dynamic>> socialLogin(
    String provider,
    String idToken, {
    String? firstName,
    String? lastName,
    String? authorizationCode,
  }) async {
    final res = await _client.post('/auth/social', body: {
      'provider': provider,
      'idToken': idToken,
      'firstName': ?firstName,
      'lastName': ?lastName,
      'authorizationCode': ?authorizationCode,
    });
    final data = _ensureOk(res);
    if (data['accessToken'] != null) {
      await _client.saveTokens(data['accessToken'], data['refreshToken'] ?? '');
    }
    return data;
  }

  /// Asks for a reset code to be emailed.
  ///
  /// Succeeds whether or not the address has an account — the server answers
  /// identically either way, so that this screen cannot be used to find out who
  /// is a member. Throws only when something is actually wrong, such as the
  /// server having no mail configured or the caller asking too often.
  static Future<String> requestPasswordReset(String email) async {
    final res = await _client.post('/auth/forgot-password', body: {
      'email': email,
    });
    final data = _ensureOk(res);
    return (data['message'] as String?) ??
        'If that email has an account, a reset code is on its way.';
  }

  /// Spends the emailed code and sets a new password.
  ///
  /// On success the caller is signed straight in, having just proved both the
  /// address and the new password, so the tokens are stored here.
  static Future<Map<String, dynamic>> resetPassword({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    final res = await _client.post('/auth/reset-password', body: {
      'email': email,
      'code': code,
      'newPassword': newPassword,
    });
    final data = _ensureOk(res);
    if (data['accessToken'] != null) {
      await _client.saveTokens(data['accessToken'], data['refreshToken'] ?? '');
    }
    return data;
  }

  static Future<Map<String, dynamic>?> me() async {
    final res = await _client.get('/auth/me');
    if (res.statusCode >= 300) return null;
    return _decodeMap(res)['user'] as Map<String, dynamic>?;
  }

  /// Permanently deletes the signed-in account and everything in it.
  ///
  /// [password] is required for an account that has one, and must be omitted
  /// for one reached only through Google or Apple. There is no undo and no
  /// grace period: posts, activities, messages and memberships all go.
  static Future<void> deleteAccount({String? password}) async {
    final res = await _client.delete('/users/me', body: {
      'password': ?password,
    });
    if (res.statusCode >= 300) _ensureOk(res);
  }

  /// Every way this account can be signed in to, and whether each may be
  /// removed. The server refuses to remove the last one, and says so here so
  /// the screen can grey it out rather than offer an action that must fail.
  ///
  /// Returns null when the list could not be loaded. Deliberately not an empty
  /// stand-in: "no password and nothing connected" is a real state with its own
  /// buttons, and faking it on a failed request offers someone with a password
  /// the option to set a first one.
  static Future<Map<String, dynamic>?> getSignInMethods() async {
    final res = await _client.get('/users/me/identities');
    if (res.statusCode >= 300) return null;
    return _decodeMap(res);
  }

  /// Attaches another provider to the account already signed in.
  ///
  /// Not the same as signing in with it: this always attaches to the current
  /// account, whatever address the provider reports.
  static Future<void> linkSignInMethod(
    String provider,
    String idToken, {
    String? authorizationCode,
  }) async {
    final res = await _client.post('/users/me/identities', body: {
      'provider': provider,
      'idToken': idToken,
      'authorizationCode': ?authorizationCode,
    });
    _ensureOk(res);
  }

  static Future<void> unlinkSignInMethod(String provider) async {
    final res = await _client.delete('/users/me/identities/$provider');
    if (res.statusCode >= 300) _ensureOk(res);
  }

  static Future<Map<String, dynamic>?> updateProfile(
      Map<String, dynamic> body) async {
    final res = await _client.patch('/users/me', body: body);
    return _ensureOk(res)['user'] as Map<String, dynamic>?;
  }

  static Future<void> changePassword(
      String currentPassword, String newPassword) async {
    final res = await _client.post('/auth/change-password', body: {
      'currentPassword': currentPassword,
      'newPassword': newPassword,
    });
    final data = _ensureOk(res);
    // The change signs every other device out, so the server issues this one a
    // freshly versioned pair. Storing them keeps the current session alive.
    if (data['accessToken'] != null) {
      await _client.saveTokens(data['accessToken'], data['refreshToken'] ?? '');
    }
  }

  // ── 2. FEED & POSTS ────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getFeed({
    String? authorId,
    String? type,
    String? cursor,
    int limit = 20,
  }) async {
    final res = await _client.get('/posts${_query({
          'authorId': authorId,
          'type': type,
          'cursor': cursor,
          'limit': limit,
        })}');
    return _listOf(res, 'posts');
  }

  static Future<Map<String, dynamic>?> createPost({
    required String caption,
    String type = 'Update',
    String audience = 'EVERYONE',
    String? locationTag,
    String? activityId,
    String? trybeId,
    List<File> images = const [],
  }) async {
    final fields = <String, String>{
      'caption': caption,
      'type': type,
      'audience': audience,
      if (locationTag != null && locationTag.isNotEmpty)
        'locationTag': locationTag,
      'activityId': ?activityId,
      // Shares it into that Trybe, for its members only.
      'trybeId': ?trybeId,
    };
    final res = await _client.multipartPost(
      '/posts',
      fields: fields,
      files: images.isEmpty ? null : await _filesFrom('images', images),
    );
    return _ensureOk(res)['post'] as Map<String, dynamic>?;
  }

  /// One post, with its live counts and the caller's own like state.
  ///
  /// A card hands the detail screen whatever it was holding, which may be a
  /// few minutes old or, from a surface that lists posts differently, missing
  /// the counts altogether. Returns null if the post is gone or hidden.
  static Future<Map<String, dynamic>?> getPost(String postId) async {
    final res = await _client.get('/posts/$postId');
    if (res.statusCode >= 300) return null;
    return _decodeMap(res)['post'] as Map<String, dynamic>?;
  }

  static Future<bool> setLiked(String postId, bool liked) async {
    final res = liked
        ? await _client.post('/posts/$postId/like')
        : await _client.delete('/posts/$postId/like');
    return res.statusCode < 300;
  }

  /// Edits a post's text. Only the author may do this.
  static Future<Map<String, dynamic>?> updatePost(
    String postId, {
    String? caption,
    String? locationTag,
  }) async {
    final res = await _client.patch('/posts/$postId', body: {
      'caption': ?caption,
      'locationTag': ?locationTag,
    });
    return _ensureOk(res)['post'] as Map<String, dynamic>?;
  }

  static Future<bool> deletePost(String postId) async {
    final res = await _client.delete('/posts/$postId');
    return res.statusCode < 300;
  }

  static Future<List<Map<String, dynamic>>> getComments(String postId) async {
    final res = await _client.get('/posts/$postId/comments');
    return _listOf(res, 'comments');
  }

  /// Adds a comment, or a reply when [parentId] is given.
  static Future<Map<String, dynamic>?> addComment(
    String postId,
    String text, {
    String? parentId,
  }) async {
    final res = await _client.post('/posts/$postId/comments', body: {
      'text': text,
      'parentId': ?parentId,
    });
    return _ensureOk(res)['comment'] as Map<String, dynamic>?;
  }

  /// Likes or unlikes a comment, returning its new like count.
  static Future<int?> setCommentLiked(
    String postId,
    String commentId,
    bool liked,
  ) async {
    final path = '/posts/$postId/comments/$commentId/like';
    final res = liked ? await _client.post(path) : await _client.delete(path);
    if (res.statusCode >= 300) return null;
    return (_decodeMap(res)['likeCount'] as num?)?.toInt();
  }

  // ── 3. ACTIVITIES & ANALYTICS ──────────────────────────────────────────────

  static Future<Map<String, dynamic>?> logActivity(
      Map<String, dynamic> activity) async {
    final res = await _client.post('/activities', body: activity);
    final saved = _ensureOk(res)['activity'] as Map<String, dynamic>?;
    ActivityEvents.notifyChanged();
    return saved;
  }

  /// Files workouts read from Apple Health or Health Connect.
  ///
  /// The server decides what is new: sending the same workout again, or one
  /// that matches a session recorded in the app, stores nothing. Answers with
  /// `imported` and `duplicates`.
  static Future<Map<String, dynamic>> importActivities(
      List<Map<String, dynamic>> activities) async {
    final res = await _client
        .post('/activities/import', body: {'activities': activities});
    final body = _ensureOk(res);
    if (((body['imported'] as num?) ?? 0) > 0) ActivityEvents.notifyChanged();
    return body;
  }

  /// [source] narrows to where workouts were recorded, 'RECORDED' or
  /// 'CLIQUE'. Left out, both come back, which is what totals and stats want.
  static Future<List<Map<String, dynamic>>> getActivities({
    String? userId,
    String? type,
    String? source,
    String? cliqueSessionId,
    int limit = 20,
    bool throwOnError = false,
  }) async {
    final res = await _client.get('/activities${_query({
          'userId': userId,
          'type': type,
          'source': source,
          'cliqueSessionId': cliqueSessionId,
          'limit': limit,
        })}');
    if (throwOnError) _ensureOk(res);
    return _listOf(res, 'activities');
  }

  /// Your own figures by default, or another athlete's when [userId] is given.
  /// The server builds someone else's from what they let others see, and
  /// returns an empty summary if they have hidden their workouts.
  ///
  /// With [throwOnError] a failure throws [ApiException] instead of returning
  /// an empty map, for a screen that would otherwise show zeroes as if they
  /// were real.
  static Future<Map<String, dynamic>> getAnalytics(
      {String? userId, bool throwOnError = false}) async {
    final res =
        await _client.get('/activities/analytics${_query({'userId': userId})}');
    if (throwOnError) return _ensureOk(res);
    if (res.statusCode >= 300) return const {};
    return _decodeMap(res);
  }

  /// One workout in full, its route included. Null when it cannot be loaded.
  static Future<Map<String, dynamic>?> getActivity(String activityId) async {
    try {
      final res = await _client.get('/activities/$activityId');
      if (res.statusCode >= 300) return null;
      return _decodeMap(res)['activity'] as Map<String, dynamic>?;
    } on NetworkException {
      return null;
    }
  }

  static Future<bool> deleteActivity(String activityId) async {
    final res = await _client.delete('/activities/$activityId');
    final ok = res.statusCode < 300;
    if (ok) ActivityEvents.notifyChanged();
    return ok;
  }

  // ── 4. GOALS ───────────────────────────────────────────────────────────────

  static Future<Map<String, dynamic>> getGoals({bool throwOnError = false}) async {
    final res = await _client.get('/goals');
    if (throwOnError) return _ensureOk(res);
    if (res.statusCode >= 300) return const {};
    return _decodeMap(res);
  }

  static Future<Map<String, dynamic>?> updateGoals(
      Map<String, dynamic> goals) async {
    final res = await _client.put('/goals', body: goals);
    final goal = _ensureOk(res)['goal'] as Map<String, dynamic>?;
    ActivityEvents.notifyChanged();
    return goal;
  }

  /// Removes the goal for one period, leaving the others in place.
  /// [period] is DAILY, WEEKLY or MONTHLY.
  static Future<bool> deleteGoal(String period) async {
    final res = await _client.delete('/goals/${period.toUpperCase()}');
    final ok = res.statusCode < 300;
    if (ok) ActivityEvents.notifyChanged();
    return ok;
  }

  // ── 5. TRYBES ──────────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getTrybes({
    String? category,
    String? search,
    bool? mine,
    int limit = 20,
  }) async {
    final res = await _client.get('/trybes${_query({
          'category': category,
          'search': search,
          'mine': mine == true ? 'true' : null,
          'limit': limit,
        })}');
    return _listOf(res, 'trybes');
  }

  static Future<Map<String, dynamic>?> getTrybe(String trybeId) async {
    final res = await _client.get('/trybes/$trybeId');
    if (res.statusCode >= 300) return null;
    return _decodeMap(res)['trybe'] as Map<String, dynamic>?;
  }

  static Future<Map<String, dynamic>?> createTrybe({
    required String name,
    String? description,
    String? category,
    String? location,
    bool isPublic = true,
    List<String> activityInterests = const [],
    double? weeklyGoalKm,
    File? image,
  }) async {
    final fields = <String, String>{
      'name': name,
      'isPublic': isPublic.toString(),
      if (weeklyGoalKm != null) 'weeklyGoalKm': '$weeklyGoalKm',
      if (description != null && description.isNotEmpty)
        'description': description,
      if (category != null && category.isNotEmpty) 'category': category,
      if (location != null && location.isNotEmpty) 'location': location,
      // Multipart fields can't repeat a key; the backend splits this list.
      if (activityInterests.isNotEmpty)
        'activityInterests': activityInterests.join(','),
    };
    final res = await _client.multipartPost(
      '/trybes',
      fields: fields,
      files: image == null ? null : await _filesFrom('image', [image]),
    );
    return _ensureOk(res)['trybe'] as Map<String, dynamic>?;
  }

  static Future<List<Map<String, dynamic>>> getTrybeMembers(
      String trybeId) async {
    final res = await _client.get('/trybes/$trybeId/members');
    return _listOf(res, 'members');
  }

  /// Members ranked by distance since [since], or all time when null, plus the
  /// Trybe's combined distance. [since] is the start of the athlete's own week
  /// or month in their timezone, which only the app knows.
  static Future<Map<String, dynamic>> getTrybeLeaderboard(
    String trybeId, {
    DateTime? since,
  }) async {
    final res = await _client.get('/trybes/$trybeId/leaderboard${_query({
          'since': since?.toUtc().toIso8601String(),
        })}');
    if (res.statusCode >= 300) {
      return {'leaderboard': <Map<String, dynamic>>[], 'totalDistanceKm': 0.0};
    }
    return {
      'leaderboard': _listOf(res, 'leaderboard'),
      'totalDistanceKm':
          (_decodeMap(res)['totalDistanceKm'] as num?)?.toDouble() ?? 0.0,
    };
  }

  /// Edits a Trybe. Only fields that are passed change. [clearWeeklyGoal]
  /// removes the goal, and [removeImage] the photo, unless a new [image] is
  /// given.
  static Future<Map<String, dynamic>> updateTrybe(
    String trybeId, {
    String? name,
    String? description,
    String? location,
    String? category,
    bool? isPublic,
    List<String>? activityInterests,
    double? weeklyGoalKm,
    bool clearWeeklyGoal = false,
    File? image,
    bool removeImage = false,
  }) async {
    final fields = <String, String>{
      'name': ?name,
      'description': ?description,
      'location': ?location,
      'category': ?category,
      if (isPublic != null) 'isPublic': '$isPublic',
      if (activityInterests != null)
        'activityInterests': activityInterests.join(','),
      if (clearWeeklyGoal)
        'weeklyGoalKm': ''
      else if (weeklyGoalKm != null)
        'weeklyGoalKm': '$weeklyGoalKm',
      if (removeImage && image == null) 'removeImage': 'true',
    };
    final res = await _client.multipartPost(
      '/trybes/$trybeId',
      method: 'PATCH',
      fields: fields,
      files: image == null ? null : await _filesFrom('image', [image]),
    );
    return _ensureOk(res)['trybe'] as Map<String, dynamic>;
  }

  static Future<void> deleteTrybe(String trybeId) async {
    final res = await _client.delete('/trybes/$trybeId');
    if (res.statusCode >= 300) _ensureOk(res);
  }

  /// Posts from everyone in every Trybe the athlete belongs to.
  static Future<List<Map<String, dynamic>>> getMyTrybesFeed({
    String? cursor,
    int limit = 20,
  }) async {
    final res = await _client
        .get('/trybes/feed${_query({'cursor': cursor, 'limit': limit})}');
    return _listOf(res, 'posts');
  }

  static Future<void> setTrybeMuted(String trybeId, bool muted) async {
    final res =
        await _client.put('/trybes/$trybeId/mute', body: {'muted': muted});
    _ensureOk(res);
  }

  /// [role] is 'CAPTAIN' or 'MEMBER'. Only the creator can do this.
  static Future<void> setTrybeMemberRole(
    String trybeId,
    String userId,
    String role,
  ) async {
    final res = await _client.patch(
      '/trybes/$trybeId/members/$userId/role',
      body: {'role': role},
    );
    _ensureOk(res);
  }

  static Future<void> removeTrybeMember(String trybeId, String userId) async {
    final res = await _client.delete('/trybes/$trybeId/members/$userId');
    if (res.statusCode >= 300) _ensureOk(res);
  }

  /// Sends an invite and says what happened: 'invited', 'alreadyInvited' or
  /// 'alreadyMember'. Throws with the server's reason otherwise.
  static Future<String> sendTrybeInvite(String trybeId, String userId) async {
    final res = await _client
        .post('/trybes/$trybeId/invite', body: {'userId': userId});
    final data = _ensureOk(res);
    if (data['alreadyMember'] == true) return 'alreadyMember';
    if (data['alreadyInvited'] == true) return 'alreadyInvited';
    return 'invited';
  }

  /// Athletes who could be invited to a Trybe. Current members are left out,
  /// and anyone with a pending invite comes back with `invited: true`.
  static Future<List<Map<String, dynamic>>> getTrybeInviteCandidates(
    String trybeId, {
    String? search,
    int limit = 25,
  }) async {
    final res = await _client.get('/trybes/$trybeId/invite-candidates${_query({
          'search': search,
          'limit': limit,
        })}');
    return _listOf(res, 'users');
  }

  /// Upcoming events soonest first, or past ones most recent first. Throws on
  /// failure so the screen can say so instead of showing an empty list.
  static Future<List<Map<String, dynamic>>> getTrybeEvents(
    String trybeId, {
    bool past = false,
  }) async {
    final res = await _client.get(
        '/trybes/$trybeId/events${_query({'when': past ? 'past' : 'upcoming'})}');
    if (res.statusCode >= 300) _ensureOk(res);
    return _listOf(res, 'events');
  }

  /// Creates an event, or updates [eventId] when given. Passing a null [endsAt]
  /// on an update removes the end time.
  static Future<Map<String, dynamic>> saveTrybeEvent(
    String trybeId, {
    String? eventId,
    required String title,
    String? description,
    String? location,
    String? activityType,
    required DateTime startsAt,
    DateTime? endsAt,
  }) async {
    final body = <String, dynamic>{
      'title': title,
      'description': ?description,
      'location': ?location,
      'activityType': ?activityType,
      'startsAt': startsAt.toUtc().toIso8601String(),
      'endsAt': endsAt?.toUtc().toIso8601String(),
    };
    final res = eventId == null
        ? await _client.post('/trybes/$trybeId/events', body: body)
        : await _client.patch('/trybes/$trybeId/events/$eventId', body: body);
    final data = _ensureOk(res);
    return (data['event'] as Map<String, dynamic>?) ?? data;
  }

  static Future<void> deleteTrybeEvent(String trybeId, String eventId) async {
    final res = await _client.delete('/trybes/$trybeId/events/$eventId');
    if (res.statusCode >= 300) _ensureOk(res);
  }

  /// Returns `going` and the new `goingCount`.
  static Future<Map<String, dynamic>> setEventRsvp(
    String trybeId,
    String eventId,
    bool going,
  ) async {
    final path = '/trybes/$trybeId/events/$eventId/rsvp';
    final res = going ? await _client.post(path) : await _client.delete(path);
    return _ensureOk(res);
  }

  /// [reason] is SPAM, HARASSMENT, INAPPROPRIATE, MISINFORMATION or OTHER. The
  /// post is also hidden for the reporter.
  static Future<void> reportPost(
    String postId, {
    required String reason,
    String? details,
  }) async {
    final res = await _client.post('/posts/$postId/report', body: {
      'reason': reason,
      'details': ?details,
    });
    _ensureOk(res);
  }

  /// Hides a post from every feed for this athlete only, or brings it back.
  static Future<void> setPostHidden(String postId, bool hidden) async {
    final path = '/posts/$postId/hide';
    final res = hidden ? await _client.post(path) : await _client.delete(path);
    _ensureOk(res);
  }

  static Future<List<Map<String, dynamic>>> getTrybePosts(
      String trybeId) async {
    final res = await _client.get('/trybes/$trybeId/posts');
    return _listOf(res, 'posts');
  }

  static Future<bool> inviteToTrybe(String trybeId, String userId) async {
    final res = await _client
        .post('/trybes/$trybeId/invite', body: {'userId': userId});
    return res.statusCode < 300;
  }

  /// Joins a Trybe and throws with the server's reason if it refuses, such as a
  /// private Trybe with no invite. [setTrybeMembership] only reports success,
  /// which suits a toggle but leaves an invite with nothing to explain.
  static Future<void> joinTrybe(String trybeId) async {
    final res = await _client.post('/trybes/$trybeId/join');
    _ensureOk(res);
  }

  static Future<bool> setTrybeMembership(String trybeId, bool join) async {
    final res = join
        ? await _client.post('/trybes/$trybeId/join')
        : await _client.delete('/trybes/$trybeId/join');
    return res.statusCode < 300;
  }

  // ── 6. CLIQUES (live group sessions) ───────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getCliques({String? status}) async {
    final res = await _client.get('/cliques${_query({'status': status})}');
    return _listOf(res, 'sessions');
  }

  static Future<Map<String, dynamic>?> getClique(String sessionId) async {
    final res = await _client.get('/cliques/$sessionId');
    if (res.statusCode >= 300) return null;
    return _decodeMap(res)['session'] as Map<String, dynamic>?;
  }

  /// Whether a Clique session is still worth recording against.
  ///
  /// True while it is upcoming or live, false once it has been completed,
  /// cancelled or deleted, and null when the question could not be asked at
  /// all. A caller must treat null as "leave it alone": dropping someone's
  /// workout because their train went into a tunnel would be worse than
  /// keeping a stale one.
  static Future<bool?> cliqueStillRunning(String sessionId) async {
    try {
      final res = await _client.get('/cliques/$sessionId');
      if (res.statusCode == 404 || res.statusCode == 410) return false;
      if (res.statusCode >= 300) return null;
      final session = _decodeMap(res)['session'];
      if (session is! Map) return false;
      final status = '${session['status'] ?? ''}'.toUpperCase();
      return status == 'LIVE' || status == 'UPCOMING';
    } catch (_) {
      // Offline, or the server is unreachable: unknown, not gone.
      return null;
    }
  }

  static Future<Map<String, dynamic>?> createClique(
      Map<String, dynamic> body) async {
    final res = await _client.post('/cliques', body: body);
    return _ensureOk(res)['session'] as Map<String, dynamic>?;
  }

  /// Accepts an invite and enters the lobby. Throws [ApiException] with the
  /// server's reason when the session is invite-only or already finished.
  static Future<void> joinClique(String sessionId) async {
    final res = await _client.post('/cliques/$sessionId/join');
    _ensureOk(res);
  }

  static Future<bool> leaveClique(String sessionId) async {
    final res = await _client.post('/cliques/$sessionId/leave');
    return res.statusCode < 300;
  }

  static Future<bool> inviteToClique(String sessionId, String userId) async {
    final res = await _client
        .post('/cliques/$sessionId/invite', body: {'userId': userId});
    return res.statusCode < 300;
  }

  /// Sets the caller's lobby readiness for a clique session.
  /// Ends the caller's own leg of a Clique and settles their leaderboard row.
  /// Everyone finishes separately; the server closes the session once nobody
  /// is still running.
  static Future<bool> finishClique(
    String sessionId, {
    required double distance,
    required int duration,
    int calories = 0,
    bool endSession = false,
  }) async {
    final res = await _client.post('/cliques/$sessionId/finish', body: {
      'distance': distance,
      'duration': duration,
      'calories': calories,
      'endSession': endSession,
    });
    final ok = res.statusCode < 300;
    // Finishing files this athlete's figures for the session.
    if (ok) ActivityEvents.notifyChanged();
    return ok;
  }

  static Future<bool> setCliqueReady(String sessionId, bool isReady) async {
    final res = await _client
        .patch('/cliques/$sessionId/ready', body: {'isReady': isReady});
    return res.statusCode < 300;
  }

  static Future<Map<String, dynamic>?> updateCliqueStatus(
      String sessionId, String status) async {
    final res = await _client
        .patch('/cliques/$sessionId/status', body: {'status': status});
    return _ensureOk(res)['session'] as Map<String, dynamic>?;
  }

  // ── 7. CHAT ────────────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getConversations() async {
    final res = await _client.get('/chat/conversations');
    return _listOf(res, 'conversations');
  }

  /// Returns the id of the direct/Trybe conversation, creating it on first use.
  static Future<String?> createConversation({
    String? userId,
    String? trybeId,
  }) async {
    final res = await _client.post('/chat/conversations', body: {
      'recipientId': ?userId,
      'trybeId': ?trybeId,
    });
    return _ensureOk(res)['conversationId'] as String?;
  }

  /// Uploads a chat attachment and returns its absolute URL.
  static Future<String?> uploadChatImage(File file) async {
    final res = await _client.multipartPost('/chat/upload',
        files: await _filesFrom('image', [file]));
    return _ensureOk(res)['url'] as String?;
  }

  static Future<List<Map<String, dynamic>>> getMessages(
      String conversationId) async {
    final res =
        await _client.get('/chat/conversations/$conversationId/messages');
    return _listOf(res, 'messages');
  }

  static Future<Map<String, dynamic>?> sendMessage(
    String conversationId,
    String text, {
    String? mediaUrl,
    String? replyToId,
  }) async {
    final res = await _client.post(
      '/chat/conversations/$conversationId/messages',
      body: {
        'text': text,
        'mediaUrl': ?mediaUrl,
        'replyToId': ?replyToId,
      },
    );
    return _ensureOk(res)['message'] as Map<String, dynamic>?;
  }

  /// Removes one of your own messages for everyone in the thread.
  static Future<bool> deleteMessage(
    String conversationId,
    String messageId,
  ) async {
    final res = await _client
        .delete('/chat/conversations/$conversationId/messages/$messageId');
    return res.statusCode < 300;
  }

  static Future<void> markConversationRead(String conversationId) async {
    await _client.post('/chat/conversations/$conversationId/read');
  }

  /// How many conversations have messages this athlete has not read, for the
  /// badge on the messages icon. Null when it could not be found out, so a
  /// failed request leaves the badge as it was rather than clearing it.
  static Future<int?> getUnreadConversationCount() async {
    try {
      final res = await _client.get('/chat/unread');
      if (res.statusCode >= 300) return null;
      return (_decodeMap(res)['unreadConversations'] as num?)?.toInt();
    } catch (_) {
      return null;
    }
  }

  // ── 8. NOTIFICATIONS ───────────────────────────────────────────────────────

  static Future<Map<String, dynamic>> getNotifications(
      {bool unreadOnly = false}) async {
    final res = await _client
        .get('/notifications${_query({'unreadOnly': unreadOnly ? 'true' : null})}');
    if (res.statusCode >= 300) return const {'notifications': [], 'unreadCount': 0};
    return _decodeMap(res);
  }

  static Future<bool> markNotificationRead(String id) async {
    final res = await _client.patch('/notifications/$id/read');
    return res.statusCode < 300;
  }

  static Future<bool> markAllNotificationsRead() =>
      markNotificationRead('all');

  static Future<bool> deleteNotification(String id) async {
    final res = await _client.delete('/notifications/$id');
    return res.statusCode < 300;
  }

  /// Registers this phone as somewhere to send push notifications, by its
  /// Firebase Installation ID.
  ///
  /// Called on every launch, not only the first: the id changes whenever the
  /// app is reinstalled or restored to a new phone, and registering an existing
  /// one moves it to whoever is signed in now.
  ///
  /// Throws so [PushService] can log the reason and try again next launch.
  static Future<Map<String, dynamic>> registerDevice({
    required String fid,
    required String platform,
  }) async {
    final res = await _client.post(
      '/notifications/devices',
      body: {'fid': fid, 'platform': platform},
    );
    return _ensureOk(res);
  }

  /// Stops this phone receiving the signed-out athlete's notifications.
  static Future<bool> unregisterDevice(String fid) async {
    final res = await _client.delete(
      '/notifications/devices',
      body: {'fid': fid},
    );
    return res.statusCode < 300;
  }

  /// Which kinds of push this athlete wants, and whether the server can send
  /// any at all. An account that has never changed a setting gets the
  /// defaults rather than an empty map.
  static Future<Map<String, dynamic>> getNotificationPreferences() async {
    final res = await _client.get('/notifications/preferences');
    return _ensureOk(res);
  }

  /// Changes some of them. Only the switches passed are touched, so a screen
  /// can send the one that was flipped.
  static Future<Map<String, dynamic>> updateNotificationPreferences(
      Map<String, bool> changes) async {
    final res = await _client.patch(
      '/notifications/preferences',
      body: changes,
    );
    return _ensureOk(res);
  }

  // ── 9. USERS & SOCIAL GRAPH ────────────────────────────────────────────────

  /// A profile and its counts. With [throwOnError], a failed request throws
  /// instead of coming back empty, so a screen can tell "no followers" from
  /// "could not load".
  static Future<Map<String, dynamic>> getUserProfile(String userId,
      {bool throwOnError = false}) async {
    final res = await _client.get('/users/$userId');
    if (throwOnError) return _ensureOk(res);
    if (res.statusCode >= 300) return const {};
    return _decodeMap(res);
  }

  static Future<List<Map<String, dynamic>>> searchUsers(
    String query, {
    bool suggested = false,
    int limit = 20,
  }) async {
    final res = await _client.get('/users/search${_query({
          'query': query,
          'suggested': suggested ? 'true' : null,
          'limit': limit,
        })}');
    return _listOf(res, 'users');
  }

  static Future<List<Map<String, dynamic>>> getFollowers(String userId) async {
    final res = await _client.get('/users/$userId/followers');
    return _listOf(res, 'followers');
  }

  static Future<List<Map<String, dynamic>>> getFollowing(String userId) async {
    final res = await _client.get('/users/$userId/following');
    return _listOf(res, 'following');
  }

  static Future<bool> setFollowing(String userId, bool follow) async {
    final res = follow
        ? await _client.post('/users/$userId/follow')
        : await _client.delete('/users/$userId/follow');
    return res.statusCode < 300;
  }

  /// Blocks or unblocks someone. Blocking ends follows both ways and hides each
  /// from the other; unblocking does not bring the follows back.
  static Future<void> setBlocked(String userId, bool blocked) async {
    final path = '/users/$userId/block';
    final res = blocked ? await _client.post(path) : await _client.delete(path);
    _ensureOk(res);
  }

  /// People this athlete has blocked. Throws so the screen can say it failed.
  static Future<List<Map<String, dynamic>>> getBlockedUsers() async {
    final res = await _client.get('/users/me/blocks');
    if (res.statusCode >= 300) _ensureOk(res);
    return _listOf(res, 'users');
  }

  static Future<Map<String, dynamic>?> uploadAvatar(File file) async {
    final res = await _client.multipartPost('/users/me/avatar',
        files: await _filesFrom('avatar', [file]));
    return _ensureOk(res)['user'] as Map<String, dynamic>?;
  }

  static Future<Map<String, dynamic>?> uploadBanner(File file) async {
    final res = await _client.multipartPost('/users/me/banner',
        files: await _filesFrom('banner', [file]));
    return _ensureOk(res)['user'] as Map<String, dynamic>?;
  }

  // ── 10. SUBSCRIPTION & ACHIEVEMENTS ────────────────────────────────────────

  static Future<Map<String, dynamic>> getSubscriptionStatus() async {
    final res = await _client.get('/subscription/status');
    if (res.statusCode >= 300) return const {'isPro': false};
    return _decodeMap(res);
  }

  static Future<Map<String, dynamic>> subscribe(String plan) async {
    final res = await _client.post('/subscription/subscribe', body: {'plan': plan});
    return _ensureOk(res);
  }

  static Future<Map<String, dynamic>> cancelSubscription() async {
    final res = await _client.post('/subscription/cancel');
    return _ensureOk(res);
  }

  // ── CHALLENGES ─────────────────────────────────────────────────────────────
  //
  // ChallengeService is what screens use; these only carry the requests. All
  // of them throw [ApiException] on failure.

  static Future<List<Map<String, dynamic>>> getChallenges({String? trybeId}) async {
    final res = await _client.get('/challenges${_query({'trybeId': trybeId})}');
    if (res.statusCode >= 300) _ensureOk(res);
    return _listOf(res, 'challenges');
  }

  /// `challenge` and its `leaderboard`, which every call below also answers with.
  static Future<Map<String, dynamic>> getChallenge(String id) async =>
      _ensureOk(await _client.get('/challenges/$id'));

  static Future<Map<String, dynamic>> createChallenge(
          Map<String, dynamic> challenge) async =>
      _ensureOk(await _client.post('/challenges', body: challenge));

  static Future<Map<String, dynamic>> updateChallenge(
          String id, Map<String, dynamic> changes) async =>
      _ensureOk(await _client.patch('/challenges/$id', body: changes));

  static Future<void> deleteChallenge(String id) async =>
      _ensureOk(await _client.delete('/challenges/$id'));

  /// [dayOffsets] is the phone's minutes from UTC at each of the challenge's
  /// midnights, so its days are this athlete's days.
  static Future<Map<String, dynamic>> joinChallenge(
          String id, List<int> dayOffsets) async =>
      _ensureOk(await _client
          .post('/challenges/$id/join', body: {'dayOffsets': dayOffsets}));

  static Future<Map<String, dynamic>> leaveChallenge(String id) async =>
      _ensureOk(await _client.delete('/challenges/$id/join'));

  static Future<Map<String, dynamic>> setChallengeTimezone(
          String id, List<int> dayOffsets) async =>
      _ensureOk(await _client
          .put('/challenges/$id/timezone', body: {'dayOffsets': dayOffsets}));

  static Future<Map<String, dynamic>> getAchievements() async {
    final res = await _client.get('/achievements');
    if (res.statusCode >= 300) {
      return const {'unlockedMap': {}, 'unlockedCount': 0, 'totalCount': 0};
    }
    return _decodeMap(res);
  }

  static Future<Map<String, dynamic>?> unlockAchievement(
      String achievementId) async {
    try {
      final res = await _client
          .post('/achievements/unlock', body: {'achievementId': achievementId});
      return _ensureOk(res);
    } catch (e) {
      debugPrint('unlockAchievement error: $e');
      return null;
    }
  }
}
