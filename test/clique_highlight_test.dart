import 'package:flutter_test/flutter_test.dart';
import 'package:fitrybe/services/clique_highlight.dart';

/// The home screen shows one Clique session: the one being recorded, else the
/// live one this athlete is still in, else the next one coming up.
void main() {
  const me = 'me';

  Map<String, dynamic> session(
    String id,
    String status, {
    String? myStatus = 'JOINED',
    String? startedAt,
    String scheduledAt = '2026-12-18T09:00:00.000Z',
  }) =>
      {
        'id': id,
        'status': status,
        'scheduledAt': scheduledAt,
        'startedAt': ?startedAt,
        'participants': [
          if (myStatus != null) {'userId': me, 'status': myStatus},
          {'userId': 'someone-else', 'status': 'JOINED'},
        ],
      };

  String? pick(List<Map<String, dynamic>> sessions, {String? recording}) =>
      CliqueHighlight.pick(sessions, myUserId: me, recordingSessionId: recording)?['id']
          as String?;

  test('nothing to show gives nothing', () {
    expect(pick([]), isNull);
    expect(pick([session('done', 'COMPLETED'), session('off', 'CANCELLED')]), isNull);
  });

  test('a live session comes before an upcoming one', () {
    expect(
      pick([
        session('soon', 'UPCOMING', scheduledAt: '2026-12-18T10:00:00.000Z'),
        session('now', 'LIVE', myStatus: 'ACTIVE', startedAt: '2026-12-18T08:00:00.000Z'),
      ]),
      'now',
    );
  });

  test('of two live sessions, the more recently started', () {
    expect(
      pick([
        session('older', 'LIVE', myStatus: 'ACTIVE', startedAt: '2026-12-18T06:00:00.000Z'),
        session('newer', 'LIVE', myStatus: 'ACTIVE', startedAt: '2026-12-18T08:00:00.000Z'),
      ]),
      'newer',
    );
  });

  test('of two upcoming sessions, the soonest', () {
    expect(
      pick([
        session('next-week', 'UPCOMING', scheduledAt: '2026-12-25T09:00:00.000Z'),
        session('tomorrow', 'UPCOMING', scheduledAt: '2026-12-19T09:00:00.000Z'),
      ]),
      'tomorrow',
    );
  });

  test('a session this athlete has already finished is skipped', () {
    expect(
      pick([
        session('finished', 'LIVE', myStatus: 'COMPLETED', startedAt: '2026-12-18T08:00:00.000Z'),
        session('later', 'UPCOMING', scheduledAt: '2026-12-19T09:00:00.000Z'),
      ]),
      'later',
    );
  });

  test('something joined comes before a mere invitation', () {
    expect(
      pick([
        session('invite', 'UPCOMING', myStatus: 'INVITED', scheduledAt: '2026-12-18T10:00:00.000Z'),
        session('joined', 'UPCOMING', scheduledAt: '2026-12-18T12:00:00.000Z'),
      ]),
      'joined',
    );
  });

  test('an invitation still shows when it is all there is', () {
    expect(pick([session('invite', 'UPCOMING', myStatus: 'INVITED')]), 'invite');
  });

  test('the session being recorded always wins', () {
    expect(
      pick(
        [
          session('other', 'LIVE', myStatus: 'ACTIVE', startedAt: '2026-12-18T09:00:00.000Z'),
          session('mine', 'LIVE', myStatus: 'ACTIVE', startedAt: '2026-12-18T07:00:00.000Z'),
        ],
        recording: 'mine',
      ),
      'mine',
    );
  });

  test('the host, who may have no row of their own, still sees their session', () {
    expect(pick([session('hosted', 'UPCOMING', myStatus: null)]), 'hosted');
  });
}
