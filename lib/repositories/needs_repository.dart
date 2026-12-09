import '../services/api_service.dart';

/// One thing a buyer needs ("20 kg rice every Monday"). The matcher looks
/// for farmers who can supply it.
class BuyerNeed {
  final int? id;
  final String commodityCode;
  final double quantity;
  final String unit;

  /// ONCE, DAILY or WEEKLY.
  final String frequency;
  final DateTime? neededBy;

  /// OPEN, PARTIAL, MATCHED, CLOSED (server words).
  final String status;

  const BuyerNeed({
    this.id,
    required this.commodityCode,
    required this.quantity,
    required this.unit,
    this.frequency = 'ONCE',
    this.neededBy,
    this.status = 'OPEN',
  });

  factory BuyerNeed.fromJson(Map<String, dynamic> json) {
    final commodity = json['commodity'];
    return BuyerNeed(
      id: int.tryParse('${json['id']}'),
      commodityCode: commodity is Map
          ? commodity['code'].toString()
          : (json['commodity_code'] ?? commodity ?? '').toString(),
      quantity: double.tryParse('${json['quantity']}') ?? 0,
      unit: (json['unit'] ?? 'kg').toString(),
      frequency: (json['frequency'] ?? 'ONCE').toString(),
      neededBy: json['needed_by'] == null ? null : DateTime.tryParse(json['needed_by'].toString()),
      status: (json['status'] ?? 'OPEN').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'commodity_code': commodityCode,
        'quantity': quantity.toStringAsFixed(2),
        'unit': unit,
        'frequency': frequency,
        if (neededBy != null) 'needed_by': neededBy!.toUtc().toIso8601String(),
      };
}

/// Buyer needs. STUB: the backend matching work is being built in parallel;
/// the paths below are the planned ones and stage 2 confirms them:
///   GET  /api/market/needs/        -> [BuyerNeed] (or {results: [...]})
///   POST /api/market/needs/        <- BuyerNeed.toJson()
/// Errors are passed on so the screen can say "could not load", never
/// pretend there are no needs.
class NeedsRepository {
  NeedsRepository({ApiService? api}) : _api = api;
  final ApiService? _api;

  Future<List<BuyerNeed>> myNeeds() async {
    final response = await (_api ?? ApiService()).get('/api/market/needs/');
    final list = response is Map ? (response['results'] ?? const []) : response;
    return [for (final item in (list as List)) BuyerNeed.fromJson(Map<String, dynamic>.from(item as Map))];
  }

  Future<void> add(BuyerNeed need) async {
    await (_api ?? ApiService()).post('/api/market/needs/', body: need.toJson());
  }
}

final NeedsRepository needsRepository = NeedsRepository();
