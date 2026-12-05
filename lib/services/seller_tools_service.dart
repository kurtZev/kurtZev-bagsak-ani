import 'api_service.dart';

/// Calls for the seller tools added with the subscription plans. Every call is
/// authorized on the server; a refused call throws [ApiException] carrying the
/// backend's `error_code` (see `utils/subscription_errors.dart`).
class SellerToolsService {
  SellerToolsService([ApiService? api]) : _api = api ?? ApiService();

  final ApiService _api;

  // ── Analytics (basic for everyone, advanced for Pro/Premium) ──────────
  Future<Map<String, dynamic>> salesSummary() async =>
      _map(await _api.get('/api/analytics/sales-summary/'));

  Future<Map<String, dynamic>> storeAnalytics({int days = 30}) async =>
      _map(await _api.get('/api/analytics/store/', queryParams: {'days': days}));

  // ── Premium sales report ───────────────────────────────────────────────
  Future<Map<String, dynamic>> salesReportPreview({String? start, String? end}) async => _map(await _api.get(
        '/api/analytics/sales-report/',
        queryParams: {'export': 'json', 'start': ?start, 'end': ?end},
      ));

  /// A 5-minute signed download URL for the CSV (no access token inside).
  Future<String> salesReportDownloadUrl({String? start, String? end}) async {
    final data = _map(await _api.post(
      '/api/analytics/sales-report/link/',
      body: {'start': ?start, 'end': ?end},
    ));
    return data['url']?.toString() ?? '';
  }

  // ── Pro scheduled sales ────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> scheduledSales() async =>
      _list(await _api.get('/api/products/scheduled-sales/'));

  Future<List<Map<String, dynamic>>> scheduleSale({
    required List<int> productIds,
    double? salePrice,
    double? discountPercent,
    required DateTime startsAt,
    required DateTime endsAt,
  }) async =>
      _list(await _api.post('/api/products/scheduled-sales/', body: {
        'product_ids': productIds,
        if (salePrice != null) 'sale_price': salePrice.toStringAsFixed(2),
        if (discountPercent != null) 'discount_percent': discountPercent.toStringAsFixed(2),
        'starts_at': startsAt.toUtc().toIso8601String(),
        'ends_at': endsAt.toUtc().toIso8601String(),
      }));

  Future<void> cancelScheduledSale(int id) async => _api.delete('/api/products/scheduled-sales/$id/');

  // ── Premium locations ──────────────────────────────────────────────────
  Future<Map<String, dynamic>> myLocations() async => _map(await _api.get('/api/sellers/me/locations/'));

  Future<Map<String, dynamic>> addLocation(Map<String, dynamic> body) async =>
      _map(await _api.post('/api/sellers/me/locations/', body: body));

  Future<void> deleteLocation(int id) async => _api.delete('/api/sellers/me/locations/$id/');

  // ── Pro store customization ───────────────────────────────────────────
  Future<Map<String, dynamic>> updateStore(Map<String, dynamic> body) async =>
      _map(await _api.patch('/api/sellers/me/', body: body));

  Future<Map<String, dynamic>> myStore() async => _map(await _api.get('/api/sellers/me/'));

  // ── AI freshness history ──────────────────────────────────────────────
  Future<Map<String, dynamic>> freshnessHistory() async => _map(await _api.get('/api/products/freshness-scans/'));

  // ── Chat suggestions ──────────────────────────────────────────────────
  Future<List<String>> messageSuggestions({int? productId, int? conversationId}) async {
    final data = _map(await _api.get('/api/chat/suggestions/', queryParams: {
      'product_id': ?productId,
      'conversation_id': ?conversationId,
    }));
    final list = data['suggestions'];
    return list is List ? list.map((e) => e.toString()).toList() : const [];
  }

  static Map<String, dynamic> _map(dynamic value) =>
      value is Map<String, dynamic> ? value : <String, dynamic>{};

  static List<Map<String, dynamic>> _list(dynamic value) =>
      value is List ? value.whereType<Map<String, dynamic>>().toList() : const [];
}

final SellerToolsService sellerToolsService = SellerToolsService();
