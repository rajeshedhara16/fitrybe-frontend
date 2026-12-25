import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:ui' show Color, DartPluginRegistrant;

import 'package:app_settings/app_settings.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'api_client.dart';
import 'api_service.dart';
import 'chat_unread_service.dart';
import 'notification_actions.dart';
import 'notification_router.dart';
import 'notification_service.dart';

/// Handles a push that arrives while Fitrybe is in the background or closed.
///
/// Must be a top-level function marked as an entry point: it runs in its own
/// isolate, started by the platform, where none of the app's state exists.
///
/// Most pushes carry a notification payload, which Android and iOS put on the
/// screen themselves. The exception is a push with buttons on Android: Android
/// cannot add buttons to a notification it draws from a push, so the server
/// sends those as data only, and they are drawn here.
@pragma('vm:entry-point')
Future<void> _onBackgroundMessage(RemoteMessage message) async {
  if (defaultTargetPlatform != TargetPlatform.android) return;
  final data = Map<String, dynamic>.from(message.data);
  if ('${data['category'] ?? ''}'.isEmpty) return;
  try {
    DartPluginRegistrant.ensureInitialized();
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(
      settings: PushService.initializationSettings,
      onDidReceiveBackgroundNotificationResponse: notificationActionInBackground,
    );
    await plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(PushService.channel);
    await drawPush(
      plugin,
      title: data['title'] as String?,
      body: data['body'] as String?,
      data: data,
      collapseKey: message.collapseKey,
    );
  } catch (e) {
    debugPrint('PushService: could not draw a background push: $e');
  }
}

/// A notification button pressed on Android without opening the app —
/// Decline, Mark as read, Follow back, Like, or a reply typed into the
/// notification itself.
///
/// Runs in a background isolate the notifications plugin starts, so it signs
/// in from the stored tokens and does nothing but call the API. If that fails,
/// it says so in a notification of its own, because a reply that silently
/// went nowhere is worse than one that never offered to send.
@pragma('vm:entry-point')
Future<void> notificationActionInBackground(NotificationResponse response) async {
  final actionId = response.actionId;
  if (actionId == null || !NotificationActions.all.contains(actionId)) return;
  final data = _decodePayload(response.payload);
  if (data == null) return;

  try {
    DartPluginRegistrant.ensureInitialized();
    await ApiClient().init();
    if (!ApiClient().isAuthenticated) return;

    final outcome = await NotificationActions.perform(actionId, data, input: response.input);
    if (outcome.ok || outcome.message == null) return;

    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(settings: PushService.initializationSettings);
    await drawPush(
      plugin,
      title: 'Fitrybe',
      body: outcome.message,
      // Tapping it opens what the failed button was about.
      data: {...data, 'category': ''},
    );
  } catch (e) {
    debugPrint('PushService: background action $actionId failed: $e');
  }
}

Map<String, dynamic>? _decodePayload(String? payload) {
  if (payload == null || payload.isEmpty) return null;
  try {
    final decoded = jsonDecode(payload);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  } catch (_) {
    return null;
  }
}

/// A notification id that is the same in every isolate for the same input,
/// so a chat's notifications replace one another wherever they were drawn.
/// `String.hashCode` is not promised to be stable, so this is FNV-1a.
int _stableId(String key) {
  var hash = 0x811c9dc5;
  for (final unit in key.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0x7fffffff;
  }
  return hash % 100000;
}

/// Puts one notification on screen, with the buttons its category has.
///
/// Shared by the app and the background isolate, so a notification looks and
/// behaves the same whether it arrived with Fitrybe open or closed.
Future<void> drawPush(
  FlutterLocalNotificationsPlugin plugin, {
  String? title,
  String? body,
  required Map<String, dynamic> data,
  String? collapseKey,
  int? id,
}) async {
  if (body == null || body.isEmpty) return;
  final category = '${data['category'] ?? ''}';
  // A collapsing notification keeps one id, so a busy chat replaces its own
  // banner instead of stacking thirty of them up.
  final key = collapseKey != null && collapseKey.isNotEmpty
      ? collapseKey
      : '${data['notificationId'] ?? ''}';
  final notificationId = id ??
      (key.isNotEmpty
          ? _stableId(key)
          : 100000 + DateTime.now().millisecondsSinceEpoch % 100000);

  await plugin.show(
    id: notificationId,
    title: title,
    body: body,
    payload: jsonEncode(data),
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        PushService.channelId,
        PushService.channel.name,
        channelDescription: PushService.channel.description,
        importance: Importance.high,
        priority: Priority.high,
        icon: 'ic_notification',
        color: const Color(0xFFFF5722),
        tag: collapseKey,
        actions: NotificationActions.androidActions(category),
      ),
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
        threadIdentifier: collapseKey,
        categoryIdentifier: category.isEmpty ? null : category,
      ),
    ),
  );
}

/// Push notifications: registering this phone, and what happens when one
/// arrives or is tapped.
///
/// Everything here degrades to nothing when Firebase is not configured — no
/// `google-services.json` on Android, no `GoogleService-Info.plist` on iOS.
/// That is the state a fresh checkout is in, so initialising has to fail
/// quietly rather than take the app down on launch. The rest of the app
/// behaves exactly as it did before push existed: notifications still arrive
/// over the socket and still fill the notifications tab.
class PushService {
  static final PushService _instance = PushService._internal();
  factory PushService() => _instance;
  PushService._internal();

  /// Must match ANDROID_CHANNEL_ID in the backend's push service. Android 8
  /// and up silently discards a notification naming a channel the app never
  /// created, so these two strings being equal is load-bearing.
  static const String channelId = 'fitrybe_default';

  /// The master switch, which silences every push when off.
  static const String masterKey = 'pushEnabled';

  /// The preference switches the server understands, in the order the settings
  /// screen shows them.
  ///
  /// Named here rather than in that screen because these are the server's
  /// field names, not labels: they go out in the body of a PATCH. Must match
  /// DEFAULT_PREFERENCES in the backend's push service, which
  /// test/push_contract_test.dart checks.
  static const List<String> categoryKeys = [
    'invites',
    'messages',
    'trybeEvents',
    'challenges',
    'comments',
    'likes',
    'follows',
  ];

  /// Which switch governs each kind of notification. A type mapped to null
  /// cannot be silenced on its own — account and security messages are not
  /// promotional — though the master switch still covers it.
  ///
  /// The app does not act on this; the server decides what to send. It is
  /// here so the settings screen's switches can be checked against the types
  /// that actually exist, and so a type added on one side without the other
  /// fails a test rather than going quietly unsendable.
  static const Map<String, String?> categoryByType = {
    'LIKE': 'likes',
    'COMMENT': 'comments',
    'FOLLOW': 'follows',
    'TRYBE_INVITE': 'invites',
    'CLIQUE_INVITE': 'invites',
    'MESSAGE': 'messages',
    'TRYBE_EVENT': 'trybeEvents',
    'CHALLENGE': 'challenges',
    'SYSTEM': null,
  };

  static const AndroidNotificationChannel channel = AndroidNotificationChannel(
    channelId,
    'Fitrybe',
    description: 'Invitations, messages, kudos and comments.',
    importance: Importance.high,
  );

  /// How the notifications plugin is set up, the same in the app and in a
  /// background isolate. On iOS this is also where the button categories are
  /// registered, which has to happen before a push using them arrives.
  static InitializationSettings get initializationSettings => InitializationSettings(
        android: const AndroidInitializationSettings('ic_notification'),
        iOS: DarwinInitializationSettings(
          // Permission is asked for through FirebaseMessaging instead, so
          // the athlete sees one prompt rather than two.
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
          notificationCategories: NotificationActions.darwinCategories(),
        ),
      );

  final FlutterLocalNotificationsPlugin _local = FlutterLocalNotificationsPlugin();

  /// Whether this phone is currently registered to receive push. Drives the
  /// explanatory line on the notification settings screen.
  final ValueNotifier<bool> isRegistered = ValueNotifier<bool>(false);

  /// Why push is not working, in words fit to show a person. Null when it is.
  final ValueNotifier<String?> unavailableReason = ValueNotifier<String?>(null);

  bool _started = false;

  /// True between signing in and signing out. The lifecycle listener outlives
  /// a session, and without this it would re-register the phone for an
  /// account that has just signed out.
  bool _active = false;

  /// This installation's Firebase Installation ID — the address a push is sent
  /// to. Remembered so signing out can tell the server to forget it.
  String? _fid;

  /// A notification that should not be shown because the athlete is already
  /// looking at what it is about — the conversation that a message belongs to,
  /// for instance. Set by the screen that is open.
  String? _suppressed;

  /// Starts push for the signed-in athlete: permission, token, listeners.
  ///
  /// Safe to call more than once — the second call only refreshes the token,
  /// which is what makes calling it on every launch correct.
  Future<void> start() async {
    if (!await _ensureFirebase()) return;
    _active = true;

    if (!_started) {
      _started = true;
      await _initialiseDisplay();

      FirebaseMessaging.onBackgroundMessage(_onBackgroundMessage);
      FirebaseMessaging.onMessage.listen(_onForegroundMessage);
      FirebaseMessaging.onMessageOpenedApp.listen(_onOpenedFromPush);

      // The notification that launched the app, if it was launched by one.
      // Read before anything else can consume it.
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) _onOpenedFromPush(initial);

      // Or one the app drew itself — every notification with buttons on
      // Android — which Firebase knows nothing about. Its tap, or the button
      // that opened the app, only arrives this way.
      try {
        final launch = await _local.getNotificationAppLaunchDetails();
        final response = launch?.notificationResponse;
        if ((launch?.didNotificationLaunchApp ?? false) && response != null) {
          _onLocalNotificationTapped(response);
        }
      } catch (e) {
        debugPrint('PushService: could not read launch notification: $e');
      }

      // Subscribed before `register()` is ever called, which the Firebase
      // documentation is explicit about: the id is delivered on this stream
      // and a listener attached afterwards would miss it. The id also changes
      // on reinstall and on restore to a new phone, and each new one has to
      // reach the server or the phone goes quiet without anybody noticing.
      FirebaseMessaging.instance.onRegistered.listen((fid) {
        _fid = fid;
        _register(fid);
      });

      // Permission can be granted outside Fitrybe — from the banner on the
      // notification settings screen, or from the phone's own settings app.
      // Nothing tells us when that happens, so the next time we come forward
      // we look again. Without this, someone who does exactly what the banner
      // asks comes back to a screen still insisting notifications are off.
      // Not stored: the listener registers itself with the widgets binding,
      // which keeps it alive, and this one is meant to last as long as the
      // app does — it has to outlive any single sign-in.
      AppLifecycleListener(onResume: _recheckPermission);
    }

    final granted = await _requestPermission();
    if (!granted) return;

    await _registerInstallation();
  }

  /// Registers this phone if permission has been granted since we last looked.
  ///
  /// Reads the current state rather than asking for it: a request raises a
  /// dialog, and one of those every time the app is reopened would be worse
  /// than the problem it solves.
  Future<void> _recheckPermission() async {
    if (!_active || isRegistered.value || Firebase.apps.isEmpty) return;
    try {
      final settings = await FirebaseMessaging.instance.getNotificationSettings();
      if (!_isGranted(settings.authorizationStatus)) return;
      unavailableReason.value = null;
      await _registerInstallation();
    } catch (e) {
      debugPrint('PushService: could not re-check permission: $e');
    }
  }

  /// Asks for permission again, for a screen offering to turn push on.
  ///
  /// Returns false when the athlete has to do it themselves, which is the
  /// usual answer on Android once the prompt has been refused: the system
  /// stops showing it and only the settings app can change the answer.
  /// [openPhoneSettings] is where that leads.
  Future<bool> requestPermissionAgain() async {
    if (!await _ensureFirebase()) return false;
    final granted = await _requestPermission();
    if (granted) await _registerInstallation();
    return granted;
  }

  /// Opens this app's notification settings on the phone.
  Future<void> openPhoneSettings() async {
    try {
      await AppSettings.openAppSettings(type: AppSettingsType.notification);
    } catch (e) {
      debugPrint('PushService: could not open phone settings: $e');
    }
  }

  static bool _isGranted(AuthorizationStatus status) =>
      status == AuthorizationStatus.authorized ||
      status == AuthorizationStatus.provisional;

  /// Stops this phone receiving the signed-out athlete's notifications.
  ///
  /// Called before the session is torn down, while the token can still be
  /// deleted on the server. Without it, the next person to use this phone
  /// would keep getting the previous one's invitations.
  Future<void> stop() async {
    final fid = _fid;
    _active = false;
    isRegistered.value = false;
    if (fid == null) return;
    _fid = null;
    try {
      await ApiService.unregisterDevice(fid);
    } catch (e) {
      debugPrint('PushService: could not unregister device: $e');
    }
    // Anything already on the lock screen belongs to the account that just
    // signed out.
    try {
      await _local.cancelAll();
    } catch (_) {}
  }

  /// Hides pushes about a thing the athlete is already looking at.
  ///
  /// Pass `'MESSAGE:<conversationId>'` when a chat opens and null when it
  /// closes. Without this, typing back and forth in a chat raises a banner
  /// over the chat for every message in it.
  void suppress(String? key) => _suppressed = key;

  /// Whether push could work at all in this build.
  bool get isAvailable => unavailableReason.value == null && Firebase.apps.isNotEmpty;

  // ── Setting up ────────────────────────────────────────────────────────

  /// True when Firebase is ready. False — with a reason recorded — when this
  /// build has no Firebase configuration, which is not an error worth
  /// interrupting anyone over.
  Future<bool> _ensureFirebase() async {
    if (Firebase.apps.isNotEmpty) return true;
    try {
      await Firebase.initializeApp();
      unavailableReason.value = null;
      return true;
    } catch (e) {
      // The expected failure is a missing google-services.json or
      // GoogleService-Info.plist. Said once, at debug level, and then push
      // simply does not exist for this build.
      unavailableReason.value =
          'Push notifications are not set up in this build of Fitrybe.';
      debugPrint('PushService: Firebase unavailable, push is off ($e)');
      return false;
    }
  }

  /// Prepares the notifications we draw ourselves.
  ///
  /// Both platforms are drawn by us rather than by the system, so that one
  /// notification looks the same wherever it appears and one piece of code
  /// decides whether to show it. On iOS that means telling the system not to
  /// present the push itself, or every foreground notification would arrive
  /// twice.
  Future<void> _initialiseDisplay() async {
    try {
      await _local.initialize(
        settings: initializationSettings,
        onDidReceiveNotificationResponse: _onLocalNotificationTapped,
        onDidReceiveBackgroundNotificationResponse: notificationActionInBackground,
      );

      await _local
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(channel);

      await FirebaseMessaging.instance.setForegroundNotificationPresentationOptions(
        alert: false,
        badge: true,
        sound: false,
      );
    } catch (e) {
      debugPrint('PushService: could not prepare notification display: $e');
    }
  }

  Future<bool> _requestPermission() async {
    try {
      final settings = await FirebaseMessaging.instance.requestPermission();
      final granted = _isGranted(settings.authorizationStatus);
      if (!granted) {
        unavailableReason.value =
            'Notifications are turned off for Fitrybe in your phone settings.';
      } else {
        unavailableReason.value = null;
      }
      return granted;
    } catch (e) {
      debugPrint('PushService: permission request failed: $e');
      return false;
    }
  }

  /// Asks Firebase to register this installation.
  ///
  /// The installation id does not come back from this call — it arrives on the
  /// `onRegistered` stream subscribed to above, which is why that subscription
  /// has to exist first. Calling this again when already registered is how the
  /// id is re-delivered on a later launch.
  Future<void> _registerInstallation() async {
    try {
      await FirebaseMessaging.instance.register();
    } catch (e) {
      debugPrint('PushService: could not register for push: $e');
    }
  }

  Future<void> _register(String fid) async {
    try {
      await ApiService.registerDevice(
        fid: fid,
        platform: Platform.isIOS ? 'IOS' : 'ANDROID',
      );
      isRegistered.value = true;
    } catch (e) {
      // A phone that could not register will try again next launch. Nothing
      // is lost in the meantime except the push itself.
      isRegistered.value = false;
      debugPrint('PushService: could not register device: $e');
    }
  }

  // ── Arriving ──────────────────────────────────────────────────────────

  /// A push that arrived while the athlete was using the app.
  void _onForegroundMessage(RemoteMessage message) {
    final data = Map<String, dynamic>.from(message.data);
    final type = '${data['type'] ?? ''}'.toUpperCase();
    final entityId = '${data['entityId'] ?? ''}';

    // The notifications tab's badge is normally kept current by the socket.
    // Refreshing here covers the case where the socket is down but the push
    // still got through, which is exactly when the badge matters most. Chat
    // writes no notification row, so it has nothing to refresh.
    if (type != 'MESSAGE') {
      NotificationService().refresh().catchError((_) {});
    } else {
      // The same for the messages badge, which the socket normally keeps.
      ChatUnreadService().refresh().catchError((_) {});
    }

    if (_suppressed != null && _suppressed == '$type:$entityId') return;

    // A push with buttons arrives on Android as data, carrying its own title
    // and body; everything else as a notification.
    final notification = message.notification;
    final title = notification?.title ?? data['title'] as String?;
    final body = notification?.body ?? data['body'] as String?;
    if (body == null) return;
    _show(title: title, body: body, data: data, collapseKey: message.collapseKey);
  }

  Future<void> _show({
    String? title,
    String? body,
    required Map<String, dynamic> data,
    String? collapseKey,
  }) async {
    try {
      await drawPush(_local, title: title, body: body, data: data, collapseKey: collapseKey);
    } catch (e) {
      debugPrint('PushService: could not show notification: $e');
    }
  }

  // ── Being tapped ──────────────────────────────────────────────────────

  /// A push tapped while the app was in the background or closed. The payload
  /// comes straight from the server.
  void _onOpenedFromPush(RemoteMessage message) {
    final data = Map<String, dynamic>.from(message.data);
    // On iOS a button on the notification arrives here too, by opening the
    // app: Firebase reports which one. A plain tap reports iOS's own default
    // action, which is not one of ours.
    final actionId = message.actionIdentifier;
    if (actionId != null && NotificationActions.all.contains(actionId)) {
      _handleAction(actionId, data);
      return;
    }
    NotificationRouter.open(data);
  }

  /// One of the notifications we drew ourselves, tapped. The payload is the
  /// same data map, carried through as JSON.
  void _onLocalNotificationTapped(NotificationResponse response) {
    final data = _decodePayload(response.payload);
    if (data == null) return;
    final actionId = response.actionId;
    if (actionId != null && NotificationActions.all.contains(actionId)) {
      _handleAction(actionId, data, input: response.input);
      return;
    }
    NotificationRouter.open(data);
  }

  /// A notification button pressed with the app open, or that opened it:
  /// Accept on Android, and every button on iOS.
  Future<void> _handleAction(
    String actionId,
    Map<String, dynamic> data, {
    String? input,
  }) async {
    final type = '${data['type'] ?? ''}'.toUpperCase();
    final entityId = '${data['entityId'] ?? ''}';

    // Reply with nothing typed — always the case on iOS, which keeps the text
    // of a push it drew to itself — opens the conversation or the comment,
    // ready to answer.
    if (actionId == NotificationActions.reply && (input == null || input.trim().isEmpty)) {
      NotificationRouter.open(data);
      return;
    }

    final outcome = await NotificationActions.perform(actionId, data, input: input);

    // Whatever the button changed, the badges and the list catch up with it.
    NotificationService().refresh().catchError((_) {});
    NotificationService().revision.value++;
    if (type == 'MESSAGE') ChatUnreadService().refresh().catchError((_) {});

    if (!outcome.ok) {
      NotificationRouter.showMessage(
        outcome.message ?? 'That did not work. Check your connection.',
      );
      return;
    }

    // Accepting an invitation takes you to what you accepted.
    if (actionId == NotificationActions.accept && entityId.isNotEmpty) {
      if (type == 'CLIQUE_INVITE') {
        NotificationRouter.openCliqueLobby(entityId);
        return;
      }
      if (type == 'TRYBE_INVITE') {
        NotificationRouter.openTrybe(entityId);
        return;
      }
    }

    final message = outcome.message;
    if (message != null) NotificationRouter.showMessage(message);
  }
}
