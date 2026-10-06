import 'product.dart';

/// Response of `POST /api/products/{id}/freshness-check/`.
///
/// Every value here was decided and stored by Django; the app only displays
/// it. It describes visible appearance, never whether food is safe to eat.
class FreshnessCheckResult {
  final bool success;
  final String freshnessStatus;
  final bool aiVerified;
  final bool aiVerificationActive;
  final int? freshnessScore;
  final double? aiConfidence;
  final DateTime? aiVerifiedAt;
  final DateTime? aiVerificationExpiresAt;
  final String detectedProduct;
  final List<String> visibleIndicators;
  final String message;
  final String disclaimer;

  /// What the AI saw: `fresh`, `moderately_fresh`, `not_fresh` or
  /// `uncertain`. Empty from an older backend; [freshnessStatus] still applies.
  final String freshnessResult;

  /// Whether a recognizable product was found. A scan that found none never
  /// reaches this class — it arrives as a `PRODUCT_UNDETECTED` error.
  final bool productDetected;

  /// Confidence as a whole percent, as the backend rounded it.
  final int? confidencePercent;

  /// The AI's own short explanation of the photo.
  final String assessment;

  /// Rough AI estimate such as "1-2 days"; never a verified harvest date.
  final String? estimatedHarvestAge;

  /// The backend's freshness percentage and its label ("75%", "Fresh") for a
  /// confident result. Null for an uncertain or unusable-photo result.
  final int? freshnessPercentage;
  final String? freshnessLabel;
  final String? freshnessLevel;

  /// The refreshed product, when the server returned it.
  final Product? product;

  /// Signed proof of a confident scan of a photo that is not saved yet (Add
  /// Product). Sent back when publishing with that same cover photo; the
  /// backend alone decides whether it applies. Null for an uncertain result.
  final String? scanToken;

  const FreshnessCheckResult({
    required this.success,
    required this.freshnessStatus,
    required this.aiVerified,
    required this.aiVerificationActive,
    required this.message,
    this.freshnessScore,
    this.aiConfidence,
    this.aiVerifiedAt,
    this.aiVerificationExpiresAt,
    this.detectedProduct = '',
    this.visibleIndicators = const [],
    this.disclaimer = '',
    this.freshnessResult = '',
    this.productDetected = true,
    this.confidencePercent,
    this.assessment = '',
    this.estimatedHarvestAge,
    this.freshnessPercentage,
    this.freshnessLabel,
    this.freshnessLevel,
    this.product,
    this.scanToken,
  });

  /// Confidence to show, as a percent: the backend's rounded value, or the
  /// 0-1 [aiConfidence] from an older backend.
  int? get displayConfidence =>
      confidencePercent ?? (aiConfidence != null ? (aiConfidence! * 100).round() : null);

  /// Same rule as [Product.hasActiveFreshVerification].
  bool get isVerifiedNow {
    final expires = aiVerificationExpiresAt;
    return aiVerified &&
        freshnessStatus == 'FRESH' &&
        expires != null &&
        DateTime.now().isBefore(expires);
  }

  factory FreshnessCheckResult.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(dynamic value) =>
        value != null ? DateTime.tryParse(value.toString()) : null;

    final indicators = <String>[];
    if (json['visible_indicators'] is List) {
      for (final item in json['visible_indicators'] as List) {
        final text = item?.toString().trim() ?? '';
        if (text.isNotEmpty) indicators.add(text);
      }
    }

    return FreshnessCheckResult(
      success: json['success'] as bool? ?? false,
      freshnessStatus: json['freshness_status']?.toString() ?? 'PENDING',
      aiVerified: json['ai_verified'] as bool? ?? false,
      aiVerificationActive: json['ai_verification_active'] as bool? ?? false,
      freshnessScore: json['freshness_score'] != null
          ? int.tryParse(json['freshness_score'].toString())
          : null,
      aiConfidence: json['ai_confidence'] != null
          ? double.tryParse(json['ai_confidence'].toString())
          : null,
      aiVerifiedAt: parseDate(json['ai_verified_at']),
      aiVerificationExpiresAt: parseDate(json['ai_verification_expires_at']),
      detectedProduct: (json['product_name'] ?? json['detected_product'])?.toString() ?? '',
      visibleIndicators: indicators,
      message: json['message']?.toString() ?? '',
      disclaimer: json['disclaimer']?.toString() ?? '',
      freshnessResult: json['freshness_result']?.toString() ?? '',
      productDetected: json['product_detected'] as bool? ?? true,
      confidencePercent: json['confidence'] != null
          ? num.tryParse(json['confidence'].toString())?.round()
          : null,
      assessment: json['assessment']?.toString().trim() ?? '',
      estimatedHarvestAge: (json['estimated_harvest_age']?.toString().trim().isNotEmpty ?? false)
          ? json['estimated_harvest_age'].toString().trim()
          : null,
      freshnessPercentage: json['freshness_percentage'] != null
          ? num.tryParse(json['freshness_percentage'].toString())?.round()
          : null,
      freshnessLabel: (json['freshness_label']?.toString().isNotEmpty ?? false)
          ? json['freshness_label'].toString()
          : null,
      freshnessLevel: json['freshness_level']?.toString(),
      product: json['product'] is Map<String, dynamic>
          ? Product.fromJson(json['product'] as Map<String, dynamic>)
          : null,
      scanToken: (json['scan_token']?.toString().isNotEmpty ?? false)
          ? json['scan_token'].toString()
          : null,
    );
  }
}
