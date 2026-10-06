import 'package:bagsak_ani/utils/peso.dart';

/// Display data for the BagsakAni plans.
///
/// These numbers are only used to *describe* the plans on screen. What a
/// seller may actually do is always decided by the Django backend and read
/// from `/api/subscriptions/current/` (see [SubscriptionService]).
class SubscriptionPlan {
  final String id;
  final String name;
  final double price;
  final int durationDays;
  final int maximumProducts; // -1 for unlimited
  final int maxImages;
  final int aiScans;
  final String aiScanPeriod;
  final int maxLocations;
  final bool advancedAnalytics;
  final int productPromotionLimit;
  final int featuredProducts;
  final bool priorityListing;
  final bool premiumBadge;
  final bool prioritySupport;
  final bool scheduledSale;
  final bool storeCustomization;
  final bool salesReport;
  final String description;
  final String display;
  final String? label;
  final String sellerBadge;

  const SubscriptionPlan({
    required this.id,
    required this.name,
    required this.price,
    this.durationDays = 30,
    required this.maximumProducts,
    required this.maxImages,
    this.aiScans = 0,
    this.aiScanPeriod = '',
    this.maxLocations = 0,
    this.advancedAnalytics = false,
    this.productPromotionLimit = 0,
    this.featuredProducts = 0,
    this.priorityListing = false,
    this.premiumBadge = false,
    this.prioritySupport = false,
    this.scheduledSale = false,
    this.storeCustomization = false,
    this.salesReport = false,
    this.description = '',
    required this.display,
    this.label,
    required this.sellerBadge,
  });

  bool get isUnlimitedProducts => maximumProducts < 0;

  bool get isPaid => id == pro.id || id == premium.id;

  /// "1 month" / "3 months".
  String get durationLabel {
    if (durationDays >= 90) return '3 months';
    if (durationDays >= 28) return '1 month';
    return '$durationDays days';
  }

  String get formattedPrice => price == 0 ? '₱0' : '${formatPeso(price)} / $durationLabel';

  static const SubscriptionPlan trial = SubscriptionPlan(
    id: 'trial',
    name: 'Pro Trial',
    price: 0,
    durationDays: 14,
    maximumProducts: 50,
    maxImages: 3,
    aiScans: 30,
    aiScanPeriod: 'during the trial',
    description: '14 days for every new seller, once per account.',
    display: 'PRO TRIAL',
    sellerBadge: 'Pro Trial',
  );

  static const SubscriptionPlan free = SubscriptionPlan(
    id: 'free',
    name: 'Free',
    price: 0,
    durationDays: 0,
    maximumProducts: 10,
    maxImages: 3,
    aiScans: 5,
    aiScanPeriod: 'per month',
    description: 'Basic selling features for beginner sellers.',
    display: 'FREE',
    label: null,
    sellerBadge: 'Free Seller',
  );

  static const SubscriptionPlan pro = SubscriptionPlan(
    id: 'pro',
    name: 'Pro',
    price: 99,
    durationDays: 30,
    maximumProducts: 50,
    maxImages: 10,
    aiScans: 30,
    aiScanPeriod: 'per month',
    advancedAnalytics: true,
    productPromotionLimit: 1,
    featuredProducts: 1,
    priorityListing: true,
    prioritySupport: true,
    scheduledSale: true,
    storeCustomization: true,
    description: 'Perfect for established sellers looking to scale.',
    display: 'PRO',
    label: 'Most Popular',
    sellerBadge: 'Pro Seller',
  );

  static const SubscriptionPlan premium = SubscriptionPlan(
    id: 'premium',
    name: 'Premium',
    price: 399,
    durationDays: 90,
    maximumProducts: 100,
    maxImages: 20,
    aiScans: 150,
    aiScanPeriod: 'per 3 months',
    maxLocations: 10,
    advancedAnalytics: true,
    productPromotionLimit: 3,
    featuredProducts: 3,
    priorityListing: true,
    premiumBadge: true,
    prioritySupport: true,
    scheduledSale: true,
    storeCustomization: true,
    salesReport: true,
    description: 'Ultimate tools and highest visibility for top sellers.',
    display: 'PREMIUM',
    label: 'Best for Growing Sellers',
    sellerBadge: 'Premium Seller',
  );

  static const List<SubscriptionPlan> plans = [free, pro, premium];

  static SubscriptionPlan getById(String? id) {
    if (id == null) return free;
    if (id.toLowerCase() == trial.id) return trial;
    return plans.firstWhere(
      (plan) => plan.id.toLowerCase() == id.toLowerCase(),
      orElse: () => free,
    );
  }

  factory SubscriptionPlan.fromJson(Map<String, dynamic> json) {
    return getById(json['id']?.toString());
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'price': price,
      'duration_days': durationDays,
      'maximum_products': maximumProducts,
      'max_images_per_product': maxImages,
      'ai_scans': aiScans,
      'max_locations': maxLocations,
      'advanced_analytics': advancedAnalytics,
      'product_promotion_limit': productPromotionLimit,
      'featured_products': featuredProducts,
      'priority_listing': priorityListing,
      'premium_badge': premiumBadge,
      'priority_support': prioritySupport,
      'display': display,
      'label': label,
      'seller_badge': sellerBadge,
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SubscriptionPlan &&
          runtimeType == other.runtimeType &&
          id == other.id;

  @override
  int get hashCode => id.hashCode;
}
