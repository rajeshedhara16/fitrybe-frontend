/// Switches for features that exist in the code but are not ready to ship.
class FeatureFlags {
  FeatureFlags._();

  /// Fitrybe Pro: the subscription screen, the Pro banner in Settings and the
  /// locked "Advanced Insights" teaser in analytics.
  ///
  /// Off until subscriptions go through Apple's and Google's in-app purchase.
  /// The stores reject an app that sells digital features any other way, and
  /// the current Subscribe button only tells our own backend. Everything the
  /// paywall would lock is free while this is off.
  static const bool paywall = false;
}
