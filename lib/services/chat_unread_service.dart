import 'package:flutter/foundation.dart';
import 'api_service.dart';
import 'socket_service.dart';

/// Owns the number on the messages icon: how many conversations have
/// something this athlete has not read.
///
/// The server sends `chat:unread_changed` whenever that may have moved — a
/// message arriving in any of their chats, or a thread being read on another
/// phone — and this re-reads the count rather than trying to keep a tally,
/// so it cannot drift. The same refresh is called after leaving a chat and
/// when a message push arrives, which covers a socket that happens to be down.
class ChatUnreadService {
  static final ChatUnreadService _instance = ChatUnreadService._internal();
  factory ChatUnreadService() => _instance;
  ChatUnreadService._internal();

  final ValueNotifier<int> unreadConversations = ValueNotifier<int>(0);

  bool _listening = false;
  Future<void>? _inFlight;

  /// Starts listening and loads the current count. Safe to call again.
  Future<void> start() async {
    if (!_listening) {
      _listening = true;
      SocketService().connect();
      SocketService().on('chat:unread_changed', _onChanged);
    }
    await refresh();
  }

  void _onChanged(dynamic _) => refresh();

  /// Re-reads the count. Several signals at once share one request.
  Future<void> refresh() {
    return _inFlight ??= _load().whenComplete(() => _inFlight = null);
  }

  Future<void> _load() async {
    final count = await ApiService.getUnreadConversationCount();
    if (count != null) unreadConversations.value = count;
  }

  /// Clears the badge for an account that has signed out.
  void reset() {
    if (_listening) SocketService().off('chat:unread_changed', _onChanged);
    _listening = false;
    unreadConversations.value = 0;
  }
}
