import '../services/api_service.dart';
import 'package:bagsak_ani/localization/l10n.dart';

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
        return l10n.freeTrial;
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
        return l10n.thisFeatureIsPartOfBagsakani(required);
      case pendingApproval:
        return l10n.yourSubscriptionIsAwaitingAdminApproval2;
      case expired:
        return l10n.yourSubscriptionHasExpiredRenewIt;
      case notOnPlan:
        return l10n.thisFeatureIsNotIncludedIn(required);
      case productLimit:
        return limit != null
            ? l10n.youHaveReachedYourPlanLimit(limit)
            : l10n.youHaveReachedYourPlanS;
      case aiScanLimit:
        return l10n.aiFreshnessScan0RemainingYou;
      case locationLimit:
        return limit != null
            ? l10n.youCanAddUpToStore(limit)
            : l10n.youHaveReachedTheMaximumNumber;
      case promotionLimit:
        return l10n.youHaveUsedAllProductPromotions;
      case featuredLimit:
        return l10n.youHaveUsedAllFeaturedPlacements;
      case reportNotAvailable:
        return l10n.downloadableSalesReportsAreAvailableOn;
      case sellerNotApproved:
        return l10n.onlyApprovedSellersCanUseThis;
    }
    return null;
  }

  /// The best message to show for any error from a gated call.
  static String describe(Object error, {String? fallback}) {
    fallback ??= l10n.somethingWentWrongPleaseTryAgain;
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
