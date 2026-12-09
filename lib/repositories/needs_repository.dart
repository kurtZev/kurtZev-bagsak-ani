import 'package:flutter/widgets.dart';

import '../services/api_service.dart';
import '../widgets/price_change_dialog.dart';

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

/// One farmer's offer on a buyer's need.
class MatchOffer {
  final int id;
  final String sellerName;
  final String productName;
  final double quantity;
  final double unitPrice;
  final String status;

  const MatchOffer({
    required this.id,
    required this.sellerName,
    required this.productName,
    required this.quantity,
    required this.unitPrice,
    required this.status,
  });

  factory MatchOffer.fromJson(Map<String, dynamic> json) => MatchOffer(
        id: int.tryParse('${json['id']}') ?? 0,
        sellerName: (json['seller_name'] ?? json['shop_name'] ?? '').toString(),
        productName: (json['product_name'] ?? '').toString(),
        quantity: double.tryParse('${json['quantity'] ?? 0}') ?? 0,
        unitPrice: double.tryParse('${json['unit_price'] ?? 0}') ?? 0,
        status: (json['status'] ?? '').toString(),
      );
}

class BuyerNeedDetail {
  final BuyerNeed need;
  final List<MatchOffer> offers;

  const BuyerNeedDetail({required this.need, required this.offers});

  factory BuyerNeedDetail.fromJson(Map<String, dynamic> json) => BuyerNeedDetail(
        need: BuyerNeed.fromJson(json),
        offers: [
          for (final o in (json['offers'] as List? ?? const []))
            if (o is Map) MatchOffer.fromJson(Map<String, dynamic>.from(o)),
        ],
      );
}

/// Buyer needs and farmer match offers (/api/matching/needs/).
class NeedsRepository {
  NeedsRepository({ApiService? api}) : _api = api;
  final ApiService? _api;

  Future<List<BuyerNeed>> myNeeds() async {
    final response = await (_api ?? ApiService()).get('/api/matching/needs/');
    final list = response is Map ? (response['results'] ?? const []) : response;
    return [for (final item in (list as List)) BuyerNeed.fromJson(Map<String, dynamic>.from(item as Map))];
  }

  Future<void> add(BuyerNeed need) async {
    await (_api ?? ApiService()).post('/api/matching/needs/', body: need.toJson());
  }

  Future<BuyerNeedDetail> needDetail(int needId) async {
    final response = await (_api ?? ApiService()).get('/api/matching/needs/$needId/');
    return BuyerNeedDetail.fromJson(Map<String, dynamic>.from(response as Map));
  }

  /// POST /api/matching/needs/{needId}/decide/
  ///
  /// Accepts (or cancels) matched offers on a buyer need. Throws
  /// [ApiException] with 409 `PRICE_CHANGED` when a farmer raised their price
  /// after accepting the offer; pass [seenPrices] (`{offerId: newPrice}`) on
  /// retry after the buyer confirms.
  Future<Map<String, dynamic>> decide({
    required int needId,
    required String choice,
    required String transactionMethod,
    Map<String, String>? seenPrices,
    Map<String, dynamic>? extra,
  }) async {
    final body = <String, dynamic>{
      'choice': choice,
      'transaction_method': transactionMethod,
      if (seenPrices != null && seenPrices.isNotEmpty) 'seen_prices': seenPrices,
      ...?extra,
    };
    final response = await (_api ?? ApiService()).post(
      '/api/matching/needs/$needId/decide/',
      body: body,
    );
    return response is Map ? Map<String, dynamic>.from(response) : const {};
  }

  /// Calls [decide] and, if the server answers 409 `PRICE_CHANGED`, asks the
  /// buyer via [showPriceChangeDialog] before resending with `seen_prices`.
  /// Returns null if the buyer cancels.
  Future<Map<String, dynamic>?> decideWithPriceConfirm(
    BuildContext context, {
    required int needId,
    required String choice,
    required String transactionMethod,
    Map<String, dynamic>? extra,
  }) async {
    final seenPrices = <String, String>{};
    while (true) {
      try {
        return await decide(
          needId: needId,
          choice: choice,
          transactionMethod: transactionMethod,
          seenPrices: seenPrices.isEmpty ? null : seenPrices,
          extra: extra,
        );
      } on ApiException catch (e) {
        final changedLines = PriceChangeLine.fromApiException(e);
        if (changedLines == null || !context.mounted) rethrow;
        final confirmed = await showPriceChangeDialog(context, changedLines);
        if (!confirmed) return null;
        for (final line in changedLines) {
          if (line.offerId != null) {
            seenPrices['${line.offerId}'] = line.rawNewUnitPrice;
          }
        }
      }
    }
  }
}

final NeedsRepository needsRepository = NeedsRepository();
