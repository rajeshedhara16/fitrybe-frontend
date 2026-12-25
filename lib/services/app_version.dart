import 'package:package_info_plus/package_info_plus.dart';

/// The version of the build that is running, as set in pubspec.yaml.
class AppVersion {
  AppVersion._();

  static Future<String>? _version;

  static Future<String> load() =>
      _version ??= PackageInfo.fromPlatform().then((info) => info.version);
}
