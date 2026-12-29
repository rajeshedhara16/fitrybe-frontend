/// Switches for features that exist in the code but are not ready to ship.
class FeatureFlags {
  FeatureFlags._();

  /// Fitrybe Pro. While this is off nothing is for sale, nothing is locked,
  /// and RevenueCat is never contacted.
  ///
  /// Turn it on for good only after a test purchase has worked on a real iPhone
  /// and a real Android phone. Until then, try it in one run with
  /// `flutter run --dart-define=FITRYBE_PRO=true`.
  static const bool paywall = bool.fromEnvironment('FITRYBE_PRO');

  /// RevenueCat's public app keys, from Project settings > API keys. They ship
  /// inside the app and are not secrets. The secret keys (`sk_...`) must never
  /// be put here.
  ///
  /// A Test Store key (`test_...`) also works, passed in with
  /// `--dart-define`, but never in a release: RevenueCat crashes one on purpose.
  static const String revenueCatAppleKey =
      String.fromEnvironment('REVENUECAT_APPLE_KEY');
  static const String revenueCatGoogleKey =
      String.fromEnvironment('REVENUECAT_GOOGLE_KEY');
}
