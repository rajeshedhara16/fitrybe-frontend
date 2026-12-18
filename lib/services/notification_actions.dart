import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'api_service.dart';

/// What came of pressing a notification button.
typedef ActionOutcome = ({bool ok, String? message});

/// The buttons on Fitrybe's notifications, and what pressing each one does.
///
/// The server tags a push with a category ([cliqueInvite], [message] and so
/// on) and the category decides the buttons. Which buttons a category has is
/// decided here, on the phone, because both platforms want them registered or
/// built locally: iOS draws a push itself, using categories the app registered
/// at launch; Android cannot put buttons on a push it draws itself, so those
/// arrive as data and the app draws them, buttons included.
///
/// [perform] is the one place a press is carried out. It is called from the
/// app when it is open, and from a background isolate on Android when a button
/// that does not need the app — Decline, Mark as read, an inline reply — is
/// pressed with the app closed. So it uses nothing but the API.
class NotificationActions {
  NotificationActions._();

  // ── Categories ──────────────────────────────────────────────────────────
  // Must match ACTION_CATEGORIES in the backend's push service, which
  // test/push_contract_test.dart checks.

  static const String cliqueInvite = 'clique_invite';
  static const String trybeInvite = 'trybe_invite';
  static const String message = 'message';
  static const String follow = 'follow';
  static const String comment = 'comment';

  /// The category the server uses for each kind of notification.
  static const Map<String, String> categoryByType = {
    'CLIQUE_INVITE': cliqueInvite,
    'TRYBE_INVITE': trybeInvite,
    'MESSAGE': message,
    'FOLLOW': follow,
    'COMMENT': comment,
  };

  // ── Buttons ─────────────────────────────────────────────────────────────

  static const String accept = 'accept';
  static const String decline = 'decline';
  static const String reply = 'reply';
  static const String markRead = 'mark_read';
  static const String followBack = 'follow_back';
  static const String like = 'like';

  static const Set<String> all = {accept, decline, reply, markRead, followBack, like};

  /// Android's buttons for a category.
  ///
  /// Accept opens the app, because accepting puts you in a lobby or a Trybe
  /// you will want to see. The rest are done without opening it: that is the
  /// point of a button on a notification. Reply takes its text inline.
  static List<AndroidNotificationAction> androidActions(String? category) {
    switch (category) {
      case cliqueInvite:
      case trybeInvite:
        return const [
          AndroidNotificationAction(accept, 'Accept', showsUserInterface: true),
          AndroidNotificationAction(decline, 'Decline'),
        ];
      case message:
        return const [
          AndroidNotificationAction(
            reply,
            'Reply',
            inputs: [AndroidNotificationActionInput(label: 'Message')],
            semanticAction: SemanticAction.reply,
          ),
          AndroidNotificationAction(
            markRead,
            'Mark as read',
            semanticAction: SemanticAction.markAsRead,
          ),
        ];
      case follow:
        return const [AndroidNotificationAction(followBack, 'Follow back')];
      case comment:
        return const [
          AndroidNotificationAction(
            reply,
            'Reply',
            inputs: [AndroidNotificationActionInput(label: 'Reply')],
            semanticAction: SemanticAction.reply,
          ),
          AndroidNotificationAction(like, 'Like'),
        ];
      default:
        return const [];
    }
  }

  /// iOS's categories, registered when the app starts.
  ///
  /// Every button opens the app. Firebase only tells the app which button was
  /// pressed by opening it, and a typed reply does not reach the app at all
  /// for a push iOS drew itself — so on iOS, Reply opens the conversation or
  /// the comment, ready to answer.
  static List<DarwinNotificationCategory> darwinCategories() {
    const open = {DarwinNotificationActionOption.foreground};
    const openDestructive = {
      DarwinNotificationActionOption.foreground,
      DarwinNotificationActionOption.destructive,
    };
    DarwinNotificationAction button(String id, String title,
            [Set<DarwinNotificationActionOption> options = open]) =>
        DarwinNotificationAction.plain(id, title, options: options);

    final invite = [button(accept, 'Accept'), button(decline, 'Decline', openDestructive)];
    return [
      DarwinNotificationCategory(cliqueInvite, actions: invite),
      DarwinNotificationCategory(trybeInvite, actions: invite),
      DarwinNotificationCategory(message,
          actions: [button(reply, 'Reply'), button(markRead, 'Mark as read')]),
      DarwinNotificationCategory(follow, actions: [button(followBack, 'Follow back')]),
      DarwinNotificationCategory(comment,
          actions: [button(reply, 'Reply'), button(like, 'Like')]),
    ];
  }

  // ── Pressing one ────────────────────────────────────────────────────────

  static String? _str(Map<String, dynamic> data, String key) {
    final value = data[key];
    if (value == null) return null;
    final text = '$value'.trim();
    return text.isEmpty || text == 'null' ? null : text;
  }

  /// Carries out a button press against the API.
  ///
  /// Returns whether it worked and, when there is something worth saying, a
  /// short line to show the athlete. Never throws: a button that fails says so
  /// rather than taking down whatever pressed it, which may be a background
  /// isolate nobody is watching.
  ///
  /// A Reply with no text is not handled here; there is nothing to send, and
  /// the caller opens the conversation or comment instead.
  static Future<ActionOutcome> perform(
    String actionId,
    Map<String, dynamic> data, {
    String? input,
  }) async {
    final type = (_str(data, 'type') ?? '').toUpperCase();
    final entityId = _str(data, 'entityId');
    final notificationId = _str(data, 'notificationId');
    final text = input?.trim() ?? '';

    // Acting on a notification means having seen it.
    Future<void> markSeen() async {
      if (notificationId == null) return;
      try {
        await ApiService.markNotificationRead(notificationId);
      } catch (_) {}
    }

    try {
      switch ((type, actionId)) {
        case ('CLIQUE_INVITE', accept):
          if (entityId == null) break;
          await ApiService.joinClique(entityId);
          await markSeen();
          return (ok: true, message: null);

        case ('CLIQUE_INVITE', decline):
          if (entityId == null) break;
          final left = await ApiService.leaveClique(entityId);
          if (!left) return (ok: false, message: _failure(decline));
          await markSeen();
          return (ok: true, message: 'Invitation declined.');

        case ('TRYBE_INVITE', accept):
          if (entityId == null) break;
          await ApiService.joinTrybe(entityId);
          await markSeen();
          return (ok: true, message: null);

        case ('TRYBE_INVITE', decline):
          // The same as Ignore in the notifications list: the invite is the
          // notification, so it is removed rather than marked read.
          if (notificationId != null) await ApiService.deleteNotification(notificationId);
          return (ok: true, message: 'Invitation declined.');

        case ('MESSAGE', reply):
          if (entityId == null || text.isEmpty) break;
          final sent = await ApiService.sendMessage(entityId, text);
          if (sent == null) return (ok: false, message: 'Your reply could not be sent.');
          return (ok: true, message: 'Reply sent.');

        case ('MESSAGE', markRead):
          if (entityId == null) break;
          await ApiService.markConversationRead(entityId);
          return (ok: true, message: null);

        case ('FOLLOW', followBack):
          final actorId = _str(data, 'actorId');
          if (actorId == null) break;
          final followed = await ApiService.setFollowing(actorId, true);
          await markSeen();
          if (!followed) return (ok: false, message: 'Could not follow them back.');
          return (ok: true, message: 'Followed back.');

        case ('COMMENT', reply):
          final commentId = _str(data, 'commentId');
          if (entityId == null || commentId == null || text.isEmpty) break;
          final posted = await ApiService.addComment(entityId, text, parentId: commentId);
          await markSeen();
          if (posted == null) return (ok: false, message: 'Your reply could not be posted.');
          return (ok: true, message: 'Reply posted.');

        case ('COMMENT', like):
          final commentId = _str(data, 'commentId');
          if (entityId == null || commentId == null) break;
          final liked = await ApiService.setCommentLiked(entityId, commentId, true);
          await markSeen();
          if (liked == null) return (ok: false, message: 'Could not like that comment.');
          return (ok: true, message: 'Comment liked.');
      }
    } on ApiException catch (e) {
      return (ok: false, message: e.message);
    } catch (e) {
      debugPrint('NotificationActions: $actionId on $type failed: $e');
      return (ok: false, message: _failure(actionId));
    }

    // A button that does not belong on this kind of notification, or one
    // missing what it needs. Nothing to do.
    return (ok: false, message: null);
  }

  static String _failure(String actionId) => switch (actionId) {
        accept => 'Could not accept the invitation. Check your connection.',
        decline => 'Could not decline the invitation. Check your connection.',
        reply => 'Your reply could not be sent. Check your connection.',
        followBack => 'Could not follow them back. Check your connection.',
        like => 'Could not like that comment. Check your connection.',
        _ => 'That did not work. Check your connection.',
      };
}
