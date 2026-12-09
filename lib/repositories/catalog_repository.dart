import '../models/commodity.dart';
import '../services/api_service.dart';

/// The standard catalogue. WIRED: GET /api/catalog/commodities/ (built in the
/// backend `catalog` app). Kept in memory for the session; the list changes
/// rarely.
class CatalogRepository {
  CatalogRepository({ApiService? api}) : _api = api;

  final ApiService? _api;
  List<Commodity>? _cache;

  Future<List<Commodity>> commodities({bool refresh = false}) async {
    if (!refresh && _cache != null) return _cache!;
    final response = await (_api ?? ApiService()).get('/api/catalog/commodities/');
    final list = response is Map ? (response['results'] ?? const []) : response;
    _cache = [
      for (final item in (list as List)) Commodity.fromJson(Map<String, dynamic>.from(item as Map)),
    ];
    return _cache!;
  }
}

final CatalogRepository catalogRepository = CatalogRepository();
