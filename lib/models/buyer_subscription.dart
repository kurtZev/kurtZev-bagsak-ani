/// Buyer subscription data as reported by the Django backend
/// (`/api/subscriptions/buyer/`).
///
/// Every value here is parsed from a server response — plans, prices,
/// benefits, status and dates are never defined in the app.
library;

DateTime? _date(dynamic value) => value == null ? null : DateTime.tryParse(value.toString());

double _money(dynamic value) => double.tryParse(value?.toString() ?? '') ?? 0;

String? _text(dynamic value) {
  final text = value?.toString().trim();
  return (text == null || text.isEmpty) ? null : text;
}

/// A plan buyers can hold, configured by an administrator.
class BuyerPlan {
  final int id;
  final String code;
  final String name;
  final String description;
  final double price;

  /// Length of one paid term; null for the free plan.
  final int? durationDays;
  final bool isFree;
  final List<String> benefits;
  final String? badge;

  /// What this plan's card offers, decided by the server:
  /// CURRENT, PENDING, SUBSCRIBE, UPGRADE or UNAVAILABLE.
  final String action;

  const BuyerPlan({
    required this.id,
    required this.code,
    required this.name,
    this.description = '',
    required this.price,
    this.durationDays,
    required this.isFree,
    this.benefits = const [],
    this.badge,
    this.action = actionUnavailable,
  });

  static const String actionCurrent = 'CURRENT';
  static const String actionPending = 'PENDING';
  static const String actionSubscribe = 'SUBSCRIBE';
  static const String actionUpgrade = 'UPGRADE';
  static const String actionUnavailable = 'UNAVAILABLE';

  bool get canRequest => action == actionSubscribe || action == actionUpgrade;

  factory BuyerPlan.fromJson(Map<String, dynamic> json) {
    final benefits = json['benefits'];
    return BuyerPlan(
      id: int.tryParse(json['id']?.toString() ?? '') ?? 0,
      code: json['code']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      price: _money(json['price']),
      durationDays: int.tryParse(json['duration_days']?.toString() ?? ''),
      isFree: json['is_free'] == true,
      benefits: benefits is List ? benefits.map((b) => b.toString()).toList() : const [],
      badge: _text(json['badge']),
      action: (json['action'] ?? actionUnavailable).toString().toUpperCase(),
    );
  }

  /// "₱49" or "₱49.50".
  String get priceLabel {
    final whole = price == price.roundToDouble();
    return '₱${whole ? price.toStringAsFixed(0) : price.toStringAsFixed(2)}';
  }

  /// "/ month", "/ 3 months", "/ 14 days" or "forever".
  String get termLabel {
    final days = durationDays;
    if (isFree || days == null || days <= 0) return 'forever';
    if (days % 30 == 0) {
      final months = days ~/ 30;
      return months == 1 ? '/ month' : '/ $months months';
    }
    return days == 1 ? '/ day' : '/ $days days';
  }
}

/// A buyer's request for a paid plan, as the server reports it.
class BuyerSubscriptionRequest {
  final int id;
  final int planId;
  final String planName;
  final double price;
  final String status;
  final String paymentReference;
  final bool hasReceipt;
  final DateTime? submittedAt;
  final DateTime? reviewedAt;
  final String? rejectionReason;
  final DateTime? expiresAt;

  const BuyerSubscriptionRequest({
    required this.id,
    required this.planId,
    required this.planName,
    required this.price,
    required this.status,
    this.paymentReference = '',
    this.hasReceipt = false,
    this.submittedAt,
    this.reviewedAt,
    this.rejectionReason,
    this.expiresAt,
  });

  static BuyerSubscriptionRequest? tryParse(dynamic json) {
    if (json is! Map<String, dynamic>) return null;
    return BuyerSubscriptionRequest(
      id: int.tryParse(json['id']?.toString() ?? '') ?? 0,
      planId: int.tryParse(json['plan_id']?.toString() ?? '') ?? 0,
      planName: json['plan_name']?.toString() ?? '',
      price: _money(json['price']),
      status: (json['status'] ?? '').toString().toUpperCase(),
      paymentReference: json['payment_reference']?.toString() ?? '',
      hasReceipt: json['has_receipt'] == true,
      submittedAt: _date(json['submitted_at']),
      reviewedAt: _date(json['reviewed_at']),
      rejectionReason: _text(json['rejection_reason']),
      expiresAt: _date(json['expires_at']),
    );
  }
}

/// Where subscription payments go. Always the backend's current setting.
class SubscriptionPaymentAccount {
  final String provider;
  final String accountName;
  final String accountNumber;
  final String? instructions;

  /// The admin-uploaded GCash QR image, when there is one.
  final String? qrUrl;

  const SubscriptionPaymentAccount({
    required this.provider,
    required this.accountName,
    required this.accountNumber,
    this.instructions,
    this.qrUrl,
  });

  static SubscriptionPaymentAccount? tryParse(dynamic json) {
    if (json is! Map<String, dynamic>) return null;
    final number = json['account_number']?.toString() ?? '';
    final name = json['account_name']?.toString() ?? '';
    if (number.isEmpty || name.isEmpty) return null;
    return SubscriptionPaymentAccount(
      provider: _text(json['provider']) ?? 'GCash',
      accountName: name,
      accountNumber: number,
      instructions: _text(json['instructions']),
      qrUrl: _text(json['qr_url']),
    );
  }
}

/// The whole buyer subscription page state, computed on the server.
class BuyerSubscriptionState {
  static const String statusNone = 'NONE';
  static const String statusPending = 'PENDING';
  static const String statusActive = 'ACTIVE';
  static const String statusRejected = 'REJECTED';
  static const String statusExpired = 'EXPIRED';
  static const String statusCancelled = 'CANCELLED';

  final String status;
  final bool isActive;
  final BuyerPlan? currentPlan;

  /// The plan named by the stored subscription (e.g. the one that expired).
  final BuyerPlan? subscriptionPlan;
  final DateTime? expiresAt;
  final DateTime? lastEndDate;
  final String? badge;
  final BuyerSubscriptionRequest? pendingRequest;
  final BuyerSubscriptionRequest? latestRequest;
  final String? rejectionReason;
  final List<BuyerPlan> plans;
  final SubscriptionPaymentAccount? paymentAccount;

  const BuyerSubscriptionState({
    this.status = statusNone,
    this.isActive = false,
    this.currentPlan,
    this.subscriptionPlan,
    this.expiresAt,
    this.lastEndDate,
    this.badge,
    this.pendingRequest,
    this.latestRequest,
    this.rejectionReason,
    this.plans = const [],
    this.paymentAccount,
  });

  factory BuyerSubscriptionState.fromJson(Map<String, dynamic> json) {
    final plans = json['plans'];
    final sub = json['subscription'];
    final expiresAt = _date(json['expires_at']);
    // Active needs the server's flag and an expiry; anything less is not active.
    final isActive = json['is_active'] == true && expiresAt != null;
    return BuyerSubscriptionState(
      status: (json['status'] ?? statusNone).toString().toUpperCase(),
      isActive: isActive,
      currentPlan: json['current_plan'] is Map<String, dynamic>
          ? BuyerPlan.fromJson(json['current_plan'] as Map<String, dynamic>)
          : null,
      subscriptionPlan: sub is Map<String, dynamic> && sub['plan'] is Map<String, dynamic>
          ? BuyerPlan.fromJson(sub['plan'] as Map<String, dynamic>)
          : null,
      expiresAt: isActive ? expiresAt : null,
      lastEndDate: sub is Map<String, dynamic> ? _date(sub['end_date']) : null,
      badge: isActive ? _text(json['badge']) : null,
      pendingRequest: BuyerSubscriptionRequest.tryParse(json['pending_request']),
      latestRequest: BuyerSubscriptionRequest.tryParse(json['latest_request']),
      rejectionReason: _text(json['rejection_reason']),
      plans: plans is List
          ? plans.whereType<Map<String, dynamic>>().map(BuyerPlan.fromJson).toList()
          : const [],
      paymentAccount: SubscriptionPaymentAccount.tryParse(json['payment_account']),
    );
  }
}
