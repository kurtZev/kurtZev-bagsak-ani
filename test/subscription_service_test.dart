import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bagsak_ani/services/subscription_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SubscriptionPlan Model Specifications', () {
    test('Plans list has EXACTLY three plans', () {
      expect(SubscriptionPlan.plans.length, equals(3));
      expect(SubscriptionPlan.plans.map((p) => p.id).toList(), equals(['free', 'pro', 'premium']));
    });

    test('FREE plan values match exact requirements', () {
      final free = SubscriptionPlan.free;
      expect(free.id, equals('free'));
      expect(free.name, equals('Free'));
      expect(free.price, equals(0));
      expect(free.maximumProducts, equals(10));
      expect(free.productPromotionLimit, equals(0));
      expect(free.featuredProducts, equals(0));
      expect(free.advancedAnalytics, isFalse);
      expect(free.priorityListing, isFalse);
      expect(free.premiumBadge, isFalse);
      expect(free.prioritySupport, isFalse);
      expect(free.sellerBadge, equals('Free Seller'));
      expect(free.formattedPrice, equals('₱0/month'));
      expect(free.isUnlimitedProducts, isFalse);
    });

    test('PRO plan values match exact requirements', () {
      final pro = SubscriptionPlan.pro;
      expect(pro.id, equals('pro'));
      expect(pro.name, equals('Pro'));
      expect(pro.price, equals(99));
      expect(pro.maximumProducts, equals(50));
      expect(pro.productPromotionLimit, equals(1));
      expect(pro.featuredProducts, equals(1));
      expect(pro.advancedAnalytics, isTrue);
      expect(pro.priorityListing, isTrue);
      expect(pro.premiumBadge, isFalse);
      expect(pro.prioritySupport, isTrue);
      expect(pro.display, equals('🌿 PRO'));
      expect(pro.label, equals('Most Popular'));
      expect(pro.sellerBadge, equals('🌿 Pro Seller'));
      expect(pro.formattedPrice, equals('₱99/month'));
      expect(pro.isUnlimitedProducts, isFalse);
    });

    test('PREMIUM plan values match exact requirements', () {
      final premium = SubscriptionPlan.premium;
      expect(premium.id, equals('premium'));
      expect(premium.name, equals('Premium'));
      expect(premium.price, equals(199));
      expect(premium.maximumProducts, equals(-1));
      expect(premium.productPromotionLimit, equals(3));
      expect(premium.featuredProducts, equals(3));
      expect(premium.advancedAnalytics, isTrue);
      expect(premium.priorityListing, isTrue);
      expect(premium.premiumBadge, isTrue);
      expect(premium.prioritySupport, isTrue);
      expect(premium.display, equals('⭐ PREMIUM'));
      expect(premium.label, equals('Best for Growing Sellers'));
      expect(premium.sellerBadge, equals('⭐ Premium Seller'));
      expect(premium.formattedPrice, equals('₱199/month'));
      expect(premium.isUnlimitedProducts, isTrue);
    });
  });

  group('SubscriptionService Logic and Limits', () {
    late SubscriptionService service;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      service = SubscriptionService();
      await service.init();
    });

    test('Initial default plan is Free', () {
      expect(service.currentPlan.id, equals('free'));
      expect(service.getProductLimit(), equals(10));
      expect(service.getPromotionLimit(), equals(0));
      expect(service.getFeaturedProductLimit(), equals(0));
      expect(service.canAddProduct(5), isTrue);
      expect(service.canAddProduct(10), isFalse);
      expect(service.canAddProduct(11), isFalse);
      expect(service.canPromoteProduct(), isFalse);
      expect(service.canFeatureProduct(), isFalse);
    });

    test('Upgrading to Pro enforces 50 product limit and 1 promo / 1 featured', () async {
      await service.subscribeToPlan(SubscriptionPlan.pro);

      expect(service.currentPlan.id, equals('pro'));
      expect(service.getProductLimit(), equals(50));
      expect(service.getPromotionLimit(), equals(1));
      expect(service.getFeaturedProductLimit(), equals(1));
      expect(service.hasAdvancedAnalytics(), isTrue);
      expect(service.canUsePriorityListing(), isTrue);
      expect(service.hasPremiumBadge(), isFalse);
      expect(service.hasPrioritySupport(), isTrue);
      expect(service.getSellerBadge(), equals('🌿 Pro Seller'));

      expect(service.canAddProduct(49), isTrue);
      expect(service.canAddProduct(50), isFalse);

      // Promotion usage
      expect(service.canPromoteProduct(), isTrue);
      final promoSuccess = await service.usePromotion();
      expect(promoSuccess, isTrue);
      expect(service.promotionsUsed, equals(1));
      expect(service.canPromoteProduct(), isFalse);
      expect(await service.usePromotion(), isFalse);

      // Featured product usage
      expect(service.canFeatureProduct(), isTrue);
      final featureSuccess = await service.useFeaturedProduct();
      expect(featureSuccess, isTrue);
      expect(service.featuredProductsUsed, equals(1));
      expect(service.canFeatureProduct(), isFalse);
      expect(await service.useFeaturedProduct(), isFalse);
    });

    test('Upgrading to Premium allows unlimited products and 3 promos / 3 featured', () async {
      await service.subscribeToPlan(SubscriptionPlan.premium);

      expect(service.currentPlan.id, equals('premium'));
      expect(service.getProductLimit(), equals(-1));
      expect(service.canAddProduct(1000), isTrue);
      expect(service.hasPremiumBadge(), isTrue);
      expect(service.getSellerBadge(), equals('⭐ Premium Seller'));

      // Use 3 promotions
      expect(service.canPromoteProduct(), isTrue);
      await service.usePromotion();
      await service.usePromotion();
      await service.usePromotion();
      expect(service.promotionsUsed, equals(3));
      expect(service.canPromoteProduct(), isFalse);

      // Use 3 featured products
      expect(service.canFeatureProduct(), isTrue);
      await service.useFeaturedProduct();
      await service.useFeaturedProduct();
      await service.useFeaturedProduct();
      expect(service.featuredProductsUsed, equals(3));
      expect(service.canFeatureProduct(), isFalse);
    });

    test('Local Storage restores subscription across app restarts', () async {
      await service.subscribeToPlan(SubscriptionPlan.pro);
      await service.usePromotion();

      // Create new service instance reading from SharedPreferences
      final reloadedService = SubscriptionService();
      await reloadedService.init();

      expect(reloadedService.currentPlan.id, equals('pro'));
      expect(reloadedService.promotionsUsed, equals(1));
      expect(reloadedService.status, equals('ACTIVE'));
    });
  });
}
