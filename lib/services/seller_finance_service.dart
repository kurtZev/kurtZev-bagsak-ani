import '../models/seller_agreement.dart';
import '../models/seller_statement.dart';
import 'api_service.dart';

/// The Seller Agreement and the weekly Statement of Account.
///
/// Every figure comes from the server, which calculates it from completed
/// orders; the app only displays it. A refused selling action answers with
/// `error_code: SELLER_AGREEMENT_REQUIRED` (see `SellerAgreementGate`).
class SellerFinanceService {
  SellerFinanceService([ApiService? api]) : _api = api ?? apiService;

  final ApiService _api;

  static const String agreementRequiredCode = 'SELLER_AGREEMENT_REQUIRED';

  // ── Seller Agreement ──────────────────────────────────────────────────

  Future<AgreementState> currentAgreement() async {
    final data = _map(await _api.get('/api/seller-agreement/current/'));
    final agreement = data['agreement'];
    return AgreementState(
      agreement: agreement is Map ? SellerAgreement.fromJson(Map<String, dynamic>.from(agreement)) : null,
      status: AgreementStatus.fromJson(_map(data['status'])),
    );
  }

  Future<AgreementStatus> agreementStatus() async =>
      AgreementStatus.fromJson(_map(await _api.get('/api/seller-agreement/status/')));

  /// Records acceptance of [version]. The server refuses an outdated
  /// version (HTTP 409) and returns the first record on a repeat.
  Future<AgreementStatus> acceptAgreement(String version) async {
    final data = _map(await _api.post(
      '/api/seller-agreement/accept/',
      body: {'version': version, 'agreed': true},
    ));
    return AgreementStatus.fromJson(_map(data['status']));
  }

  // ── Statements ────────────────────────────────────────────────────────

  Future<StatementList> statements({int? year}) async {
    final data = _map(await _api.get('/api/statements/', queryParams: {'year': ?year}));
    return StatementList(
      currentWeek: data['current_week'] is Map
          ? SellerStatement.fromJson(Map<String, dynamic>.from(data['current_week']))
          : null,
      statements: [
        for (final row in (data['results'] as List? ?? const []))
          if (row is Map) SellerStatement.fromJson(Map<String, dynamic>.from(row)),
      ],
    );
  }

  Future<SellerStatement> statement(int id) async =>
      SellerStatement.fromJson(_map(await _api.get('/api/statements/$id/')));

  Future<SellerStatement> currentWeek() async =>
      SellerStatement.fromJson(_map(await _api.get('/api/statements/current/')));

  /// Sales, commission and earnings to date, as calculated by the server.
  Future<SellerEarningsSummary> summary() async =>
      SellerEarningsSummary.fromJson(_map(await _api.get('/api/statements/summary/')));

  /// A 5-minute link to the PDF that a browser can open (no token inside).
  Future<String> pdfLink(int id) async {
    final data = _map(await _api.post('/api/statements/$id/pdf-link/'));
    return data['url']?.toString() ?? '';
  }

  static Map<String, dynamic> _map(dynamic value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
}

final SellerFinanceService sellerFinanceService = SellerFinanceService();
