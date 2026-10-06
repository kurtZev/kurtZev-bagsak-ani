import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/subscription_service.dart';

/// Stands in for the Django API so the service can be driven through every
/// backend state without a network.
class FakeSubscriptionApi implements ApiService {
  Map<String, dynamic> current;
  final List<(String, dynamic)> posts = [];
  dynamic Function(String endpoint, dynamic body)? onPost;

  FakeSubscriptionApi([Map<String, dynamic>? current])
      : current = current ?? backendState();

  @override
  Future<dynamic> get(String endpoint, {Map<String, dynamic>? queryParams}) async =>
      current;

  @override
  Future<dynamic> post(
    String endpoint, {
    dynamic body,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    posts.add((endpoint, body));
    if (onPost != null) return onPost!(endpoint, body);
    return current;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Limits and features exactly as `subscriptions/plans.py` reports them.
const Map<String, Map<String, dynamic>> serverPlans = {
  'trial': {'max_products': 50, 'max_images_per_product': 3, 'ai_scans': 30, 'ai_scan_period_label': 'during the trial', 'max_locations': 0, 'promotions': 0, 'featured': 0},
  'free': {'max_products': 10, 'max_images_per_product': 3, 'ai_scans': 5, 'ai_scan_period_label': 'per month', 'max_locations': 0, 'promotions': 0, 'featured': 0},
  'pro': {'max_products': 50, 'max_images_per_product': 10, 'ai_scans': 30, 'ai_scan_period_label': 'per month', 'max_locations': 0, 'promotions': 1, 'featured': 1},
  'premium': {'max_products': 100, 'max_images_per_product': 20, 'ai_scans': 150, 'ai_scan_period_label': 'per 3 months', 'max_locations': 10, 'promotions': 3, 'featured': 3},
};

Map<String, bool> serverFeatures(String plan) {
  final paid = plan == 'pro' || plan == 'premium';
  return {
    'ai_freshness': true, // every plan includes AI Freshness Scans
    'basic_sales_summary': true,
    'promote': paid,
    'featured': paid,
    'advanced_analytics': paid,
    'priority_listing': paid,
    'priority_support': paid,
    'scheduled_sale': paid,
    'store_customization': paid,
    'multiple_locations': plan == 'premium',
    'sales_report': plan == 'premium',
  };
}

/// A `/api/subscriptions/current/` payload.
Map<String, dynamic> backendState({
  String status = 'FREE',
  String plan = 'free',
  bool isActive = false,
  String? activePlan,
  String? effectivePlan,
  DateTime? expiresAt,
  String? pendingPlan,
  String? rejectionReason,
  int promotionsUsed = 0,
  int featuredUsed = 0,
  int productsUsed = 0,
  int aiScansUsed = 0,
  String trialStatus = 'NOT_STARTED',
}) {
  final effective = effectivePlan ?? (isActive ? (activePlan ?? 'free') : 'free');
  final limits = serverPlans[effective]!;
  return {
    'effective_plan': effective,
    'trial': {'status': trialStatus, 'ends_at': null},
    'limits': limits,
    'usage': {
      'products': productsUsed,
      'ai_scans_used': aiScansUsed,
      'ai_scans_remaining': (limits['ai_scans'] as int) - aiScansUsed,
      'locations': 0,
      'promotions_used': promotionsUsed,
      'featured_used': featuredUsed,
    },
    'features': serverFeatures(effective),
    'subscription': {
      'plan_id': activePlan ?? 'free',
      'effective_plan_id': activePlan ?? 'free',
      'promotions_used': promotionsUsed,
      'featured_products_used': featuredUsed,
    },
    'plan': plan,
    'status': status,
    'is_active': isActive,
    'active_plan': activePlan ?? 'free',
    'expires_at': expiresAt?.toIso8601String(),
    'rejection_reason': rejectionReason,
    'pending_request': pendingPlan == null
        ? null
        : {'plan': pendingPlan, 'status': 'PENDING', 'submitted_at': DateTime.now().toIso8601String()},
  };
}

Map<String, dynamic> activeState(String plan, {String? pendingPlan, int promotionsUsed = 0}) =>
    backendState(
      status: 'ACTIVE',
      plan: plan,
      isActive: true,
      activePlan: plan,
      expiresAt: DateTime.now().add(const Duration(days: 30)),
      pendingPlan: pendingPlan,
      promotionsUsed: promotionsUsed,
    );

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
      expect(free.formattedPrice, equals('₱0'));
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
      expect(pro.display, equals('PRO'));
      expect(pro.label, equals('Most Popular'));
      expect(pro.sellerBadge, equals('Pro Seller'));
      expect(pro.formattedPrice, equals('₱99 / 1 month'));
      expect(pro.isUnlimitedProducts, isFalse);
    });

    test('PREMIUM plan values match exact requirements', () {
      final premium = SubscriptionPlan.premium;
      expect(premium.id, equals('premium'));
      expect(premium.name, equals('Premium'));
      expect(premium.price, equals(399));
      expect(premium.maximumProducts, equals(100));
      expect(premium.durationDays, equals(90));
      expect(premium.aiScans, equals(150));
      expect(premium.aiScanPeriod, equals('per 3 months'));
      expect(premium.maxLocations, equals(10));
      expect(premium.productPromotionLimit, equals(3));
      expect(premium.featuredProducts, equals(3));
      expect(premium.advancedAnalytics, isTrue);
      expect(premium.priorityListing, isTrue);
      expect(premium.premiumBadge, isTrue);
      expect(premium.prioritySupport, isTrue);
      expect(premium.display, equals('PREMIUM'));
      expect(premium.label, equals('Best for Growing Sellers'));
      expect(premium.sellerBadge, equals('Premium Seller'));
      expect(premium.formattedPrice, equals('₱399 / 3 months'));
      expect(premium.isUnlimitedProducts, isFalse);
    });
  });

  group('SubscriptionService reflects the backend', () {
    late FakeSubscriptionApi api;
    late SubscriptionService service;

    setUp(() async {
      api = FakeSubscriptionApi();
      service = SubscriptionService.withApi(api);
      await service.init();
    });

    test('Initial default plan is Free', () {
      expect(service.currentPlan.id, equals('free'));
      expect(service.status, equals('FREE'));
      expect(service.isPro, isFalse);
      expect(service.getProductLimit(), equals(10));
      expect(service.getPromotionLimit(), equals(0));
      expect(service.getFeaturedProductLimit(), equals(0));
      expect(service.canAddProduct(5), isTrue);
      expect(service.canAddProduct(10), isFalse);
      expect(service.canPromoteProduct(), isFalse);
      expect(service.canFeatureProduct(), isFalse);
    });

    test('Submitting Pro leaves the user on Free while PENDING', () async {
      api.onPost = (endpoint, body) {
        api.current = backendState(status: 'PENDING', plan: 'pro', pendingPlan: 'pro');
        return api.current;
      };

      await service.subscribeToPlan(SubscriptionPlan.pro, paymentMethod: 'GCASH');

      expect(api.posts.single.$1, '/api/subscriptions/subscribe/');
      expect((api.posts.single.$2 as Map)['plan_id'], 'pro');
      expect(service.status, 'PENDING');
      expect(service.isPending, isTrue);
      expect(service.statusPlan.id, 'pro');
      expect(service.pendingPlan?.id, 'pro');
      expect(service.isPro, isFalse);
      expect(service.currentPlan.id, 'free');
      expect(service.getProductLimit(), 10);
      expect(service.getMaxImages(), 3);
      expect(service.getSellerBadge(), 'Free Seller');
    });

    test('Pending Premium grants no Premium benefits', () {
      service.applyBackendState(
        backendState(status: 'PENDING', plan: 'premium', pendingPlan: 'premium'),
      );

      expect(service.isPro, isFalse);
      expect(service.isPremium, isFalse);
      expect(service.canAddProduct(1000), isFalse);
      expect(service.hasPremiumBadge(), isFalse);
    });

    test('A submit that fails keeps the user on Free and reports the error', () async {
      api.onPost = (_, _) => throw ApiException('Server unavailable');

      await expectLater(service.subscribeToPlan(SubscriptionPlan.pro), throwsA(isA<ApiException>()));
      expect(service.isPro, isFalse);
      expect(service.currentPlan.id, 'free');
    });

    test('Approved Pro enforces 50 products and 1 promo / 1 featured', () async {
      service.applyBackendState(activeState('pro'));

      expect(service.status, 'ACTIVE');
      expect(service.currentPlan.id, equals('pro'));
      expect(service.isPro, isTrue);
      expect(service.isPremium, isFalse);
      expect(service.getProductLimit(), equals(50));
      expect(service.getPromotionLimit(), equals(1));
      expect(service.getFeaturedProductLimit(), equals(1));
      expect(service.hasAdvancedAnalytics(), isTrue);
      expect(service.canUsePriorityListing(), isTrue);
      expect(service.hasPremiumBadge(), isFalse);
      expect(service.getSellerBadge(), equals('Pro Seller'));
      expect(service.canAddProduct(49), isTrue);
      expect(service.canAddProduct(50), isFalse);

      // Promoting a product asks the server, then re-reads the counts.
      api.onPost = (endpoint, _) {
        api.current = activeState('pro', promotionsUsed: 1);
        return {'ends_at': DateTime.now().add(const Duration(days: 7)).toIso8601String()};
      };
      await service.promoteProduct(7);
      expect(api.posts.last.$1, '/api/products/7/promote/');
      expect(service.promotionsUsed, equals(1));
      expect(service.canPromoteProduct(), isFalse);
    });

    test('A promotion refused by the backend surfaces its error code', () async {
      service.applyBackendState(activeState('pro'));
      api.onPost = (_, _) => throw ApiException(
            'You have used all product promotions for this period.',
            statusCode: 403,
            data: {'error_code': 'PROMOTION_LIMIT_REACHED'},
          );

      await expectLater(
        service.promoteProduct(7),
        throwsA(isA<ApiException>().having((e) => e.errorCode, 'errorCode', 'PROMOTION_LIMIT_REACHED')),
      );
    });

    test('Approved Premium allows 100 products and inherits Pro', () async {
      service.applyBackendState(activeState('premium'));

      expect(service.currentPlan.id, equals('premium'));
      expect(service.isPro, isTrue);
      expect(service.isPremium, isTrue);
      expect(service.getProductLimit(), equals(100));
      expect(service.canAddProduct(99), isTrue);
      expect(service.canAddProduct(100), isFalse);
      expect(service.hasFeature(PlanFeature.salesReport), isTrue);
      expect(service.locationLimit, 10);
      expect(service.hasPremiumBadge(), isTrue);
      expect(service.getSellerBadge(), equals('Premium Seller'));
    });

    test('Rejected request shows the reason and grants nothing', () {
      service.applyBackendState(backendState(
        status: 'REJECTED',
        plan: 'premium',
        rejectionReason: 'Payment reference not found.',
      ));

      expect(service.isRejected, isTrue);
      expect(service.statusPlan.id, 'premium');
      expect(service.rejectionReason, 'Payment reference not found.');
      expect(service.isPro, isFalse);
      expect(service.currentPlan.id, 'free');
    });

    test('Expired plan grants nothing', () {
      service.applyBackendState(backendState(status: 'EXPIRED', plan: 'pro'));

      expect(service.isExpired, isTrue);
      expect(service.isPro, isFalse);
      expect(service.currentPlan.id, 'free');
    });

    test('An active plan whose expiry passes locks locally without a sync', () {
      service.applyBackendState(backendState(
        status: 'ACTIVE',
        plan: 'pro',
        isActive: true,
        activePlan: 'pro',
        expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
      ));

      expect(service.isPro, isFalse);
      expect(service.status, 'EXPIRED');
      expect(service.currentPlan.id, 'free');
    });

    test('A paid plan is never active without is_active and an expiry', () {
      service.applyBackendState(backendState(status: 'ACTIVE', plan: 'pro', activePlan: 'pro'));
      expect(service.isPro, isFalse);

      service.applyBackendState(backendState(status: 'ACTIVE', plan: 'pro', isActive: true, activePlan: 'pro'));
      expect(service.isPro, isFalse);
    });

    test('Active Pro keeps Pro while a Premium upgrade is pending', () {
      service.applyBackendState(activeState('pro', pendingPlan: 'premium'));

      expect(service.currentPlan.id, 'pro');
      expect(service.isPremium, isFalse);
      expect(service.pendingPlan?.id, 'premium');
    });

    test('Approval is picked up on the next refresh', () async {
      api.current = backendState(status: 'PENDING', plan: 'pro', pendingPlan: 'pro');
      await service.refreshSubscription();
      expect(service.isPro, isFalse);

      api.current = activeState('pro');
      expect(await service.refreshProStatus(), isTrue);
    });

    test('Local storage never restores Pro across app restarts', () async {
      SharedPreferences.setMockInitialValues({
        'subscription_plan': 'premium',
        'subscription_status': 'ACTIVE',
        'subscription_end_date': DateTime.now().add(const Duration(days: 30)).toIso8601String(),
      });

      final reloaded = SubscriptionService.withApi(FakeSubscriptionApi());
      await reloaded.init();

      expect(reloaded.currentPlan.id, equals('free'));
      expect(reloaded.isPro, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('subscription_plan'), isNull);
    });

    test('Without a backend answer the app stays on Free', () async {
      final offline = FakeSubscriptionApi();
      final offlineService = SubscriptionService.withApi(offline);
      offline.current = {};
      await offlineService.init();

      expect(offlineService.isPro, isFalse);
    });

    test('Trial shows its limits and remaining AI scans from the server', () {
      service.applyBackendState(backendState(
        status: 'TRIAL',
        plan: 'trial',
        effectivePlan: 'trial',
        trialStatus: 'ACTIVE',
        productsUsed: 4,
      ));

      expect(service.isTrialActive, isTrue);
      expect(service.isPro, isFalse);
      expect(service.effectivePlan.id, 'trial');
      expect(service.productLimit, 50);
      expect(service.productsUsed, 4);
      expect(service.aiScansRemaining, 30);
      expect(service.hasFeature(PlanFeature.aiFreshness), isTrue);
      expect(service.hasFeature(PlanFeature.promote), isFalse);
    });

    test('A client-claimed paid effective plan without is_active is ignored', () {
      service.applyBackendState(backendState(status: 'PENDING', plan: 'premium', effectivePlan: 'premium'));

      expect(service.effectivePlan.id, 'free');
      expect(service.isPremium, isFalse);
      expect(service.hasFeature(PlanFeature.salesReport), isFalse);
      expect(service.productLimit, 10);
    });

    test('Logging out forgets the plan', () {
      service.applyBackendState(activeState('premium'));
      service.reset();

      expect(service.isPro, isFalse);
      expect(service.status, 'FREE');
    });
  });
}
