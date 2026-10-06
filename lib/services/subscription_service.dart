import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/subscription_payment.dart';
import '../models/subscription_plan.dart';
import 'api_service.dart';

export '../models/subscription_payment.dart';
export '../models/subscription_plan.dart';

/// Feature keys reported by the backend plan matrix (`subscriptions/plans.py`).
class PlanFeature {
  const PlanFeature._();

  static const String aiFreshness = 'ai_freshness';
  static const String promote = 'promote';
  static const String featured = 'featured';
  static const String advancedAnalytics = 'advanced_analytics';
  static const String priorityListing = 'priority_listing';
  static const String prioritySupport = 'priority_support';
  static const String scheduledSale = 'scheduled_sale';
  static const String storeCustomization = 'store_customization';
  static const String multipleLocations = 'multiple_locations';
  static const String salesReport = 'sales_report';
  static const String basicSalesSummary = 'basic_sales_summary';
}

/// Service mirroring the BagsakAni seller subscription held by the Django
/// backend (`/api/subscriptions/current/`).
///
/// The backend is the only authority on paid access, limits and usage.
/// Submitting a Pro or Premium request never unlocks anything here: the app
/// shows a plan as active only when the server reports an admin-approved,
/// unexpired subscription, and every limit shown ("Products: 42 / 50") is the
/// server's own count. Nothing is persisted locally, so editing device storage
/// cannot grant anything — and every gated API re-checks on the server anyway.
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
  static const String statusTrial = 'TRIAL';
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
  SubscriptionPlan _effectivePlan = SubscriptionPlan.free;
  SubscriptionPlan _statusPlan = SubscriptionPlan.free;
  SubscriptionPlan? _pendingPlan;
  SubscriptionPayment? _pendingPayment;
  DateTime? _approvedAt;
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
  bool _hasBackendState = false;

  // Trial
  String _trialStatus = 'NOT_STARTED';
  DateTime? _trialEndsAt;

  // Server-reported limits, usage and features.
  Map<String, dynamic> _limits = const {};
  Map<String, dynamic> _usage = const {};
  Map<String, bool> _features = const {};

  // The user's own GCash subscription payments, newest first.
  List<SubscriptionPayment> _payments = const [];

  // Getters

  /// The *paid* plan whose benefits apply right now. Free unless an
  /// admin-approved paid plan is active — never the plan that is merely
  /// pending, and never the trial.
  SubscriptionPlan get currentPlan {
    _checkAndHandleExpiration();
    return _currentPlan;
  }

  /// The plan whose limits apply right now: trial, free, pro or premium.
  SubscriptionPlan get effectivePlan {
    _checkAndHandleExpiration();
    return _effectivePlan;
  }

  /// FREE, TRIAL, PENDING, ACTIVE, REJECTED, EXPIRED or CANCELLED.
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

  /// The GCash payment awaiting admin verification, with its amount and
  /// reference, as the server reports it.
  SubscriptionPayment? get pendingPayment => _pendingPayment;

  /// When an admin approved the active paid plan.
  DateTime? get approvedAt => _isActive ? _approvedAt : null;

  bool get isPending => status == statusPending;
  bool get isRejected => status == statusRejected;
  bool get isExpired => status == statusExpired;
  bool get isTrialActive => _trialStatus == 'ACTIVE';
  bool get trialEnded => _trialStatus == 'EXPIRED';
  DateTime? get trialEndsAt => _trialEndsAt;
  String? get rejectionReason => _rejectionReason;

  /// Every GCash subscription payment this user made (rejected and withdrawn
  /// ones included), newest first, as last loaded from the backend.
  List<SubscriptionPayment> get payments => _payments;
  DateTime? get submittedAt => _submittedAt;
  DateTime? get startDate => _startDate;
  DateTime? get endDate => _endDate;
  DateTime? get expiresAt => _endDate;
  int get promotionsUsed => _promotionsUsed;
  int get featuredProductsUsed => _featuredProductsUsed;
  DateTime? get usagePeriodStart => _usagePeriodStart;
  bool get isInitialized => _isInitialized;

  /// True once the backend has reported this user's subscription. Until then
  /// the plan above is only the Free placeholder, not a confirmed Free plan.
  bool get hasBackendState => _hasBackendState;

  // ── Limits & usage (server counts) ────────────────────────────────────

  int get productLimit => _parseInt(_limits['max_products'], fallback: _effectivePlan.maximumProducts);
  int get productsUsed => _parseInt(_usage['products']);
  int get productsOverLimit => _parseInt(_usage['products_over_limit']);
  int get aiScanLimit => _parseInt(_limits['ai_scans'], fallback: _effectivePlan.aiScans);
  int get aiScansUsed => _parseInt(_usage['ai_scans_used']);
  int get aiScansRemaining => _parseInt(_usage['ai_scans_remaining']);
  DateTime? get aiScanPeriodEnd => _parseDate(_usage['ai_scan_period_end']);

  /// Extra scans beyond the plan allowance (granted by an admin), used once
  /// the plan's scans run out.
  int get aiScansBonus => _parseInt(_usage['ai_scans_bonus']);

  /// Scans the seller can still run: the plan's remaining scans plus bonus.
  int get aiScansAvailable => aiScansRemaining + aiScansBonus;

  /// "AI Freshness: 23 / 30 scans remaining".
  String get aiScanUsageLabel => 'AI Freshness: $aiScansRemaining / $aiScanLimit scans remaining'
      '${aiScansBonus > 0 ? ' (+$aiScansBonus bonus)' : ''}';

  /// What to say when the scans run out: when they renew, or which plan has more.
  String get aiScansExhaustedMessage {
    final used = 'You have used all $aiScanLimit AI Freshness Scans included in your '
        '${_effectivePlan.name} plan $aiScanPeriodLabel.';
    final renews = aiScanPeriodEnd;
    if (_effectivePlan.id == SubscriptionPlan.premium.id) {
      return renews == null ? used : '$used They renew with your next Premium term.';
    }
    if (_effectivePlan.id == SubscriptionPlan.pro.id) {
      return '$used Premium includes ${SubscriptionPlan.premium.aiScans} scans '
          '${SubscriptionPlan.premium.aiScanPeriod}.';
    }
    return '$used Pro includes ${SubscriptionPlan.pro.aiScans} scans ${SubscriptionPlan.pro.aiScanPeriod}.';
  }

  /// "per month", "per 3 months" or "during the trial", as the server says.
  String get aiScanPeriodLabel {
    final label = _limits['ai_scan_period_label'];
    return label is String && label.isNotEmpty ? label : _effectivePlan.aiScanPeriod;
  }
  int get locationLimit => _parseInt(_limits['max_locations'], fallback: _effectivePlan.maxLocations);
  int get locationsUsed => _parseInt(_usage['locations']);
  int get promotionLimit => _parseInt(_limits['promotions'], fallback: _effectivePlan.productPromotionLimit);
  int get featuredLimit => _parseInt(_limits['featured'], fallback: _effectivePlan.featuredProducts);

  /// Whether the backend says the current plan includes [feature]. A UI hint
  /// only — the matching API refuses the call on the server regardless.
  bool hasFeature(String feature) => _features[feature] ?? false;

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
    final expires = _parseDate(data['expires_at']);

    final activePlan = SubscriptionPlan.getById(
      (data['active_plan'] ?? sub['effective_plan_id'])?.toString(),
    );
    // Paid benefits need the server's is_active flag, a paid plan and an
    // expiry. Anything less falls back to Free.
    _currentPlan = _isActive && activePlan.isPaid && expires != null
        ? activePlan
        : SubscriptionPlan.free;
    if (!_currentPlan.isPaid) {
      _isActive = false;
    }
    _endDate = _isActive ? expires : null;

    _effectivePlan = SubscriptionPlan.getById(data['effective_plan']?.toString() ?? _currentPlan.id);
    if (_effectivePlan.isPaid && !_isActive) {
      // Never trust a paid effective plan without an active paid subscription.
      _effectivePlan = SubscriptionPlan.free;
    }

    final trial = data['trial'];
    if (trial is Map<String, dynamic>) {
      _trialStatus = (trial['status'] ?? 'NOT_STARTED').toString().toUpperCase();
      _trialEndsAt = _parseDate(trial['ends_at']);
    } else {
      _trialStatus = 'NOT_STARTED';
      _trialEndsAt = null;
    }

    _limits = data['limits'] is Map<String, dynamic> ? data['limits'] as Map<String, dynamic> : const {};
    _usage = data['usage'] is Map<String, dynamic> ? data['usage'] as Map<String, dynamic> : const {};
    final features = data['features'];
    _features = features is Map
        ? {for (final entry in features.entries) entry.key.toString(): entry.value == true}
        : const {};
    final claimedPaid = SubscriptionPlan.getById(data['effective_plan']?.toString()).isPaid;
    if (claimedPaid && !_isActive) {
      // Paid limits and features only ever accompany an active paid plan.
      _limits = const {};
      _features = const {};
    }

    final pending = data['pending_request'];
    _pendingPlan = pending is Map<String, dynamic>
        ? SubscriptionPlan.getById(pending['plan']?.toString())
        : null;
    _pendingPayment = SubscriptionPayment.tryParse(pending);
    _approvedAt = _parseDate(data['approved_at']);
    _submittedAt = _parseDate(data['submitted_at']) ??
        (pending is Map<String, dynamic> ? _parseDate(pending['submitted_at']) : null);

    final reason = data['rejection_reason']?.toString().trim();
    _rejectionReason = (reason == null || reason.isEmpty) ? null : reason;

    _startDate = _parseDate(sub['start_date']);
    _usagePeriodStart = _parseDate(sub['usage_period_start']);
    _promotionsUsed = _parseInt(_usage['promotions_used'] ?? sub['promotions_used']);
    _featuredProductsUsed = _parseInt(_usage['featured_used'] ?? sub['featured_products_used']);

    _checkAndHandleExpiration(notify: false);
    _hasBackendState = true;
    notifyListeners();
  }

  /// Forgets the signed-in user's subscription (on logout).
  void reset() {
    _currentPlan = SubscriptionPlan.free;
    _effectivePlan = SubscriptionPlan.free;
    _statusPlan = SubscriptionPlan.free;
    _pendingPlan = null;
    _pendingPayment = null;
    _approvedAt = null;
    _status = statusFree;
    _isActive = false;
    _startDate = null;
    _endDate = null;
    _submittedAt = null;
    _rejectionReason = null;
    _promotionsUsed = 0;
    _featuredProductsUsed = 0;
    _usagePeriodStart = null;
    _trialStatus = 'NOT_STARTED';
    _trialEndsAt = null;
    _limits = const {};
    _usage = const {};
    _features = const {};
    _payments = const [];
    _hasBackendState = false;
    notifyListeners();
  }

  static DateTime? _parseDate(dynamic value) =>
      value == null ? null : DateTime.tryParse(value.toString());

  static int _parseInt(dynamic value, {int fallback = 0}) {
    if (value is int) return value;
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  /// Locks paid features locally the moment the paid term passes. This can
  /// only ever remove access; it never extends or grants it.
  void _checkAndHandleExpiration({bool notify = true}) {
    if (_isActive && _endDate != null && !DateTime.now().isBefore(_endDate!)) {
      _isActive = false;
      _statusPlan = _currentPlan;
      _currentPlan = SubscriptionPlan.free;
      _effectivePlan = SubscriptionPlan.free;
      _features = {
        for (final entry in _features.entries)
          entry.key: entry.value && _openToAll.contains(entry.key),
      };
      _status = statusExpired;
      if (notify) {
        Future.microtask(notifyListeners);
      }
    }
  }

  static const Set<String> _openToAll = {
    PlanFeature.basicSalesSummary,
    'reminders',
    'new_harvest_alerts',
    'bulk_pricing',
    'preorders',
  };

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

  /// Submits a plan change to the backend.
  ///
  /// - Free: switches to the Free plan immediately.
  /// - Pro / Premium need a GCash payment: use [submitPayment]. The backend
  ///   refuses a paid plan sent through here without a receipt.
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

  // ============================================================
  // GCASH SUBSCRIPTION PAYMENTS
  // ============================================================

  /// The GCash account, QR, instructions and plan prices, read fresh from the
  /// backend every time (the admin can change them without an app update).
  /// Throws [ApiException] when they cannot be loaded.
  Future<SubscriptionPaymentSettings> fetchPaymentSettings() async {
    final response = await _api.get('/api/subscriptions/payment-settings/');
    if (response is Map<String, dynamic>) {
      return SubscriptionPaymentSettings.fromJson(response);
    }
    throw ApiException('Could not load the GCash payment details. Please try again.');
  }

  /// Sends a GCash payment for [plan]: the GCash reference number and the
  /// GCash receipt, both required. The plan stays
  /// PENDING — and no Pro or Premium benefit unlocks — until an admin verifies
  /// the payment and approves it. The server sets the price and every status.
  ///
  /// Returns the server's message. Throws [ApiException] (with `errorCode`)
  /// when refused.
  Future<String> submitPayment({
    required SubscriptionPlan plan,
    required Uint8List receiptBytes,
    required String receiptFileName,
    required String reference,
    required String amountPaid,
    required DateTime paymentDate,
    void Function(double progress)? onProgress,
  }) async {
    try {
      final response = await _api.multipartRequestMulti(
        method: 'POST',
        endpoint: '/api/subscriptions/subscribe/',
        fields: {
          'plan_id': plan.id,
          'payment_method': 'GCASH',
          'payment_reference': reference.trim(),
          'amount_paid': amountPaid.trim(),
          'payment_date': formatPaymentDate(paymentDate),
        },
        files: [
          MultipartFileData(field: 'receipt', bytes: receiptBytes, fileName: receiptFileName),
        ],
        onProgress: onProgress,
      );
      if (response is Map<String, dynamic>) {
        applyBackendState(response);
        return response['message']?.toString() ?? 'Payment submitted. Waiting for admin verification.';
      }
      return 'Payment submitted. Waiting for admin verification.';
    } finally {
      await syncWithBackend();
      await loadPaymentHistory();
    }
  }

  /// `yyyy-MM-dd`, the date format the backend expects.
  static String formatPaymentDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  /// Re-reads the user's payment history. Returns true when the backend answered.
  Future<bool> loadPaymentHistory() async {
    try {
      final response = await _api.get('/api/subscriptions/requests/');
      if (response is List) {
        applyPaymentHistory(response);
        return true;
      }
    } catch (_) {}
    return false;
  }

  @visibleForTesting
  void applyPaymentHistory(List<dynamic> rows) {
    _payments = List.unmodifiable(rows.map(SubscriptionPayment.tryParse).whereType<SubscriptionPayment>());
    notifyListeners();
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

  /// The active-listing limit of the plan that applies now (trial included).
  int getProductLimit() => productLimit;
  int getPromotionLimit() => promotionLimit;
  int getFeaturedProductLimit() => featuredLimit;
  int getMaxImages() =>
      _parseInt(_limits['max_images_per_product'], fallback: effectivePlan.maxImages);

  /// Client-side convenience only; the backend enforces the product limit
  /// and answers PRODUCT_LIMIT_REACHED past it.
  bool canAddProduct(int currentProductCount) {
    final limit = productLimit;
    if (limit < 0) return true;
    return currentProductCount < limit;
  }

  /// Client-side convenience only, for responsive UI (disabling the picker,
  /// showing the upgrade banner). The Django backend re-checks this against
  /// the seller's real subscription on every upload — a stale local value
  /// can never actually grant more photos than the plan allows.
  bool canAddImages(int currentImageCount, int additionalCount) {
    return currentImageCount + additionalCount <= getMaxImages();
  }

  bool canPromoteProduct() => hasFeature(PlanFeature.promote) && _promotionsUsed < promotionLimit;

  bool canFeatureProduct() => hasFeature(PlanFeature.featured) && _featuredProductsUsed < featuredLimit;

  /// Starts a 7-day promotion of [productId] on the server.
  /// Throws [ApiException] with the server's error code when refused.
  Future<Map<String, dynamic>> promoteProduct(int productId) => _placement(productId, 'promote');

  /// Starts a 7-day featured placement of [productId] on the server.
  Future<Map<String, dynamic>> featureProduct(int productId) => _placement(productId, 'feature');

  Future<Map<String, dynamic>> _placement(int productId, String kind) async {
    try {
      final response = await _api.post('/api/products/$productId/$kind/');
      return response is Map<String, dynamic> ? response : const {};
    } finally {
      await syncWithBackend();
    }
  }

  bool hasAdvancedAnalytics() => hasFeature(PlanFeature.advancedAnalytics);

  bool canUsePriorityListing() => hasFeature(PlanFeature.priorityListing);

  bool hasPremiumBadge() => isPremium;

  bool hasPrioritySupport() => hasFeature(PlanFeature.prioritySupport);

  String getSellerBadge() => effectivePlan.sellerBadge;
}

final SubscriptionService subscriptionService = SubscriptionService();
