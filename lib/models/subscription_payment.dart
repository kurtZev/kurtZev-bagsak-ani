/// GCash subscription payments for the seller Pro / Premium plans, as the
/// Django backend reports them. Nothing here is ever built on the device:
/// the receiving account, the prices and every status come from the server.
library;

import 'package:bagsak_ani/localization/l10n.dart';

String? _text(dynamic value) {
  final text = value?.toString().trim();
  return (text == null || text.isEmpty) ? null : text;
}

DateTime? _date(dynamic value) => value == null ? null : DateTime.tryParse(value.toString());

double? _amount(dynamic value) => value == null ? null : double.tryParse(value.toString());

/// `/api/subscriptions/payment-settings/` — where to send a subscription
/// payment. Read on every payment screen, so an account the admin changes
/// shows up without an app update.
class SubscriptionPaymentSettings {
  final bool gcashEnabled;
  final String? accountName;
  final String? accountNumber;
  final String? qrUrl;
  final String? instructions;
  final double? proPrice;
  final double? premiumPrice;

  const SubscriptionPaymentSettings({
    required this.gcashEnabled,
    this.accountName,
    this.accountNumber,
    this.qrUrl,
    this.instructions,
    this.proPrice,
    this.premiumPrice,
  });

  /// Payments can be taken only with the switch on and a full account.
  bool get isAvailable => gcashEnabled && accountName != null && accountNumber != null;

  /// The server's price for [planId] ('pro' / 'premium'), or null.
  double? priceFor(String planId) => switch (planId) {
        'pro' => proPrice,
        'premium' => premiumPrice,
        _ => null,
      };

  factory SubscriptionPaymentSettings.fromJson(Map<String, dynamic> json) {
    return SubscriptionPaymentSettings(
      gcashEnabled: json['gcash_enabled'] == true,
      accountName: _text(json['gcash_account_name']),
      accountNumber: _text(json['gcash_number']),
      qrUrl: _text(json['gcash_qr_url']),
      instructions: _text(json['payment_instructions']),
      proPrice: _amount(json['pro_price']),
      premiumPrice: _amount(json['premium_price']),
    );
  }
}

/// One subscription payment from `/api/subscriptions/requests/`, kept for
/// the user's history whether it was approved, rejected or withdrawn.
class SubscriptionPayment {
  // Payment verification, set only by an admin's review.
  static const String paymentPending = 'PENDING';
  static const String paymentVerified = 'VERIFIED';
  static const String paymentRejected = 'REJECTED';
  static const String paymentCancelled = 'CANCELLED';

  final int id;
  final String planId;
  final String planName;
  final double price;
  final double? amountPaid;
  final bool amountMatches;
  final String status;
  final String paymentStatus;
  final String paymentMethod;
  final String? reference;
  final DateTime? paymentDate;
  final DateTime? submittedAt;
  final DateTime? reviewedAt;
  final String? rejectionReason;
  final bool hasReceipt;
  final String? paidToAccountName;
  final String? paidToAccountNumber;

  const SubscriptionPayment({
    required this.id,
    required this.planId,
    required this.planName,
    required this.price,
    required this.status,
    required this.paymentStatus,
    this.amountPaid,
    this.amountMatches = false,
    this.paymentMethod = 'GCASH',
    this.reference,
    this.paymentDate,
    this.submittedAt,
    this.reviewedAt,
    this.rejectionReason,
    this.hasReceipt = false,
    this.paidToAccountName,
    this.paidToAccountNumber,
  });

  static SubscriptionPayment? tryParse(dynamic json) {
    if (json is! Map<String, dynamic>) return null;
    final id = int.tryParse(json['id']?.toString() ?? '');
    if (id == null) return null;
    return SubscriptionPayment(
      id: id,
      planId: (json['plan_id'] ?? json['plan'] ?? '').toString(),
      planName: _text(json['plan_name']) ?? '',
      price: _amount(json['price']) ?? 0,
      amountPaid: _amount(json['amount_paid']),
      amountMatches: json['amount_matches'] == true,
      status: (json['status'] ?? '').toString().toUpperCase(),
      paymentStatus: (json['payment_status'] ?? paymentPending).toString().toUpperCase(),
      paymentMethod: _text(json['payment_method']) ?? 'GCASH',
      reference: _text(json['payment_reference']),
      paymentDate: _date(json['payment_date']),
      submittedAt: _date(json['submitted_at']),
      reviewedAt: _date(json['reviewed_at']),
      rejectionReason: _text(json['rejection_reason']),
      hasReceipt: json['has_receipt'] == true,
      paidToAccountName: _text(json['paid_to_account_name']),
      paidToAccountNumber: _text(json['paid_to_account_number']),
    );
  }

  /// "GCash" for display.
  String get methodLabel => paymentMethod.toUpperCase() == 'GCASH' ? 'GCash' : paymentMethod;

  /// The status line shown to the user.
  String get statusLabel {
    if (status == 'APPROVED' || paymentStatus == paymentVerified) return l10n.approved;
    if (status == 'REJECTED' || paymentStatus == paymentRejected) return l10n.rejected;
    if (status == 'CANCELLED' || paymentStatus == paymentCancelled) return l10n.withdrawn;
    return l10n.pendingVerification;
  }
}
