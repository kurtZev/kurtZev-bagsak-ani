import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/subscription_plan.dart';
import 'api_service.dart';

export '../models/subscription_plan.dart';

/// Service managing the BagSakAni seller subscription state,
/// syncing with live Django backend `/api/subscriptions/` and local fallback cache.
class SubscriptionService extends ChangeNotifier {
  static final SubscriptionService _instance = SubscriptionService._internal();
  factory SubscriptionService() => _instance;
  static SubscriptionService get instance => _instance;

  SubscriptionService._internal() {
    init();
  }

  final ApiService _api = ApiService();

  // Storage Keys
  static const String _keyPlan = 'subscription_plan';
  static const String _keyStatus = 'subscription_status';
  static const String _keyStartDate = 'subscription_start_date';
  static const String _keyEndDate = 'subscription_end_date';
  static const String _keyPromotionsUsed = 'promotions_used';
  static const String _keyFeaturedProductsUsed = 'featured_products_used';
  static const String _keyUsagePeriodStart = 'usage_period_start';

  // State
  SubscriptionPlan _currentPlan = SubscriptionPlan.free;
  String _status = 'ACTIVE'; // 'ACTIVE', 'EXPIRED', 'CANCELLED'
  DateTime? _startDate;
  DateTime? _endDate;
  int _promotionsUsed = 0;
  int _featuredProductsUsed = 0;
  DateTime? _usagePeriodStart;
  bool _isInitialized = false;

  // Getters
  SubscriptionPlan get currentPlan => _currentPlan;
  String get status => _status;
  DateTime? get startDate => _startDate;
  DateTime? get endDate => _endDate;
  int get promotionsUsed => _promotionsUsed;
  int get featuredProductsUsed => _featuredProductsUsed;
  DateTime? get usagePeriodStart => _usagePeriodStart;
  bool get isInitialized => _isInitialized;

  /// Initializes the service and loads state from SharedPreferences and backend.
  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final planId = prefs.getString(_keyPlan);
      _status = prefs.getString(_keyStatus) ?? 'ACTIVE';

      final startStr = prefs.getString(_keyStartDate);
      if (startStr != null) {
        _startDate = DateTime.tryParse(startStr);
      }

      final endStr = prefs.getString(_keyEndDate);
      if (endStr != null) {
        _endDate = DateTime.tryParse(endStr);
      }

      final usagePeriodStr = prefs.getString(_keyUsagePeriodStart);
      if (usagePeriodStr != null) {
        _usagePeriodStart = DateTime.tryParse(usagePeriodStr);
      } else {
        _usagePeriodStart = _startDate ?? DateTime.now();
      }

      _promotionsUsed = prefs.getInt(_keyPromotionsUsed) ?? 0;
      _featuredProductsUsed = prefs.getInt(_keyFeaturedProductsUsed) ?? 0;

      if (planId != null) {
        _currentPlan = SubscriptionPlan.getById(planId);
      } else {
        _currentPlan = SubscriptionPlan.free;
      }

      _checkAndHandleExpiration();
      _checkAndResetMonthlyUsage();

      _isInitialized = true;
      notifyListeners();

      // Background sync with Django backend
      syncWithBackend();
    } catch (_) {
      _currentPlan = SubscriptionPlan.free;
      _status = 'ACTIVE';
      _isInitialized = true;
      notifyListeners();
    }
  }

  /// Syncs current subscription details with the live Django backend
  Future<void> syncWithBackend() async {
    try {
      final response = await _api.get('/api/subscriptions/current/');
      if (response is Map<String, dynamic> &&
          response['subscription'] is Map<String, dynamic>) {
        final sub = response['subscription'] as Map<String, dynamic>;
        final planId = sub['plan_id']?.toString() ?? 'free';
        _currentPlan = SubscriptionPlan.getById(planId);
        _status = sub['status']?.toString() ?? 'ACTIVE';
        _promotionsUsed = sub['promotions_used'] is int
            ? sub['promotions_used']
            : int.tryParse(sub['promotions_used']?.toString() ?? '') ?? 0;
        _featuredProductsUsed = sub['featured_products_used'] is int
            ? sub['featured_products_used']
            : int.tryParse(sub['featured_products_used']?.toString() ?? '') ??
                  0;

        if (sub['start_date'] != null) {
          _startDate = DateTime.tryParse(sub['start_date'].toString());
        }
        if (sub['end_date'] != null) {
          _endDate = DateTime.tryParse(sub['end_date'].toString());
        }

        await _saveToPrefs();
        notifyListeners();
      }
    } catch (_) {}
  }

  void _checkAndHandleExpiration() {
    if (_currentPlan.id != SubscriptionPlan.free.id && _endDate != null) {
      if (DateTime.now().isAfter(_endDate!)) {
        _status = 'EXPIRED';
        _currentPlan = SubscriptionPlan.free;
        _saveToPrefs();
      }
    }
  }

  void _checkAndResetMonthlyUsage() {
    final now = DateTime.now();
    if (_usagePeriodStart == null) {
      _usagePeriodStart = now;
      _saveToPrefs();
      return;
    }

    final diff = now.difference(_usagePeriodStart!);
    if (diff.inDays >= 30) {
      _promotionsUsed = 0;
      _featuredProductsUsed = 0;
      _usagePeriodStart = now;
      _saveToPrefs();
    }
  }

  Future<void> _saveToPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyPlan, _currentPlan.id);
      await prefs.setString(_keyStatus, _status);
      if (_startDate != null) {
        await prefs.setString(_keyStartDate, _startDate!.toIso8601String());
      } else {
        await prefs.remove(_keyStartDate);
      }
      if (_endDate != null) {
        await prefs.setString(_keyEndDate, _endDate!.toIso8601String());
      } else {
        await prefs.remove(_keyEndDate);
      }
      if (_usagePeriodStart != null) {
        await prefs.setString(
          _keyUsagePeriodStart,
          _usagePeriodStart!.toIso8601String(),
        );
      }
      await prefs.setInt(_keyPromotionsUsed, _promotionsUsed);
      await prefs.setInt(_keyFeaturedProductsUsed, _featuredProductsUsed);
    } catch (_) {}
  }

  SubscriptionPlan getCurrentPlan() {
    _checkAndHandleExpiration();
    return _currentPlan;
  }

  // ============================================================
  // PRO ACCESS
  // ============================================================

  /// Plans that unlock the Pro map features. Premium is a superset of Pro.
  static const Set<String> proPlanIds = {'pro', 'premium'};

  /// The single Pro check used across the app — no screen decides this for
  /// itself. Used for UI responsiveness only: the Django permissions remain
  /// the authority, so a stale local value can never actually grant access.
  bool get isPro {
    _checkAndHandleExpiration();
    if (!proPlanIds.contains(_currentPlan.id)) return false;
    if (_status != 'ACTIVE') return false;
    if (_endDate != null && !DateTime.now().isBefore(_endDate!)) return false;
    return true;
  }

  /// Re-reads the plan from the backend, then reports Pro state.
  ///
  /// Called when a Pro-gated screen opens so a subscription bought on another
  /// device — or one that lapsed since the app started — is picked up without
  /// the user having to log out.
  Future<bool> refreshProStatus() async {
    await syncWithBackend();
    return isPro;
  }

  bool isSubscriptionActive() {
    _checkAndHandleExpiration();
    if (_status != 'ACTIVE') return false;
    if (_currentPlan.id == SubscriptionPlan.free.id) return true;
    if (_endDate == null) return true;
    return DateTime.now().isBefore(_endDate!);
  }

  /// Subscribes or upgrades to a selected plan in backend & locally
  Future<void> subscribeToPlan(SubscriptionPlan plan) async {
    final now = DateTime.now();
    _currentPlan = plan;
    _status = 'ACTIVE';
    _startDate = now;
    _endDate = plan.id == SubscriptionPlan.free.id
        ? null
        : now.add(const Duration(days: 30));
    _promotionsUsed = 0;
    _featuredProductsUsed = 0;
    _usagePeriodStart = now;

    await _saveToPrefs();
    notifyListeners();

    try {
      await _api.post(
        '/api/subscriptions/subscribe/',
        body: {'plan_id': plan.id},
      );
      // Pull back the authoritative plan/expiry so Pro features unlock (or
      // stay locked, if the server rejected it) without a logout.
      await syncWithBackend();
    } catch (_) {}
  }

  /// Cancels an active subscription
  Future<void> cancelSubscription() async {
    _status = 'CANCELLED';
    await _saveToPrefs();
    notifyListeners();

    try {
      await _api.post('/api/subscriptions/cancel/');
      await syncWithBackend();
    } catch (_) {}
  }

  int getProductLimit() => _currentPlan.maximumProducts;
  int getPromotionLimit() => _currentPlan.productPromotionLimit;
  int getFeaturedProductLimit() => _currentPlan.featuredProducts;
  int getMaxImages() => _currentPlan.maxImages;

  bool canAddProduct(int currentProductCount) {
    _checkAndHandleExpiration();
    if (_currentPlan.isUnlimitedProducts) return true;
    return currentProductCount < _currentPlan.maximumProducts;
  }

  /// Client-side convenience only, for responsive UI (disabling the picker,
  /// showing the upgrade banner). The Django backend re-checks this against
  /// the seller's real subscription on every upload — a stale local value
  /// can never actually grant more photos than the plan allows.
  bool canAddImages(int currentImageCount, int additionalCount) {
    _checkAndHandleExpiration();
    return currentImageCount + additionalCount <= _currentPlan.maxImages;
  }

  bool canPromoteProduct() {
    _checkAndHandleExpiration();
    _checkAndResetMonthlyUsage();
    return _promotionsUsed < _currentPlan.productPromotionLimit;
  }

  bool canFeatureProduct() {
    _checkAndHandleExpiration();
    _checkAndResetMonthlyUsage();
    return _featuredProductsUsed < _currentPlan.featuredProducts;
  }

  Future<bool> usePromotion() async {
    if (canPromoteProduct()) {
      _promotionsUsed++;
      await _saveToPrefs();
      notifyListeners();

      try {
        await _api.post('/api/subscriptions/use-promotion/');
      } catch (_) {}
      return true;
    }
    return false;
  }

  Future<bool> useFeaturedProduct() async {
    if (canFeatureProduct()) {
      _featuredProductsUsed++;
      await _saveToPrefs();
      notifyListeners();

      try {
        await _api.post('/api/subscriptions/use-featured/');
      } catch (_) {}
      return true;
    }
    return false;
  }

  bool hasAdvancedAnalytics() {
    _checkAndHandleExpiration();
    return _currentPlan.advancedAnalytics;
  }

  bool canUsePriorityListing() {
    _checkAndHandleExpiration();
    return _currentPlan.priorityListing;
  }

  bool hasPremiumBadge() {
    _checkAndHandleExpiration();
    return _currentPlan.premiumBadge;
  }

  bool hasPrioritySupport() {
    _checkAndHandleExpiration();
    return _currentPlan.prioritySupport;
  }

  String getSellerBadge() {
    _checkAndHandleExpiration();
    return _currentPlan.sellerBadge;
  }
}

final SubscriptionService subscriptionService = SubscriptionService();
