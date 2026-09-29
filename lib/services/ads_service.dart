import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'auth_provider.dart';
import 'subscription_service.dart';

/// Serves Google test ads while true. Flip to false only for a release build
/// once the live banner unit below is filled in — never while testing, since
/// clicking live ads on your own device can get the AdMob account suspended.
const bool kAdsTestMode = true;

/// Google Mobile Ads for BagsakAni: start-up, ad unit IDs and who sees ads.
///
/// Ads are strictly optional. Every failure here is swallowed so an ad can
/// never block launch, break a screen or touch the API/auth/cart flows.
class AdsService {
  AdsService._();

  static final AdsService instance = AdsService._();

  /// Google's public Android test banner unit.
  static const String _testBannerAndroid = 'ca-app-pub-3940256099942544/9214589741';

  /// The live BagsakAni Android banner unit, created in the AdMob console.
  /// Left empty until then, which keeps production builds ad-free rather
  /// than serving from the wrong unit.
  static const String _productionBannerAndroid = '';

  Future<void>? _initialization;

  /// Ads are only configured for Android (the App ID lives in
  /// AndroidManifest.xml). iOS has no GADApplicationIdentifier, and the iOS
  /// SDK aborts the app when initialized without one, so it is skipped.
  bool get isSupportedPlatform => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// The banner unit for this build, or null when none is configured.
  String? get bannerAdUnitId {
    if (!isSupportedPlatform) return null;
    const id = kAdsTestMode ? _testBannerAndroid : _productionBannerAndroid;
    return id.isEmpty ? null : id;
  }

  /// Starts the Mobile Ads SDK once. Safe to call repeatedly; a failed or
  /// slow start is logged and ignored so the app still launches.
  Future<void> initialize() {
    return _initialization ??= _initialize();
  }

  Future<void> _initialize() async {
    if (!isSupportedPlatform) return;
    try {
      await MobileAds.instance.initialize().timeout(const Duration(seconds: 5));
    } catch (e) {
      debugPrint('MobileAds initialization failed: $e');
    }
  }

  /// Whether the signed-in user should see ads, from the backend's account
  /// and subscription data (no second subscription check lives here):
  /// free buyers and free sellers do; Pro/Premium subscribers, admins and
  /// signed-out visitors don't. Until the backend has confirmed the plan, no
  /// ads — so a Pro user never sees one flash in while their plan loads.
  bool shouldShowAds({
    required AuthProvider auth,
    required SubscriptionService subscription,
  }) {
    if (bannerAdUnitId == null) return false;
    if (!auth.isLoggedIn) return false;
    if (auth.accountRole == 'ADMIN') return false;
    if (auth.currentUser?['is_pro'] == true) return false;
    if (!subscription.hasBackendState) return false;
    return !subscription.isPro && !subscription.isPremium;
  }
}

final AdsService adsService = AdsService.instance;
