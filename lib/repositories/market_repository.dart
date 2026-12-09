import '../services/api_service.dart';

/// What the farmer receives after the BagsakAni commission.
class CommissionPreview {
  final double amount;

  /// e.g. 0.05 for 5%.
  final double rate;
  final double commission;
  final double youReceive;

  const CommissionPreview({
    required this.amount,
    required this.rate,
    required this.commission,
    required this.youReceive,
  });

  factory CommissionPreview.fromJson(Map<String, dynamic> json) {
    double d(dynamic v) => double.tryParse(v.toString()) ?? 0;
    var rate = d(json['rate']);
    if (rate > 1) rate = rate / 100; // the server may send 5 or 0.05
    return CommissionPreview(
      amount: d(json['amount']),
      rate: rate,
      commission: d(json['commission']),
      youReceive: d(json['you_receive']),
    );
  }

  /// "5%"
  String get ratePercent {
    final p = rate * 100;
    return p == p.roundToDouble() ? '${p.round()}%' : '${p.toStringAsFixed(1)}%';
  }
}

/// Marketplace money and matching calls.
///
/// STUB until the backend `market` work ships
/// GET /api/market/commission-preview/?amount= -> {amount, rate, commission,
/// you_receive}. Returns null when it is not available: the screen then
/// leaves the line out rather than computing a rate the server may not use.
class MarketRepository {
  MarketRepository({ApiService? api}) : _api = api;
  final ApiService? _api;

  Future<CommissionPreview?> commissionPreview(double amount) async {
    if (amount <= 0) return null;
    try {
      final response = await (_api ?? ApiService())
          .get('/api/market/commission-preview/', queryParams: {'amount': amount.toStringAsFixed(2)});
      if (response is! Map) return null;
      return CommissionPreview.fromJson(Map<String, dynamic>.from(response));
    } on ApiException {
      return null;
    }
  }
}

final MarketRepository marketRepository = MarketRepository();
