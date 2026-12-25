import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Named pieces of text kept on the phone, for things too big for preferences.
///
/// Preferences are one file rewritten whole on every change, which is fine for
/// a setting and not for a route that grows by a point every few seconds.
/// Where there is no folder to write to, preferences are used instead.
///
/// Calls run one at a time in the order they were made, so an append can never
/// land after the delete that followed it. None of them throw.
class PhoneStore {
  PhoneStore._();

  static const _prefix = 'fitrybe_store_';
  static Directory? _folder;
  static bool _lookedForFolder = false;
  static Future<void> _queue = Future.value();

  /// Points the store at a folder, or back at preferences with null.
  @visibleForTesting
  static void useFolderForTests(Directory? folder) {
    _folder = folder;
    _lookedForFolder = true;
    _queue = Future.value();
  }

  static Future<String?> read(String name) => _run(name, (file, prefs) async {
        if (file == null) return prefs!.getString('$_prefix$name');
        return await file.exists() ? await file.readAsString() : null;
      });

  static Future<void> write(String name, String text) =>
      _run(name, (file, prefs) async {
        if (file == null) {
          await prefs!.setString('$_prefix$name', text);
          return;
        }
        // Written beside the old copy and swapped in, so the app being killed
        // half way through leaves one or the other rather than half of each.
        final fresh = File('${file.path}.new');
        await fresh.writeAsString(text, flush: true);
        await fresh.rename(file.path);
      });

  static Future<void> append(String name, String text) =>
      _run(name, (file, prefs) async {
        if (file == null) {
          final before = prefs!.getString('$_prefix$name') ?? '';
          await prefs.setString('$_prefix$name', '$before$text');
          return;
        }
        await file.writeAsString(text, mode: FileMode.append, flush: true);
      });

  static Future<void> delete(String name) => _run(name, (file, prefs) async {
        if (file == null) {
          await prefs!.remove('$_prefix$name');
        } else if (await file.exists()) {
          await file.delete();
        }
      });

  static Future<T?> _run<T>(
    String name,
    Future<T?> Function(File? file, SharedPreferences? prefs) action,
  ) {
    final result = _queue.then((_) async {
      try {
        if (!_lookedForFolder) {
          _lookedForFolder = true;
          if (!kIsWeb) _folder = await getApplicationSupportDirectory();
        }
      } catch (e) {
        debugPrint('PhoneStore has no folder, using preferences: $e');
      }
      try {
        final folder = _folder;
        if (folder == null) {
          return await action(null, await SharedPreferences.getInstance());
        }
        return await action(File('${folder.path}/$_prefix$name'), null);
      } catch (e) {
        debugPrint('PhoneStore $name error: $e');
        return null;
      }
    });
    _queue = result.then((_) {});
    return result;
  }
}
