import '../services/api_service.dart';

/// The buyer's SmartPath Women membership as BagsakAni knows it.
///
/// GET/POST/DELETE /api/market/women/ ->
/// {linked, active, package, senior_or_pwd, discount_percent, wowfund_percent}
class WomenRepository {
  WomenRepository({ApiService? api}) : _api = api;
  final ApiService? _api;
  ApiService get _a => _api ?? ApiService();

  Map<String, dynamic>? _last;

  /// Her membership; null when the server cannot be reached.
  Future<Map<String, dynamic>?> status({bool fresh = false}) async {
    try {
      final r = await _a.get(fresh ? '/api/market/women/?fresh=1' : '/api/market/women/');
      if (r is Map) _last = Map<String, dynamic>.from(r);
      return _last;
    } on ApiException {
      return _last;
    }
  }

  /// Links her account with the one-time code from the SmartPath Women app.
  /// Throws [ApiException] with the server's reason when refused.
  Future<Map<String, dynamic>> link(String code) async {
    final r = await _a.post('/api/market/women/', body: {'code': code.trim()});
    _last = Map<String, dynamic>.from(r as Map);
    return _last!;
  }

  Future<void> unlink() async {
    await _a.delete('/api/market/women/');
    _last = {'linked': false, 'active': false};
  }

  /// The discount at checkout: 0 unless her membership is active.
  Future<double> discountPercent() async {
    final s = await status();
    if (s == null || s['active'] != true) return 0;
    return double.tryParse('${s['discount_percent']}') ?? 0;
  }
}

final WomenRepository womenRepository = WomenRepository();
