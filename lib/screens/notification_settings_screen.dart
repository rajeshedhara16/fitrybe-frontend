import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/api_service.dart';
import '../services/push_service.dart';

/// What Fitrybe is allowed to interrupt you for.
///
/// These switches govern push only — the notifications tab is a list you choose
/// to open, and it keeps filling up whatever is set here. That distinction is
/// said out loud on the screen, because a settings page called "Notifications"
/// that silently also emptied the notifications tab would be a nasty surprise.
///
/// Changes save one switch at a time, optimistically, and put themselves back
/// if the server refuses.
class NotificationSettingsScreen extends StatefulWidget {
  const NotificationSettingsScreen({super.key});

  @override
  State<NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState extends State<NotificationSettingsScreen> {
  static const Color _bg = Colors.black;
  static const Color _cardBg = Color(0xFF1F1F22);
  static const Color _accent = Color(0xFFFF5722);

  /// How each switch is described, keyed by the server's field name.
  ///
  /// The order and the set of switches come from [PushService.categoryKeys],
  /// which is the contract with the server; this only supplies the words. A
  /// switch added there without copy here fails the lookup below immediately
  /// rather than quietly going missing from the screen.
  static const Map<String, _Category> _copy = {
    'invites': _Category(
      icon: Icons.group_add_outlined,
      title: 'Invitations',
      on: 'Told when someone invites you to a Trybe or a Clique activity.',
      off: 'Invitations wait in your notifications instead.',
    ),
    'messages': _Category(
      icon: Icons.chat_bubble_outline_rounded,
      title: 'Messages',
      on: 'Told when someone messages you.',
      off: 'Messages arrive silently; the chat list still shows them.',
    ),
    'trybeEvents': _Category(
      icon: Icons.event_outlined,
      title: 'Trybe events',
      on: 'Told when a Trybe you belong to schedules something.',
      off: 'New events only show up on the Trybe itself.',
    ),
    'challenges': _Category(
      icon: Icons.emoji_events_outlined,
      title: 'Challenges',
      on: 'Told when a Trybe you belong to starts one, and when you complete one.',
      off: 'Challenges wait on the Clique tab instead.',
    ),
    'comments': _Category(
      icon: Icons.mode_comment_outlined,
      title: 'Comments and replies',
      on: 'Told when someone comments on your post or replies to you.',
      off: 'Comments arrive silently.',
    ),
    'likes': _Category(
      icon: Icons.favorite_border_rounded,
      title: 'Kudos',
      on: 'Told when someone likes your post or a comment.',
      off: 'Kudos arrive silently.',
    ),
    'follows': _Category(
      icon: Icons.person_add_alt_outlined,
      title: 'New followers',
      on: 'Told when someone follows you.',
      off: 'New followers arrive silently.',
    ),
  };

  /// The switches to draw: the server's list, in its order, with this
  /// screen's words attached.
  static List<({String key, _Category copy})> get _categories => [
        for (final key in PushService.categoryKeys)
          (key: key, copy: _copy[key]!),
      ];

  Map<String, bool> _switches = {};
  bool _isLoading = true;
  bool _loadFailed = false;

  /// False when the server has no Firebase credentials, which is worth saying
  /// plainly rather than leaving someone to wonder why their phone is quiet.
  bool _pushConfigured = true;

  /// The switch currently being saved, so only that row shows as busy.
  String? _saving;

  @override
  void initState() {
    super.initState();
    _load();
    // Permission is usually granted while this screen sits in the background
    // and the phone's settings are in front. PushService notices on resume;
    // these are how the banner hears about it and takes itself away.
    PushService().unavailableReason.addListener(_onPushStateChanged);
    PushService().isRegistered.addListener(_onPushStateChanged);
  }

  @override
  void dispose() {
    PushService().unavailableReason.removeListener(_onPushStateChanged);
    PushService().isRegistered.removeListener(_onPushStateChanged);
    super.dispose();
  }

  void _onPushStateChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    try {
      final payload = await ApiService.getNotificationPreferences();
      if (!mounted) return;
      final preferences = payload['preferences'];
      setState(() {
        _switches = preferences is Map
            ? {
                for (final entry in preferences.entries)
                  '${entry.key}': entry.value != false,
              }
            : {};
        _pushConfigured = payload['pushConfigured'] != false;
        _isLoading = false;
        _loadFailed = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadFailed = true;
      });
    }
  }

  bool _value(String key) => _switches[key] ?? true;

  /// Whether push can reach this phone at all. A switch is honest about doing
  /// nothing when it cannot.
  bool get _pushReaches => _pushConfigured && PushService().isAvailable;

  Future<void> _set(String key, bool value) async {
    HapticFeedback.selectionClick();
    final previous = _value(key);
    setState(() {
      _switches[key] = value;
      _saving = key;
    });

    try {
      final payload = await ApiService.updateNotificationPreferences({key: value});
      if (!mounted) return;
      final preferences = payload['preferences'];
      setState(() {
        // The server's answer wins, so a switch never shows a state it is not
        // actually in.
        if (preferences is Map) {
          for (final entry in preferences.entries) {
            _switches['${entry.key}'] = entry.value != false;
          }
        }
        _saving = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _switches[key] = previous;
        _saving = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: _cardBg,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          content: Text(
            'Could not save that. Your setting has not changed.',
            style: GoogleFonts.hankenGrotesk(color: Colors.white70),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(
          'Notifications',
          style: GoogleFonts.anybody(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SafeArea(child: _body()),
    );
  }

  Widget _body() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator(color: _accent));
    }

    if (_loadFailed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_rounded, color: Colors.white24, size: 44),
              const SizedBox(height: 16),
              Text(
                'We could not load your notification settings.',
                textAlign: TextAlign.center,
                style: GoogleFonts.hankenGrotesk(
                  color: Colors.white70,
                  fontSize: 14.5,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 20),
              TextButton(
                onPressed: () {
                  setState(() {
                    _isLoading = true;
                    _loadFailed = false;
                  });
                  _load();
                },
                child: Text(
                  'Try again',
                  style: GoogleFonts.hankenGrotesk(
                    color: _accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final masterOn = _value(PushService.masterKey);

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!_pushReaches) ...[
            _warning(),
            const SizedBox(height: 20),
          ],

          _sectionHeader('PUSH NOTIFICATIONS'),
          const SizedBox(height: 10),
          _card(
            child: _toggle(
              key: PushService.masterKey,
              category: const _Category(
                icon: Icons.notifications_active_outlined,
                title: 'Allow push notifications',
                on: 'Your phone can light up for the things you pick below.',
                off: 'Nothing reaches your phone. Everything still arrives in the app.',
              ),
              enabled: true,
            ),
          ),
          const SizedBox(height: 8),
          _note(
            'This only decides what reaches your phone. Your notifications tab '
            'keeps everything either way.',
          ),

          const SizedBox(height: 24),
          _sectionHeader('WHAT TO BE TOLD ABOUT'),
          const SizedBox(height: 10),
          Opacity(
            // Dimmed rather than hidden, so it is clear the choices are still
            // there and waiting behind the master switch.
            opacity: masterOn ? 1 : 0.4,
            child: _card(
              child: Column(
                children: [
                  for (var i = 0; i < _categories.length; i++) ...[
                    if (i > 0) _divider(),
                    _toggle(
                      key: _categories[i].key,
                      category: _categories[i].copy,
                      enabled: masterOn,
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (!masterOn) ...[
            const SizedBox(height: 8),
            _note('Turn push notifications back on to change these.'),
          ],
        ],
      ),
    );
  }

  /// Says why the switches below will not do anything yet.
  Widget _warning() {
    final reason = PushService().unavailableReason.value;
    final String message;
    if (!_pushConfigured) {
      message =
          'Push notifications are not switched on for Fitrybe yet, so nothing '
          'will reach your phone for now. Everything still arrives in the app.';
    } else if (reason != null) {
      message = '$reason You can change that in your phone\'s settings for '
          'Fitrybe, under Notifications.';
    } else {
      message =
          'This phone is not registered for notifications yet. Reopening '
          'Fitrybe usually sorts it out.';
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _accent.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _accent.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline_rounded, color: _accent, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  message,
                  style: GoogleFonts.hankenGrotesk(
                    color: Colors.white70,
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
                // Only the phone's own permission is something we can offer to
                // fix from here. The other two cases are a server without
                // credentials and a registration that has not landed yet,
                // neither of which a button on this screen can do anything
                // about, so none is offered.
                if (_pushConfigured && reason != null) ...[
                  const SizedBox(height: 12),
                  GestureDetector(
                    onTap: _turnOnNotifications,
                    child: Text(
                      'Turn on notifications',
                      style: GoogleFonts.hankenGrotesk(
                        color: _accent,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        height: 1.2,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Asks again if the phone will still show the prompt, and sends them to
  /// their settings if it will not — which on Android is the usual case once
  /// the prompt has been refused.
  Future<void> _turnOnNotifications() async {
    HapticFeedback.selectionClick();
    final granted = await PushService().requestPermissionAgain();
    if (!mounted) return;
    if (granted) {
      setState(() {});
      return;
    }
    await PushService().openPhoneSettings();
  }

  Widget _toggle({
    required String key,
    required _Category category,
    required bool enabled,
  }) {
    final value = _value(key);
    final busy = _saving == key;

    return InkWell(
      onTap: enabled && _saving == null ? () => _set(key, !value) : null,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: value
                    ? _accent.withValues(alpha: 0.15)
                    : Colors.white.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                category.icon,
                color: value ? _accent : Colors.white70,
                size: 20,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    category.title,
                    style: GoogleFonts.hankenGrotesk(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    value ? category.on : category.off,
                    style: GoogleFonts.hankenGrotesk(
                      color: Colors.white38,
                      fontSize: 12.5,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            if (busy)
              const SizedBox(
                width: 28,
                height: 28,
                child: Center(
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: _accent),
                  ),
                ),
              )
            else
              _switch(
                value: value,
                onChanged: enabled && _saving == null ? (v) => _set(key, v) : null,
              ),
          ],
        ),
      ),
    );
  }

  Widget _switch({required bool value, required ValueChanged<bool>? onChanged}) {
    return GestureDetector(
      onTap: onChanged != null
          ? () {
              HapticFeedback.selectionClick();
              onChanged(!value);
            }
          : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeInOut,
        width: 48,
        height: 28,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          color: value ? _accent : const Color(0xFF2C2C32),
          border: Border.all(
            color: value
                ? _accent.withValues(alpha: 0.8)
                : Colors.white.withValues(alpha: 0.12),
            width: 1,
          ),
          boxShadow: value
              ? [
                  BoxShadow(
                    color: _accent.withValues(alpha: 0.35),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeInOut,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 4,
                  offset: const Offset(0, 1.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static Widget _divider() => Divider(
        height: 1,
        thickness: 1,
        color: Colors.white.withValues(alpha: 0.05),
        indent: 16,
        endIndent: 16,
      );

  static Widget _note(String text) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(
          text,
          style: GoogleFonts.hankenGrotesk(
            color: Colors.white24,
            fontSize: 12,
            height: 1.35,
          ),
        ),
      );

  static Widget _sectionHeader(String title) => Text(
        title,
        style: GoogleFonts.hankenGrotesk(
          color: Colors.white38,
          fontSize: 11.5,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.0,
        ),
      );

  static Widget _card({required Widget child}) => Container(
        decoration: BoxDecoration(
          color: _cardBg,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
        ),
        child: child,
      );
}

/// How one switch is described. What the server calls it is the key it is
/// stored under, in [_copy].
class _Category {
  const _Category({
    required this.icon,
    required this.title,
    required this.on,
    required this.off,
  });

  final IconData icon;
  final String title;

  /// What it means when it is on, and when it is off. Written as two sentences
  /// rather than one with a "currently" in it, so a glance reads as a
  /// statement of fact about this phone.
  final String on;
  final String off;
}
