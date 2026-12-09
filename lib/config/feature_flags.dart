/// Switches for parts of the app that are kept in the code but turned off.
class FeatureFlags {
  FeatureFlags._();

  /// Paid plans (seller Free/Pro/Premium, buyer plans). Off: farmers pay a
  /// commission only when they sell, so plan screens and upsells are hidden
  /// from navigation. The screens stay in the code; tests that cover them
  /// turn this on.
  static bool subscriptions = false;

  /// The AI photo freshness check. Off (owner 2026-12-09: not accurate yet):
  /// no scan buttons, no "% fresh" badge; buyers judge freshness by the
  /// harvest date and the farmer's note. The server refuses scans too
  /// (AI_FRESHNESS_ENABLED). Tests that cover the scan turn this on.
  static bool aiFreshness = false;
}
