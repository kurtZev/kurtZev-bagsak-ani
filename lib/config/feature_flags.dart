/// Switches for parts of the app that are kept in the code but turned off.
class FeatureFlags {
  FeatureFlags._();

  /// Paid plans (seller Free/Pro/Premium, buyer plans). Off: farmers pay a
  /// commission only when they sell, so plan screens and upsells are hidden
  /// from navigation. The screens stay in the code; tests that cover them
  /// turn this on.
  static bool subscriptions = false;
}
