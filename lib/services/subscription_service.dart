import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/subscription_plan.dart';
import 'api_service.dart';

export '../models/subscription_plan.dart';

/// Service mirroring the BagSakAni seller subscription held by the Django
/// backend (`/api/subscriptions/`).
///
/// The backend is the only authority on paid access. Submitting a Pro or
/// Premium request never unlocks anything here: the app shows the plan as
/// active only when the server reports an admin-approved, unexpired
/// subscription. Nothing about the plan is persisted locally, so editing
/// device storage cannot grant Pro either — and every paid API is re-checked
/// on the server regardless.
class SubscriptionService extends ChangeNotifier {
  static final SubscriptionService _instance = SubscriptionService._internal();
  factory SubscriptionService() => _instance;
  static SubscriptionService get instance => _instance;

  SubscriptionService._internal() : _api = ApiService() {
    init();
  }

  /// A standalone instance talking to [api], for tests.
  @visibleForTesting
  SubscriptionService.withApi(ApiService api) : _api = api;

  final ApiService _api;

  // Display states reported by the backend.
  static const String statusFree = 'FREE';
  static const String statusPending = 'PENDING';
  static const String statusActive = 'ACTIVE';
  static const String statusRejected = 'REJECTED';
  static const String statusExpired = 'EXPIRED';
  static const String statusCancelled = 'CANCELLED';

  // Plan keys older builds cached in SharedPreferences. They are cleared on
  // start-up and never read: local storage must not carry plan authority.
  static const List<String> _legacyCacheKeys = [
    'subscription_plan',
    'subscription_status',
    'subscription_start_date',
    'subscription_end_date',
    'promotions_used',
    'featured_products_used',
    'usage_period_start',
  ];

  // State — only ever filled from a backend response.
  SubscriptionPlan _currentPlan = SubscriptionPlan.free;
  SubscriptionPlan _statusPlan = SubscriptionPlan.free;
  SubscriptionPlan? _pendingPlan;
  String _status = statusFree;
  bool _isActive = false;
  DateTime? _startDate;
  DateTime? _endDate;
  DateTime? _submittedAt;
  String? _rejectionReason;
  int _promotionsUsed = 0;
  int _featuredProductsUsed = 0;
  DateTime? _usagePeriodStart;
  bool _isInitialized = false;

  // Getters

  /// The plan whose benefits apply right now. Free unless an admin-approved
  /// paid plan is active — never the plan that is merely pending.
  SubscriptionPlan get currentPlan {
    _checkAndHandleExpiration();
    return _currentPlan;
  }

  /// FREE, PENDING, ACTIVE, REJECTED, EXPIRED or CANCELLED.
  String get status {
    _checkAndHandleExpiration();
    return _status;
  }

  /// The plan [status] refers to: the active plan, or the requested plan
  /// while pending / after rejection, or the plan that expired.
  SubscriptionPlan get statusPlan => _statusPlan;

  /// A paid plan requested and awaiting admin review (also set when an active
  /// subscriber asks to upgrade or renew).
  SubscriptionPlan? get pendingPlan => _pendingPlan;

  bool get isPending => status == statusPending;
  bool get isRejected => status == statusRejected;
  bool get isExpired => status == statusExpired;
  String? get rejectionReason => _rejectionReason;
  DateTime? get submittedAt => _submittedAt;
  DateTime? get startDate => _startDate;
  DateTime? get endDate => _endDate;
  DateTime? get expiresAt => _endDate;
  int get promotionsUsed => _promotionsUsed;
  int get featuredProductsUsed => _featuredProductsUsed;
  DateTime? get usagePeriodStart => _usagePeriodStart;
  bool get isInitialized => _isInitialized;

  /// Starts from Free and asks the backend for the real subscription.
  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in _legacyCacheKeys) {
        await prefs.remove(key);
      }
    } catch (_) {}

    _isInitialized = true;
    notifyListeners();

    // Background sync with Django backend
    await syncWithBackend();
  }

  /// Re-reads the subscription from the backend. Call after login, when the
  /// subscription page opens, after submitting a request and on profile
  /// refresh. Returns true when the backend answered.
  Future<bool> syncWithBackend() async {
    try {
      final response = await _api.get('/api/subscriptions/current/');
      if (response is Map<String, dynamic>) {
        applyBackendState(response);
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Alias of [syncWithBackend] for call sites that read better this way.
  Future<bool> refreshSubscription() => syncWithBackend();

  /// Updates local state from a `/api/subscriptions/current/`-shaped payload.
  @visibleForTesting
  void applyBackendState(Map<String, dynamic> data) {
    final sub = data['subscription'] is Map<String, dynamic>
        ? data['subscription'] as Map<String, dynamic>
        : const <String, dynamic>{};

    _isActive = data['is_active'] == true;
    _status = (data['status'] ?? statusFree).toString().toUpperCase();
    _statusPlan = SubscriptionPlan.getById(data['plan']?.toString());
    _endDate = _parseDate(data['expires_at']);

    final activePlan = SubscriptionPlan.getById(
      (data['active_plan'] ?? sub['effective_plan_id'])?.toString(),
    );
    // Paid benefits need the server's is_active flag, a paid plan and an
    // expiry. Anything less falls back to Free.
    _currentPlan = _isActive && activePlan.id != SubscriptionPlan.free.id && _endDate != null
        ? activePlan
        : SubscriptionPlan.free;
    if (_currentPlan.id == SubscriptionPlan.free.id) {
      _isActive = false;
    }

    final pending = data['pending_request'];
    _pendingPlan = pending is Map<String, dynamic>
        ? SubscriptionPlan.getById(pending['plan']?.toString())
        : null;
    _submittedAt = _parseDate(data['submitted_at']) ??
        (pending is Map<String, dynamic> ? _parseDate(pending['submitted_at']) : null);

    final reason = data['rejection_reason']?.toString().trim();
    _rejectionReason = (reason == null || reason.isEmpty) ? null : reason;

    _startDate = _parseDate(sub['start_date']);
    _usagePeriodStart = _parseDate(sub['usage_period_start']);
    _promotionsUsed = _parseInt(sub['promotions_used']);
    _featuredProductsUsed = _parseInt(sub['featured_products_used']);

    _checkAndHandleExpiration(notify: false);
    notifyListeners();
  }

  /// Forgets the signed-in user's subscription (on logout).
  void reset() {
    _currentPlan = SubscriptionPlan.free;
    _statusPlan = SubscriptionPlan.free;
    _pendingPlan = null;
    _status = statusFree;
    _isActive = false;
    _startDate = null;
    _endDate = null;
    _submittedAt = null;
    _rejectionReason = null;
    _promotionsUsed = 0;
    _featuredProductsUsed = 0;
    _usagePeriodStart = null;
    notifyListeners();
  }

  static DateTime? _parseDate(dynamic value) =>
      value == null ? null : DateTime.tryParse(value.toString());

  static int _parseInt(dynamic value) =>
      value is int ? value : int.tryParse(value?.toString() ?? '') ?? 0;

  /// Locks the plan locally the moment its expiry passes. This can only ever
  /// remove access; it never extends or grants it.
  void _checkAndHandleExpiration({bool notify = true}) {
    if (_isActive && _endDate != null && !DateTime.now().isBefore(_endDate!)) {
      _isActive = false;
      _statusPlan = _currentPlan;
      _currentPlan = SubscriptionPlan.free;
      _status = statusExpired;
      if (notify) {
        Future.microtask(notifyListeners);
      }
    }
  }

  SubscriptionPlan getCurrentPlan() => currentPlan;

  // ============================================================
  // PRO ACCESS
  // ============================================================

  /// Plans that unlock the Pro features. Premium is a superset of Pro.
  static const Set<String> proPlanIds = {'pro', 'premium'};

  /// The single Pro check used across the app — no screen decides this for
  /// itself. Used for UI responsiveness only: the Django permissions remain
  /// the authority, so a stale local value can never actually grant access.
  bool get isPro {
    _checkAndHandleExpiration();
    return _isActive && proPlanIds.contains(_currentPlan.id);
  }

  /// True only for an admin-approved, active Premium plan.
  bool get isPremium {
    _checkAndHandleExpiration();
    return _isActive && _currentPlan.id == SubscriptionPlan.premium.id;
  }

  /// Re-reads the plan from the backend, then reports Pro state.
  ///
  /// Called when a Pro-gated screen opens so a subscription approved since the
  /// app started — or one that lapsed — is picked up without logging out.
  Future<bool> refreshProStatus() async {
    await syncWithBackend();
    return isPro;
  }

  /// True for the Free plan and for an approved, unexpired paid plan.
  bool isSubscriptionActive() {
    _checkAndHandleExpiration();
    return _currentPlan.id == SubscriptionPlan.free.id || _isActive;
  }

  /// Submits a subscription request to the backend.
  ///
  /// - Pro / Premium: creates a request that stays PENDING until an admin
  ///   approves it. No benefit is unlocked here.
  /// - Free: switches to the Free plan immediately.
  ///
  /// Returns the server's message. Throws [ApiException] when the request
  /// could not be submitted.
  Future<String> subscribeToPlan(
    SubscriptionPlan plan, {
    String? paymentMethod,
    String? paymentReference,
  }) async {
    final isFree = plan.id == SubscriptionPlan.free.id;
    if (isFree) {
      // Removing benefits is safe to show before the server confirms.
      _isActive = false;
      _currentPlan = SubscriptionPlan.free;
      notifyListeners();
    }

    try {
      final response = await _api.post(
        '/api/subscriptions/subscribe/',
        body: {
          'plan_id': plan.id,
          'payment_method': ?paymentMethod,
          if (paymentReference != null && paymentReference.isNotEmpty)
            'payment_reference': paymentReference,
        },
      );
      if (response is Map<String, dynamic>) {
        applyBackendState(response);
        return response['message']?.toString() ??
            (isFree
                ? 'Switched to Free plan!'
                : 'Subscription request submitted. Pending admin approval.');
      }
      return 'Subscription request submitted. Pending admin approval.';
    } finally {
      await syncWithBackend();
    }
  }

  /// Cancels the subscription (and any pending request) on the backend.
  Future<void> cancelSubscription() async {
    _isActive = false;
    _currentPlan = SubscriptionPlan.free;
    notifyListeners();

    try {
      await _api.post('/api/subscriptions/cancel/');
    } catch (_) {}
    await syncWithBackend();
  }

  int getProductLimit() => currentPlan.maximumProducts;
  int getPromotionLimit() => currentPlan.productPromotionLimit;
  int getFeaturedProductLimit() => currentPlan.featuredProducts;
  int getMaxImages() => currentPlan.maxImages;

  /// Client-side convenience only; the backend enforces the product limit.
  bool canAddProduct(int currentProductCount) {
    final plan = currentPlan;
    if (plan.isUnlimitedProducts) return true;
    return currentProductCount < plan.maximumProducts;
  }

  /// Client-side convenience only, for responsive UI (disabling the picker,
  /// showing the upgrade banner). The Django backend re-checks this against
  /// the seller's real subscription on every upload — a stale local value
  /// can never actually grant more photos than the plan allows.
  bool canAddImages(int currentImageCount, int additionalCount) {
    return currentImageCount + additionalCount <= currentPlan.maxImages;
  }

  bool canPromoteProduct() => _promotionsUsed < currentPlan.productPromotionLimit;

  bool canFeatureProduct() => _featuredProductsUsed < currentPlan.featuredProducts;

  /// Spends a promotion credit. Only the backend's answer counts.
  Future<bool> usePromotion() async {
    if (!canPromoteProduct()) return false;
    try {
      final response = await _api.post('/api/subscriptions/use-promotion/');
      if (response is Map<String, dynamic> && response['success'] == true) {
        _promotionsUsed = _parseInt(response['promotions_used']);
        notifyListeners();
        return true;
      }
    } catch (_) {
      await syncWithBackend();
    }
    return false;
  }

  /// Spends a featured-product credit. Only the backend's answer counts.
  Future<bool> useFeaturedProduct() async {
    if (!canFeatureProduct()) return false;
    try {
      final response = await _api.post('/api/subscriptions/use-featured/');
      if (response is Map<String, dynamic> && response['success'] == true) {
        _featuredProductsUsed = _parseInt(response['featured_products_used']);
        notifyListeners();
        return true;
      }
    } catch (_) {
      await syncWithBackend();
    }
    return false;
  }

  bool hasAdvancedAnalytics() => currentPlan.advancedAnalytics;

  bool canUsePriorityListing() => currentPlan.priorityListing;

  bool hasPremiumBadge() => currentPlan.premiumBadge;

  bool hasPrioritySupport() => currentPlan.prioritySupport;

  String getSellerBadge() => currentPlan.sellerBadge;
}

final SubscriptionService subscriptionService = SubscriptionService();
