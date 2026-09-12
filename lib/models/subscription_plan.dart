class SubscriptionPlan {
  final String id;
  final String name;
  final double price;
  final int maximumProducts; // -1 for unlimited
  final int maxImages;
  final bool advancedAnalytics;
  final int productPromotionLimit;
  final int featuredProducts;
  final bool priorityListing;
  final bool premiumBadge;
  final bool prioritySupport;
  final String description;
  final String display;
  final String? label;
  final String sellerBadge;

  const SubscriptionPlan({
    required this.id,
    required this.name,
    required this.price,
    required this.maximumProducts,
    required this.maxImages,
    this.advancedAnalytics = false,
    this.productPromotionLimit = 0,
    this.featuredProducts = 0,
    this.priorityListing = false,
    this.premiumBadge = false,
    this.prioritySupport = false,
    this.description = '',
    required this.display,
    this.label,
    required this.sellerBadge,
  });

  bool get isUnlimitedProducts => maximumProducts < 0;

  String get formattedPrice => price == 0 ? '₱0/month' : '₱${price.toInt()}/month';

  static const SubscriptionPlan free = SubscriptionPlan(
    id: 'free',
    name: 'Free',
    price: 0,
    maximumProducts: 10,
    maxImages: 3,
    advancedAnalytics: false,
    productPromotionLimit: 0,
    featuredProducts: 0,
    priorityListing: false,
    premiumBadge: false,
    prioritySupport: false,
    description: 'Basic selling features for beginner sellers.',
    display: 'FREE',
    label: null,
    sellerBadge: 'Free Seller',
  );

  static const SubscriptionPlan pro = SubscriptionPlan(
    id: 'pro',
    name: 'Pro',
    price: 99,
    maximumProducts: 50,
    maxImages: 10,
    advancedAnalytics: true,
    productPromotionLimit: 1,
    featuredProducts: 1,
    priorityListing: true,
    premiumBadge: false,
    prioritySupport: true,
    description: 'Perfect for established sellers looking to scale.',
    display: '🌿 PRO',
    label: 'Most Popular',
    sellerBadge: '🌿 Pro Seller',
  );

  static const SubscriptionPlan premium = SubscriptionPlan(
    id: 'premium',
    name: 'Premium',
    price: 199,
    maximumProducts: -1, // Unlimited
    maxImages: 20,
    advancedAnalytics: true,
    productPromotionLimit: 3,
    featuredProducts: 3,
    priorityListing: true,
    premiumBadge: true,
    prioritySupport: true,
    description: 'Ultimate tools and unlimited capability for top sellers.',
    display: '⭐ PREMIUM',
    label: 'Best for Growing Sellers',
    sellerBadge: '⭐ Premium Seller',
  );

  static const List<SubscriptionPlan> plans = [free, pro, premium];

  static SubscriptionPlan getById(String? id) {
    if (id == null) return free;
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
      'maximum_products': maximumProducts,
      'max_images_per_product': maxImages,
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
