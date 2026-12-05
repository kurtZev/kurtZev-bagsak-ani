/// One version of the BagsakAni Seller Agreement, as published by the server.
class SellerAgreement {
  final int id;
  final String version;
  final String title;
  final DateTime? effectiveDate;
  final String summaryOfChanges;
  final String content;
  final List<AgreementSection> sections;

  const SellerAgreement({
    required this.id,
    required this.version,
    required this.title,
    required this.effectiveDate,
    required this.summaryOfChanges,
    required this.content,
    required this.sections,
  });

  factory SellerAgreement.fromJson(Map<String, dynamic> json) => SellerAgreement(
        id: (json['id'] as num?)?.toInt() ?? 0,
        version: json['version']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        effectiveDate: DateTime.tryParse(json['effective_date']?.toString() ?? ''),
        summaryOfChanges: json['summary_of_changes']?.toString() ?? '',
        content: json['content']?.toString() ?? '',
        sections: [
          for (final s in (json['sections'] as List? ?? const []))
            if (s is Map)
              AgreementSection(
                heading: s['heading']?.toString() ?? '',
                body: s['body']?.toString() ?? '',
              ),
        ],
      );
}

class AgreementSection {
  final String heading;
  final String body;

  const AgreementSection({required this.heading, required this.body});
}

/// Whether the signed-in seller may sell under the agreement in force.
class AgreementStatus {
  final String? currentVersion;
  final String? requiredVersion;
  final bool hasAcceptedCurrent;
  final bool acceptanceRequired;
  final String? acceptedVersion;

  /// Acceptance time as the server wrote it in Philippine time.
  final DateTime? acceptedAt;

  const AgreementStatus({
    this.currentVersion,
    this.requiredVersion,
    this.hasAcceptedCurrent = false,
    this.acceptanceRequired = false,
    this.acceptedVersion,
    this.acceptedAt,
  });

  factory AgreementStatus.fromJson(Map<String, dynamic> json) => AgreementStatus(
        currentVersion: json['current_version']?.toString(),
        requiredVersion: json['required_version']?.toString(),
        hasAcceptedCurrent: json['has_accepted_current'] == true,
        acceptanceRequired: json['acceptance_required'] == true,
        acceptedVersion: json['accepted_version']?.toString(),
        acceptedAt: DateTime.tryParse(json['accepted_at']?.toString() ?? ''),
      );
}

class AgreementState {
  final SellerAgreement? agreement;
  final AgreementStatus status;

  const AgreementState({required this.agreement, required this.status});
}
