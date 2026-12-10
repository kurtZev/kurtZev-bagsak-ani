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

/// Whether the signed-in buyer is a farm's suki (repeat buyer; the farm then
/// pays a lower fee). From GET /api/market/suki/?seller_id=.
class SukiStatus {
  final bool isSuki;
  final int completedOrders;
  final int? ordersToGo;

  const SukiStatus({required this.isSuki, this.completedOrders = 0, this.ordersToGo});

  factory SukiStatus.fromJson(Map<String, dynamic> json) => SukiStatus(
        isSuki: json['is_suki'] == true,
        completedOrders: int.tryParse(json['completed_orders']?.toString() ?? '') ?? 0,
        ordersToGo: int.tryParse(json['orders_to_go']?.toString() ?? ''),
      );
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

  /// Null when not signed in, offline or unknown: the suki line is then left out.
  ///
  /// Suki is off (owner 2026-12-09: membership replaces it), so no request is
  /// made; the server still answers is_suki false for old app builds.
  Future<SukiStatus?> sukiStatus(int sellerId) async {
    if (!sukiEnabled || sellerId <= 0) return null;
    try {
      final response = await (_api ?? ApiService())
          .get('/api/market/suki/', queryParams: {'seller_id': '$sellerId'});
      if (response is! Map) return null;
      return SukiStatus.fromJson(Map<String, dynamic>.from(response));
    } catch (_) {
      return null;
    }
  }
}

/// Suki (a lower fee for repeat buyers) was removed by the owner on 2026-12-09.
const bool sukiEnabled = false;

final MarketRepository marketRepository = MarketRepository();
