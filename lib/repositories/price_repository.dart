import '../services/api_service.dart';

/// DA market price and the suggested farm price for one commodity.
class PriceHint {
  final double? daLow;
  final double? daHigh;
  final String? daUnit;

  /// Date of the DA report the price comes from.
  final DateTime? daDate;
  final double? suggestedLow;
  final double? suggestedHigh;

  /// A legal ceiling (SRP or calamity price freeze), when one applies.
  final double? ceiling;

  /// True when today's DA data was not available and an older day is shown.
  final bool stale;

  const PriceHint({
    this.daLow,
    this.daHigh,
    this.daUnit,
    this.daDate,
    this.suggestedLow,
    this.suggestedHigh,
    this.ceiling,
    this.stale = false,
  });

  bool get hasDaPrice => daLow != null || daHigh != null;
  bool get hasSuggestion => suggestedLow != null || suggestedHigh != null;

  factory PriceHint.fromJson(Map<String, dynamic> json) {
    double? d(dynamic v) => v == null ? null : double.tryParse(v.toString());
    final da = json['da_retail'] is Map ? Map<String, dynamic>.from(json['da_retail'] as Map) : const <String, dynamic>{};
    final s = json['suggested_farm_price'] is Map
        ? Map<String, dynamic>.from(json['suggested_farm_price'] as Map)
        : const <String, dynamic>{};
    final ceiling = json['ceiling'];
    return PriceHint(
      daLow: d(da['low']),
      daHigh: d(da['high']),
      daUnit: da['unit']?.toString(),
      daDate: da['date'] == null ? null : DateTime.tryParse(da['date'].toString()),
      suggestedLow: d(s['low']),
      suggestedHigh: d(s['high']),
      ceiling: ceiling is Map ? d(ceiling['price'] ?? ceiling['amount']) : d(ceiling),
      stale: json['stale'] == true,
    );
  }
}

/// DA prices. STUB until the backend `prices` app ships
/// GET /api/prices/<code>/ -> {da_retail:{low,high,unit,date},
/// suggested_farm_price:{low,high}, ceiling, stale}. Returns null when the
/// server has no price (or the endpoint is not live yet): the screen then
/// shows no hint rather than a guessed one.
class PriceRepository {
  PriceRepository({ApiService? api}) : _api = api;
  final ApiService? _api;

  Future<PriceHint?> hintFor(String commodityCode) async {
    try {
      final response = await (_api ?? ApiService()).get('/api/prices/$commodityCode/');
      if (response is! Map) return null;
      final hint = PriceHint.fromJson(Map<String, dynamic>.from(response));
      return hint.hasDaPrice || hint.hasSuggestion || hint.ceiling != null ? hint : null;
    } on ApiException {
      return null;
    }
  }
}

final PriceRepository priceRepository = PriceRepository();
