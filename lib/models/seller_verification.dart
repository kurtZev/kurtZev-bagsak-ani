/// The seller identity verification as the backend reports it
/// (`GET /api/seller-verification/status/`).
///
/// Every value comes from the server. Nothing here is decided by the app:
/// "Verified Seller" is shown only when an admin approved the verification.
class SellerVerificationState {
  static const String notStarted = 'NOT_STARTED';
  static const String inProgress = 'IN_PROGRESS';
  static const String pendingReview = 'PENDING_ADMIN_REVIEW';
  static const String resubmissionRequired = 'RESUBMISSION_REQUIRED';
  static const String approved = 'APPROVED';
  static const String rejected = 'REJECTED';

  static const String stepDocument = 'DOCUMENT';
  static const String stepSelfie = 'SELFIE';
  static const String stepMobile = 'MOBILE';
  static const String stepReview = 'REVIEW';

  final String status;
  final bool isSeller;
  final bool identityVerified;
  final bool serviceAvailable;
  final bool smsAvailable;
  final List<SupportedIdDocument> supportedDocuments;
  final VerificationRecord? verification;

  const SellerVerificationState({
    required this.status,
    this.isSeller = false,
    this.identityVerified = false,
    this.serviceAvailable = false,
    this.smsAvailable = false,
    this.supportedDocuments = const [],
    this.verification,
  });

  factory SellerVerificationState.fromJson(Map<String, dynamic> json) {
    final docs = json['supported_documents'];
    final record = json['verification'];
    return SellerVerificationState(
      status: json['status']?.toString() ?? notStarted,
      isSeller: json['is_seller'] == true,
      identityVerified: json['identity_verified'] == true,
      serviceAvailable: json['service_available'] == true,
      smsAvailable: json['sms_available'] == true,
      supportedDocuments: docs is List
          ? docs.whereType<Map>().map((d) => SupportedIdDocument.fromJson(Map<String, dynamic>.from(d))).toList()
          : const [],
      verification: record is Map ? VerificationRecord.fromJson(Map<String, dynamic>.from(record)) : null,
    );
  }

  bool get isApproved => status == approved && identityVerified;
  bool get isPending => status == pendingReview;
  bool get isRejected => status == rejected;
  bool get needsResubmission => status == resubmissionRequired;
  bool get isInProgress => status == inProgress;

  /// The step to continue with, while in progress.
  String? get currentStep => isInProgress ? verification?.currentStep : null;

  SupportedIdDocument? documentByCode(String? code) {
    for (final doc in supportedDocuments) {
      if (doc.code == code) return doc;
    }
    return null;
  }
}

class SupportedIdDocument {
  final String code;
  final String label;
  final bool hasBack;

  const SupportedIdDocument({required this.code, required this.label, this.hasBack = false});

  factory SupportedIdDocument.fromJson(Map<String, dynamic> json) => SupportedIdDocument(
        code: json['code']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
        hasBack: json['has_back'] == true,
      );
}

class VerificationRecord {
  final int id;
  final String status;
  final String currentStep;
  final String? documentType;
  final String? documentTypeLabel;
  final bool documentVerified;
  final bool faceMatchVerified;
  final bool livenessVerified;
  final bool mobileVerified;
  final String? documentOutcome;
  final String? selfieOutcome;
  final String mobileNumberMasked;
  final bool codeSent;
  final DateTime? codeExpiresAt;
  final DateTime? resendAvailableAt;
  final String? rejectionReason;
  final DateTime? submittedAt;
  final DateTime? reviewedAt;

  const VerificationRecord({
    required this.id,
    required this.status,
    required this.currentStep,
    this.documentType,
    this.documentTypeLabel,
    this.documentVerified = false,
    this.faceMatchVerified = false,
    this.livenessVerified = false,
    this.mobileVerified = false,
    this.documentOutcome,
    this.selfieOutcome,
    this.mobileNumberMasked = '',
    this.codeSent = false,
    this.codeExpiresAt,
    this.resendAvailableAt,
    this.rejectionReason,
    this.submittedAt,
    this.reviewedAt,
  });

  factory VerificationRecord.fromJson(Map<String, dynamic> json) {
    final document = json['document'] is Map ? Map<String, dynamic>.from(json['document']) : const {};
    final selfie = json['selfie'] is Map ? Map<String, dynamic>.from(json['selfie']) : const {};
    final mobile = json['mobile'] is Map ? Map<String, dynamic>.from(json['mobile']) : const {};
    String? text(dynamic v) => (v == null || v.toString().isEmpty) ? null : v.toString();
    return VerificationRecord(
      id: json['id'] is int ? json['id'] as int : int.tryParse('${json['id']}') ?? 0,
      status: json['status']?.toString() ?? '',
      currentStep: json['current_step']?.toString() ?? SellerVerificationState.stepDocument,
      documentType: text(json['document_type']),
      documentTypeLabel: text(json['document_type_label']),
      documentVerified: json['document_verified'] == true,
      faceMatchVerified: json['face_match_verified'] == true,
      livenessVerified: json['liveness_verified'] == true,
      mobileVerified: json['mobile_verified'] == true,
      documentOutcome: text(document['outcome']),
      selfieOutcome: text(selfie['outcome']),
      mobileNumberMasked: mobile['number_masked']?.toString() ?? '',
      codeSent: mobile['code_sent'] == true,
      codeExpiresAt: _date(mobile['code_expires_at']),
      resendAvailableAt: _date(mobile['resend_available_at']),
      rejectionReason: text(json['rejection_reason']),
      submittedAt: _date(json['submitted_at']),
      reviewedAt: _date(json['reviewed_at']),
    );
  }

  static DateTime? _date(dynamic value) => value == null ? null : DateTime.tryParse(value.toString());
}

/// What the backend said about one ID or selfie check.
class VerificationStepResult {
  final String outcome;
  final String message;
  final bool canContinue;

  const VerificationStepResult({required this.outcome, required this.message, required this.canContinue});

  factory VerificationStepResult.fromJson(Map<String, dynamic>? json) => VerificationStepResult(
        outcome: json?['outcome']?.toString() ?? '',
        message: json?['message']?.toString() ?? '',
        canContinue: json?['can_continue'] == true,
      );
}
