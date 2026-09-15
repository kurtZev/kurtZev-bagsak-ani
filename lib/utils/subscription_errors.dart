import '../services/api_service.dart';

/// Turns the backend's subscription error codes into messages a seller can
/// act on, so a refused request never shows a raw server error.
class SubscriptionErrors {
  const SubscriptionErrors._();

  static const String subscriptionRequired = 'SUBSCRIPTION_REQUIRED';
  static const String pendingApproval = 'SUBSCRIPTION_PENDING_APPROVAL';
  static const String expired = 'SUBSCRIPTION_EXPIRED';
  static const String notOnPlan = 'FEATURE_NOT_AVAILABLE_ON_PLAN';
  static const String productLimit = 'PRODUCT_LIMIT_REACHED';
  static const String aiScanLimit = 'AI_SCAN_LIMIT_REACHED';
  static const String locationLimit = 'LOCATION_LIMIT_REACHED';
  static const String promotionLimit = 'PROMOTION_LIMIT_REACHED';
  static const String featuredLimit = 'FEATURED_LIMIT_REACHED';
  static const String reportNotAvailable = 'REPORT_DOWNLOAD_NOT_AVAILABLE';
  static const String sellerNotApproved = 'SELLER_NOT_APPROVED';

  static const Set<String> _upgradeCodes = {
    subscriptionRequired,
    expired,
    notOnPlan,
    productLimit,
    aiScanLimit,
    locationLimit,
    promotionLimit,
    featuredLimit,
    reportNotAvailable,
  };

  static bool isSubscriptionError(Object error) =>
      error is ApiException && error.errorCode != null && messageForCode(error.errorCode!) != null;

  /// Whether the error is best answered with an "Upgrade" button.
  static bool suggestsUpgrade(Object error) =>
      error is ApiException && _upgradeCodes.contains(error.errorCode);

  static String _planName(dynamic id) {
    switch (id?.toString()) {
      case 'premium':
        return 'Premium';
      case 'pro':
        return 'Pro';
      case 'trial':
        return 'Free Trial';
      default:
        return 'Free';
    }
  }

  /// A friendly message for a known [code], or null for anything else.
  static String? messageForCode(String code, [Map? data]) {
    final limit = data?['limit'];
    final required = _planName(data?['required_plan']);
    switch (code) {
      case subscriptionRequired:
        return 'This feature is part of BagSakAni $required. Upgrade your plan to use it.';
      case pendingApproval:
        return 'Your subscription is awaiting admin approval. You can use this feature once it is approved.';
      case expired:
        return 'Your subscription has expired. Renew it to use this feature again.';
      case notOnPlan:
        return 'This feature is not included in your current plan. Upgrade to $required to unlock it.';
      case productLimit:
        return limit != null
            ? 'You have reached your plan limit of $limit active products. Archive a product or upgrade to add more.'
            : 'You have reached your plan\'s product limit. Archive a product or upgrade to add more.';
      case aiScanLimit:
        return 'AI Freshness Scan: 0 remaining. You have used all scans included in your plan.';
      case locationLimit:
        return limit != null
            ? 'You can add up to $limit store locations on your plan.'
            : 'You have reached the maximum number of store locations.';
      case promotionLimit:
        return 'You have used all product promotions for this period.';
      case featuredLimit:
        return 'You have used all featured placements for this period.';
      case reportNotAvailable:
        return 'Downloadable sales reports are available on BagSakAni Premium.';
      case sellerNotApproved:
        return 'Only approved sellers can use this feature.';
    }
    return null;
  }

  /// The best message to show for any error from a gated call.
  static String describe(Object error, {String fallback = 'Something went wrong. Please try again.'}) {
    if (error is ApiException) {
      final code = error.errorCode;
      if (code != null) {
        final data = error.data is Map ? error.data as Map : null;
        final friendly = messageForCode(code, data);
        if (friendly != null) return friendly;
      }
      if (error is NetworkException || error is UnauthorizedException) {
        return error.message;
      }
      if ((error.statusCode ?? 0) >= 500) return fallback;
      return error.message.isNotEmpty ? error.message : fallback;
    }
    return fallback;
  }
}
