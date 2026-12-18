import 'package:flutter_test/flutter_test.dart';
import 'package:fitrybe/services/notification_actions.dart';

/// The parts of a notification button press that are decided before anything
/// is sent: a press with nothing to act on must do nothing at all, rather than
/// send an empty reply or act on the wrong kind of notification.
void main() {
  test('a reply with nothing typed sends nothing', () async {
    final outcome = await NotificationActions.perform(
      NotificationActions.reply,
      {'type': 'MESSAGE', 'entityId': 'conversation-1'},
      input: '   ',
    );
    expect(outcome.ok, isFalse);
    expect(outcome.message, isNull, reason: 'nothing happened, so nothing to say');
  });

  test('a button on the wrong kind of notification does nothing', () async {
    final outcome = await NotificationActions.perform(
      NotificationActions.followBack,
      {'type': 'LIKE', 'entityId': 'post-1', 'actorId': 'someone'},
    );
    expect(outcome.ok, isFalse);
    expect(outcome.message, isNull);
  });

  test('an invitation with nothing to point at does nothing', () async {
    final outcome = await NotificationActions.perform(
      NotificationActions.accept,
      {'type': 'CLIQUE_INVITE'},
    );
    expect(outcome.ok, isFalse);
    expect(outcome.message, isNull);
  });

  test('a comment reply needs the comment it answers', () async {
    final outcome = await NotificationActions.perform(
      NotificationActions.reply,
      {'type': 'COMMENT', 'entityId': 'post-1'},
      input: 'Thanks!',
    );
    expect(outcome.ok, isFalse);
    expect(outcome.message, isNull);
  });

  test('likes and Trybe events have no buttons', () {
    expect(NotificationActions.categoryByType.containsKey('LIKE'), isFalse);
    expect(NotificationActions.categoryByType.containsKey('TRYBE_EVENT'), isFalse);
    expect(NotificationActions.androidActions(null), isEmpty);
  });

  test('invitations offer Accept and Decline, in that order', () {
    for (final category in [NotificationActions.cliqueInvite, NotificationActions.trybeInvite]) {
      expect(
        NotificationActions.androidActions(category).map((a) => a.title),
        ['Accept', 'Decline'],
      );
    }
  });

  test('replies are typed into the notification on Android', () {
    for (final category in [NotificationActions.message, NotificationActions.comment]) {
      final reply = NotificationActions.androidActions(category)
          .firstWhere((a) => a.id == NotificationActions.reply);
      expect(reply.inputs, isNotEmpty);
    }
  });
}
