import 'package:flutter/material.dart';

import 'package:google_fonts/google_fonts.dart';

import '../screens/challenge_detail_screen.dart';
import '../screens/chat_detail_screen.dart';
import '../screens/clique_live_activity_screen.dart';
import '../screens/messaging_screen.dart';
import '../screens/post_detail_screen.dart';
import '../screens/trybe_detail_screen.dart';
import '../screens/user_profile_screen.dart';
import 'api_service.dart';
import 'app_navigator.dart';

/// Opens whatever a tapped notification is about.
///
/// The same routing serves a push tapped on the lock screen, a push tapped
/// while Fitrybe is open, and a notification tapped in the notifications tab,
/// so all three land in the same place. It works from [AppNavigator] rather
/// than a passed-in context, because a notification tapped while the app was
/// closed arrives before any screen exists.
class NotificationRouter {
  NotificationRouter._();

  /// A tap that arrived before the first frame, held until there is a
  /// navigator to use. Without this, launching the app from a notification
  /// opens the feed and silently drops where it was pointing.
  static Map<String, dynamic>? _pending;

  /// Routes a notification's payload. Keys match what the server sends:
  /// `type`, `entityId`, `commentId`, `actorId`.
  static Future<void> open(Map<String, dynamic> data) async {
    if (AppNavigator.context == null) {
      _pending = data;
      return;
    }

    // Deferred to after the current frame rather than run here. A notification
    // that launched the app is read during the home screen's initState, and
    // pushing a route or popping to a tab in the middle of a build throws.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = AppNavigator.context;
      if (context == null) {
        _pending = data;
        return;
      }
      _route(context, data);
    });
  }

  /// Called once the app is up, to honour a tap that arrived before it was.
  static Future<void> flushPending() async {
    final held = _pending;
    if (held == null) return;
    _pending = null;
    await open(held);
  }

  static String? _str(Map<String, dynamic> data, String key) {
    final value = data[key];
    if (value == null) return null;
    final text = '$value'.trim();
    return text.isEmpty || text == 'null' ? null : text;
  }

  static Future<void> _route(BuildContext context, Map<String, dynamic> data) async {
    final type = (_str(data, 'type') ?? '').toUpperCase();
    final entityId = _str(data, 'entityId');

    switch (type) {
      case 'LIKE':
      case 'COMMENT':
        if (entityId == null) break;
        await PostDetailScreen.openById(
          context,
          entityId,
          focusCommentId: _str(data, 'commentId'),
          // An older notification carries no comment id, so at least land on
          // the comments rather than the top of the post.
          openAtComments: type == 'COMMENT',
        );
        return;

      case 'FOLLOW':
        // The only kind whose destination is the person, not the thing.
        final actorId = _str(data, 'actorId');
        if (actorId == null) break;
        UserProfileScreen.navigate(context, actorId);
        return;

      case 'TRYBE_EVENT':
        if (entityId == null) break;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => TrybeDetailScreen(trybeId: entityId, title: '', initialTab: 2),
          ),
        );
        return;

      case 'CHALLENGE':
        if (entityId == null) break;
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => ChallengeDetailScreen(challengeId: entityId)),
        );
        return;

      case 'MESSAGE':
        if (entityId == null) break;
        await _openConversation(context, entityId);
        return;

      case 'TRYBE_INVITE':
      case 'CLIQUE_INVITE':
        // Deliberately the notifications tab rather than the Trybe or the
        // lobby: that is where Accept and Ignore live, and an invitation you
        // cannot answer from where it dropped you is worse than useless.
        break;

      case 'SYSTEM':
      default:
        break;
    }

    // Everything unrecognised, and every invite, lands on the list — which is
    // never wrong, only less specific.
    AppNavigator.goToTab(AppNavigator.notificationsTab);
  }

  /// Runs [then] once there is a navigator, holding it until the app is up
  /// when a notification launched it.
  static void _whenReady(void Function(BuildContext context) then) {
    void attempt([int tries = 0]) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final context = AppNavigator.context;
        if (context != null) {
          then(context);
        } else if (tries < 20) {
          // Launched from a notification: the first screens are still
          // coming up. Checked again on the next frames for a short while.
          attempt(tries + 1);
        }
      });
    }

    attempt();
  }

  /// Opens a Clique lobby, after its invitation was accepted from a
  /// notification. The screen loads the session itself; the name and kind are
  /// only there so its header is right while it does.
  static void openCliqueLobby(String sessionId) {
    _whenReady((context) async {
      final session = await ApiService.getClique(sessionId);
      if (!context.mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => CliqueLiveActivityScreen(
            sessionId: sessionId,
            activityName: '${session?['title'] ?? 'Clique'}',
            activityType: '${session?['activityType'] ?? 'Run'}',
            isUpcoming: '${session?['status'] ?? ''}'.toUpperCase() == 'UPCOMING',
          ),
        ),
      );
    });
  }

  /// Opens a Trybe, after its invitation was accepted from a notification.
  static void openTrybe(String trybeId) {
    _whenReady((context) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => TrybeDetailScreen(trybeId: trybeId, title: '')),
      );
    });
  }

  /// A short line confirming what a notification button did, or why it
  /// did not.
  static void showMessage(String message) {
    _whenReady((context) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF1F1F22),
          content: Text(
            message,
            style: GoogleFonts.hankenGrotesk(color: Colors.white70),
          ),
        ),
      );
    });
  }

  /// Opens a chat thread. The push carries only the conversation id, so the
  /// name and picture the chat screen needs are looked up first.
  static Future<void> _openConversation(BuildContext context, String conversationId) async {
    Map<String, dynamic>? conversation;
    try {
      final all = await ApiService.getConversations();
      conversation = all.firstWhere(
        (c) => '${c['id']}' == conversationId,
        orElse: () => const <String, dynamic>{},
      );
      if (conversation.isEmpty) conversation = null;
    } catch (e) {
      debugPrint('NotificationRouter: could not load conversation: $e');
    }

    if (!context.mounted) return;

    if (conversation == null) {
      // Deleted, left, or simply unreachable — the inbox is the honest answer.
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const MessagingScreen()),
      );
      return;
    }

    final isTrybe = '${conversation['type']}'.toUpperCase() != 'DIRECT';
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatDetailScreen(
          chatId: conversationId,
          name: '${conversation!['title'] ?? (isTrybe ? 'Trybe chat' : 'Conversation')}',
          avatar: ApiService.media(conversation['avatarUrl'] as String?),
          isTrybe: isTrybe,
          otherUserId: conversation['userId'] as String? ??
              conversation['otherUserId'] as String?,
          trybeId: conversation['trybeId'] as String?,
        ),
      ),
    );
  }
}
