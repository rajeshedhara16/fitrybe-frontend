/// Chooses the one Clique session the home screen shows.
///
/// The card used to show the first two LIVE or UPCOMING sessions in whatever
/// order the server listed them, which put a lobby from last week next to the
/// run happening now. It now shows a single session, chosen in this order:
///
/// 1. The one this phone is recording, whatever else is going on.
/// 2. A live one this athlete is still running in, the most recently started.
/// 3. The next one coming up, the soonest scheduled.
///
/// Sessions this athlete has finished, left, or that are over are never shown:
/// there is nothing left to join. Invitations not yet answered count, after
/// anything the athlete has already joined, so an invite to something about to
/// start still gets seen.
class CliqueHighlight {
  CliqueHighlight._();

  static Map<String, dynamic>? pick(
    List<Map<String, dynamic>> sessions, {
    required String? myUserId,
    String? recordingSessionId,
  }) {
    if (recordingSessionId != null) {
      for (final s in sessions) {
        if ('${s['id']}' == recordingSessionId) return s;
      }
    }

    final candidates = sessions.where((s) {
      final status = _status(s);
      if (status != 'LIVE' && status != 'UPCOMING') return false;
      final mine = _myStatus(s, myUserId);
      return mine != 'COMPLETED' && mine != 'LEFT';
    }).toList();
    if (candidates.isEmpty) return null;

    candidates.sort((a, b) {
      // Live before upcoming.
      final byStatus = _rank(_status(a)).compareTo(_rank(_status(b)));
      if (byStatus != 0) return byStatus;
      // Joined before merely invited.
      final byInvite =
          _invitedOnly(a, myUserId).compareTo(_invitedOnly(b, myUserId));
      if (byInvite != 0) return byInvite;
      if (_status(a) == 'LIVE') {
        // The most recently started live session first.
        return _time(b, 'startedAt').compareTo(_time(a, 'startedAt'));
      }
      // The soonest upcoming session first.
      return _time(a, 'scheduledAt').compareTo(_time(b, 'scheduledAt'));
    });
    return candidates.first;
  }

  static String _status(Map<String, dynamic> s) =>
      '${s['status'] ?? ''}'.toUpperCase();

  static int _rank(String status) => status == 'LIVE' ? 0 : 1;

  /// This athlete's own status in the session: INVITED, JOINED, ACTIVE,
  /// COMPLETED or LEFT. The host may have no participant row of their own.
  static String? _myStatus(Map<String, dynamic> s, String? myUserId) {
    if (myUserId == null) return null;
    final participants = s['participants'];
    if (participants is! List) return null;
    for (final p in participants) {
      if (p is Map && '${p['userId']}' == myUserId) {
        return '${p['status'] ?? ''}'.toUpperCase();
      }
    }
    return null;
  }

  static int _invitedOnly(Map<String, dynamic> s, String? myUserId) =>
      _myStatus(s, myUserId) == 'INVITED' ? 1 : 0;

  static DateTime _time(Map<String, dynamic> s, String key) =>
      DateTime.tryParse('${s[key] ?? s['scheduledAt'] ?? ''}') ??
      DateTime.fromMillisecondsSinceEpoch(0);
}
