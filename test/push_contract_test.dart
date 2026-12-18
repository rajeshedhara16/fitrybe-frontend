import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fitrybe/services/app_navigator.dart';
import 'package:fitrybe/services/push_service.dart';
import 'package:fitrybe/services/notification_actions.dart';

/// Push notifications depend on several strings being identical in places that
/// never see each other: the app, the Android manifest, and the backend. None
/// of those agreements is checked by a compiler, and every one of them fails
/// the same way — silently, with nobody's phone ringing. So they are checked
/// here.
///
/// The backend half is read from the sibling checkout, and skipped when it is
/// not there, so this suite still runs on its own.
void main() {
  // goToTab reaches for the navigator to close anything stacked over the tab,
  // and a GlobalKey cannot be read without a binding.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the notification channel', () {
    late String manifest;

    setUpAll(() {
      manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    });

    test('is the one the Android manifest names as the default', () {
      // Android drops a notification naming a channel the app never created,
      // so the channel PushService creates and the one the manifest hands to
      // Firebase have to be the same string.
      final declared = RegExp(
        r'default_notification_channel_id"\s*android:value="([^"]+)"',
      ).firstMatch(manifest.replaceAll(RegExp(r'\s+'), ' '));

      expect(declared, isNotNull,
          reason: 'the manifest should name a default notification channel');
      expect(
        declared!.group(1),
        PushService.channelId,
        reason: 'the manifest default channel must be PushService.channelId, '
            'or Android will drop every notification it sends',
      );
    });

    test('has an icon and a colour the manifest can resolve', () {
      expect(manifest, contains('android:resource="@drawable/ic_notification"'));
      expect(manifest, contains('android:resource="@color/notification_accent"'));
      expect(File('android/app/src/main/res/drawable/ic_notification.xml').existsSync(),
          isTrue);
      expect(
        File('android/app/src/main/res/values/colors.xml').readAsStringSync(),
        contains('name="notification_accent"'),
      );
    });
  });

  group('registering for push', () {
    test('asks for installation ids on both platforms, or neither', () {
      // Firebase addresses a send either by installation id or by the older
      // registration token, and the Flutter documentation is explicit that an
      // app must not use both schemes. Opting in is per platform, so one
      // platform set and the other not would leave half the athletes
      // unreachable.
      final android =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      final ios = File('ios/Runner/Info.plist').readAsStringSync();

      expect(android, contains('firebase_messaging_installation_id_enabled'));
      expect(
        RegExp(r'firebase_messaging_installation_id_enabled"\s*\n?\s*android:value="true"')
            .hasMatch(android),
        isTrue,
        reason: 'Android must opt in to installation ids',
      );
      expect(
        RegExp(r'<key>FirebaseMessagingInstallationIdEnabled</key>\s*\n?\s*<true/>')
            .hasMatch(ios),
        isTrue,
        reason: 'iOS must opt in to installation ids',
      );
    });

    test('Android asks permission to post notifications', () {
      // Without this, Android 13 and up shows nothing at all and says nothing
      // about why.
      expect(
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
        contains('android.permission.POST_NOTIFICATIONS'),
      );
    });

    test('the iOS Firebase config, if present, is in the app bundle', () {
      // Putting GoogleService-Info.plist in ios/Runner is only half of it: it
      // also has to be in the Runner target's Resources build phase, or it is
      // never copied into the built app. Firebase then finds no configuration,
      // push silently never works, and nothing about the build says so. This
      // is the single most common iOS push mistake, and a regenerated or
      // merged project file is all it takes to undo it.
      final plist = File('ios/Runner/GoogleService-Info.plist');
      if (!plist.existsSync()) {
        markTestSkipped('GoogleService-Info.plist has not been added yet');
        return;
      }

      final project = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();

      final fileRef = RegExp(
        r'([0-9A-F]{24}) /\* GoogleService-Info\.plist \*/ = \{isa = PBXFileReference',
      ).firstMatch(project);
      expect(fileRef, isNotNull,
          reason: 'the plist is not referenced by the Xcode project at all');

      final buildFile = RegExp(
        r'([0-9A-F]{24}) /\* GoogleService-Info\.plist in Resources \*/ = '
        r'\{isa = PBXBuildFile; fileRef = ([0-9A-F]{24})',
      ).firstMatch(project);
      expect(buildFile, isNotNull,
          reason: 'the plist has no build-file entry, so no phase can include it');
      expect(buildFile!.group(2), fileRef!.group(1),
          reason: 'the build file points at a different object than the plist');

      // And that build file must actually be listed in the Runner target's
      // Resources phase — the step that does the copying.
      final resources = RegExp(
        r'97C146EC1CF9000F007C117D /\* Resources \*/ = \{(.*?)\};',
        dotAll: true,
      ).firstMatch(project);
      expect(resources, isNotNull,
          reason: "the Runner target's Resources build phase was not found");
      expect(
        resources!.group(1),
        contains(buildFile.group(1)!),
        reason: 'the plist is in the project but not in the Resources build '
            'phase, so it will not reach the app bundle',
      );
    });

    test('iOS may be woken by one', () {
      expect(
        File('ios/Runner/Info.plist').readAsStringSync(),
        contains('<string>remote-notification</string>'),
      );
      expect(
        File('ios/Runner/Runner.entitlements').readAsStringSync(),
        contains('<key>aps-environment</key>'),
      );
    });

    test('iOS is built against a version Firebase supports', () {
      // firebase_core and firebase_messaging both declare iOS 15.0. Below it,
      // `pod install` fails outright — before a line is compiled, on a build
      // machine, with a message about specs rather than about Firebase. The
      // Xcode project and the Podfile have to agree, or which one wins
      // depends on how the build was invoked.
      const required = 15.0;

      final project = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
      final targets = RegExp(r'IPHONEOS_DEPLOYMENT_TARGET = ([0-9.]+);')
          .allMatches(project)
          .map((m) => double.parse(m.group(1)!))
          .toList();

      expect(targets, isNotEmpty,
          reason: 'no deployment target found in the Xcode project');
      expect(targets.toSet(), hasLength(1),
          reason: 'build configurations disagree on the deployment target: $targets');
      expect(targets.first, greaterThanOrEqualTo(required),
          reason: 'iOS ${targets.first} is below the $required Firebase needs');

      final podfile = File('ios/Podfile');
      expect(podfile.existsSync(), isTrue,
          reason: 'ios/Podfile is missing, so the platform is left to inference');

      final platform = RegExp(r"^\s*platform :ios, '([0-9.]+)'", multiLine: true)
          .firstMatch(podfile.readAsStringSync());
      expect(platform, isNotNull,
          reason: 'the Podfile does not state a platform');
      expect(double.parse(platform!.group(1)!), targets.first,
          reason: 'the Podfile and the Xcode project disagree');
    });

    test('every iOS plugin can be installed the way the app installs them', () {
      // With Swift Package Manager off, a plugin that has dropped its podspec
      // passes everything on this side and then fails on the build machine.
      final pubspec = File('pubspec.yaml').readAsStringSync();
      if (!pubspec.contains('enable-swift-package-manager: false')) return;

      final resolved = jsonDecode(
        File('.flutter-plugins-dependencies').readAsStringSync(),
      ) as Map<String, dynamic>;
      final plugins = ((resolved['plugins'] as Map)['ios'] as List)
          .cast<Map<String, dynamic>>()
          .where((p) => p['native_build'] != false);

      final missing = [
        for (final plugin in plugins)
          if (!['ios', 'darwin'].any((dir) =>
              File('${plugin['path']}$dir/${plugin['name']}.podspec').existsSync()))
            plugin['name'],
      ];
      expect(missing, isEmpty,
          reason: 'these plugins no longer support CocoaPods: $missing');
    });

    test('builds without Firebase credentials', () {
      // A checkout with no google-services.json has to still build, or nobody
      // can work on Fitrybe without being handed Firebase first. The Google
      // Services plugin fails the build when the file is missing, so it is
      // applied conditionally.
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      expect(gradle, contains('google-services.json'));
      expect(
        RegExp(r'if\s*\(googleServicesConfig\.exists\(\)\)\s*\{\s*\n\s*apply\(plugin')
            .hasMatch(gradle),
        isTrue,
        reason: 'the plugin must only be applied when its config file exists',
      );
      expect(
        File('android/settings.gradle.kts').readAsStringSync(),
        contains('id("com.google.gms.google-services")'),
      );
    });
  });

  group('what the app and the server call each switch', () {
    // Read from the backend's sender, which is the side that acts on them.
    final backend = File('../fitrybe-backend/src/services/push.js');
    final hasBackend = backend.existsSync();
    late String source;

    setUpAll(() {
      if (hasBackend) source = backend.readAsStringSync();
    });

    test('the channel id matches the backend', () {
      expect(
        source,
        contains("const ANDROID_CHANNEL_ID = '${PushService.channelId}'"),
      );
    }, skip: hasBackend ? null : 'fitrybe-backend is not checked out beside this');

    test('every switch the screen offers is one the backend stores', () {
      // DEFAULT_PREFERENCES is the backend's full set, master switch included.
      final block = RegExp(r'const DEFAULT_PREFERENCES = \{(.*?)\};', dotAll: true)
          .firstMatch(source);
      expect(block, isNotNull, reason: 'DEFAULT_PREFERENCES not found in push.js');

      final serverKeys = RegExp(r'(\w+):\s*(?:true|false)')
          .allMatches(block!.group(1)!)
          .map((m) => m.group(1)!)
          .toSet();

      expect(serverKeys, contains(PushService.masterKey));
      for (final key in PushService.categoryKeys) {
        expect(serverKeys, contains(key),
            reason: '"$key" is offered in the app but not stored by the server');
      }
    }, skip: hasBackend ? null : 'fitrybe-backend is not checked out beside this');

    test('every switch the backend stores is one the screen offers', () {
      // The other direction: a switch nobody can reach is a setting that
      // silently cannot be changed.
      final block = RegExp(r'const DEFAULT_PREFERENCES = \{(.*?)\};', dotAll: true)
          .firstMatch(source);
      final serverKeys = RegExp(r'(\w+):\s*(?:true|false)')
          .allMatches(block!.group(1)!)
          .map((m) => m.group(1)!)
          .toSet();

      final offered = {PushService.masterKey, ...PushService.categoryKeys};
      expect(serverKeys.difference(offered), isEmpty,
          reason: 'the server stores switches the settings screen never shows');
    }, skip: hasBackend ? null : 'fitrybe-backend is not checked out beside this');

    test('every notification type is governed by a switch that exists', () {
      final block = RegExp(r'const CATEGORY_BY_TYPE = \{(.*?)\};', dotAll: true)
          .firstMatch(source);
      expect(block, isNotNull, reason: 'CATEGORY_BY_TYPE not found in push.js');

      final mapped = <String, String?>{};
      for (final m in RegExp(r'(\w+):\s*(?:\x27(\w+)\x27|null)')
          .allMatches(block!.group(1)!)) {
        mapped[m.group(1)!] = m.group(2);
      }

      expect(mapped, isNotEmpty);
      expect(mapped, PushService.categoryByType,
          reason: 'the app and the server disagree about which switch governs '
              'which notification type');

      for (final entry in mapped.entries) {
        if (entry.value == null) continue;
        expect(PushService.categoryKeys, contains(entry.value),
            reason: '${entry.key} is governed by "${entry.value}", which is not '
                'a switch anyone can see');
      }
    }, skip: hasBackend ? null : 'fitrybe-backend is not checked out beside this');
  });

  group('notification buttons', () {
    final backend = File('../fitrybe-backend/src/services/push.js');
    final hasBackend = backend.existsSync();
    const noBackend = 'fitrybe-backend is not checked out beside this';

    test('the app and the server name the same categories', () {
      // A category the server sends that the app never registered shows no
      // buttons on iOS, and draws none on Android.
      final block = RegExp(r'const ACTION_CATEGORIES = \{(.*?)\};', dotAll: true)
          .firstMatch(backend.readAsStringSync());
      expect(block, isNotNull, reason: 'ACTION_CATEGORIES not found in push.js');
      final server = {
        for (final m in RegExp(r"(\w+):\s*'(\w+)'").allMatches(block!.group(1)!))
          m.group(1)!: m.group(2)!,
      };
      expect(server, NotificationActions.categoryByType);
    }, skip: hasBackend ? null : noBackend);

    test('every category has buttons on both platforms', () {
      final darwin = {
        for (final c in NotificationActions.darwinCategories()) c.identifier: c,
      };
      for (final category in NotificationActions.categoryByType.values) {
        expect(NotificationActions.androidActions(category), isNotEmpty,
            reason: '$category has no Android buttons');
        expect(darwin[category]?.actions, isNotEmpty,
            reason: '$category is not registered on iOS');
      }
    });

    test('every button is one the app knows how to carry out', () {
      final ids = {
        for (final category in NotificationActions.categoryByType.values)
          ...NotificationActions.androidActions(category).map((a) => a.id),
        for (final c in NotificationActions.darwinCategories())
          ...c.actions.map((a) => a.identifier),
      };
      expect(NotificationActions.all.containsAll(ids), isTrue,
          reason: 'a button would be shown that nothing handles');
    });

    test('on Android, only Accept opens the app', () {
      // Accepting lands you in what you accepted. Everything else is done
      // from the notification, which is what a button there is for.
      for (final category in NotificationActions.categoryByType.values) {
        for (final action in NotificationActions.androidActions(category)) {
          expect(action.showsUserInterface, action.id == NotificationActions.accept,
              reason: '${action.id} in $category');
        }
      }
    });

    test('the Android manifest declares the receiver buttons need', () {
      // Without it the buttons are drawn but pressing one does nothing.
      expect(
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
        contains('com.dexterous.flutterlocalnotifications.ActionBroadcastReceiver'),
      );
    });
  });

  group('asking for a tab', () {
    test('a request for a different tab is heard', () {
      var heard = <int>[];
      void listener() => heard.add(AppNavigator.requestedTab.value.tab);
      AppNavigator.requestedTab.addListener(listener);
      addTearDown(() => AppNavigator.requestedTab.removeListener(listener));

      AppNavigator.goToTab(AppNavigator.notificationsTab);
      expect(heard, [AppNavigator.notificationsTab]);
    });

    test('a request for the tab already showing is heard too', () {
      // A second notification of the same kind has to bring the tab forward
      // again. A plain value notifier set to the value it already holds
      // notifies nobody, which is what the sequence number is for.
      var heard = 0;
      void listener() => heard++;
      AppNavigator.requestedTab.addListener(listener);
      addTearDown(() => AppNavigator.requestedTab.removeListener(listener));

      AppNavigator.goToTab(AppNavigator.cliqueTab);
      AppNavigator.goToTab(AppNavigator.cliqueTab);
      AppNavigator.goToTab(AppNavigator.cliqueTab);

      expect(heard, 3);
      expect(AppNavigator.requestedTab.value.tab, AppNavigator.cliqueTab);
    });

    test('the sequence only ever moves forward', () {
      final before = AppNavigator.requestedTab.value.seq;
      AppNavigator.goToTab(AppNavigator.homeTab);
      expect(AppNavigator.requestedTab.value.seq, before + 1);
    });

    test('the named tabs match the bottom bar', () {
      // Read from the screen that draws it, so renumbering the bar without
      // renumbering these fails here rather than opening the wrong tab.
      final home = File('lib/screens/home_screen.dart').readAsStringSync();
      final expected = {
        AppNavigator.homeTab: 'Home',
        AppNavigator.trybesTab: 'Trybes',
        AppNavigator.activityTab: 'Activity',
        AppNavigator.cliqueTab: 'Clique',
        AppNavigator.notificationsTab: 'Notification',
      };
      for (final entry in expected.entries) {
        expect(
          home,
          contains("_buildNavItem(${entry.key}, "),
          reason: 'nav item ${entry.key} should exist',
        );
        expect(
          RegExp("_buildNavItem\\(${entry.key},[^)]*'${entry.value}'")
              .hasMatch(home.replaceAll('\n', ' ')),
          isTrue,
          reason: 'tab ${entry.key} should be ${entry.value}',
        );
      }
    });
  });
}
