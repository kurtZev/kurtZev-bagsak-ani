import 'dart:typed_data';

import '../services/api_service.dart';

double _d(Object? v) => double.tryParse('${v ?? ''}') ?? 0;

/// One change to a post's stock (`GET /api/farm/stock/<id>/`).
class StockChangeRow {
  const StockChangeRow({
    required this.id,
    required this.at,
    required this.change,
    required this.after,
    required this.reason,
    this.unit = '',
    this.variantLabel = '',
    this.note = '',
    this.orderNumber = '',
    this.walkInNumber = '',
    this.by = '',
  });

  final int id;
  final DateTime? at;
  final double change;
  final double after;
  final String reason;
  final String unit;
  final String variantLabel;
  final String note;
  final String orderNumber;
  final String walkInNumber;

  /// farmer | staff | buyer | bagsakani
  final String by;

  factory StockChangeRow.fromJson(Map<String, dynamic> j) => StockChangeRow(
        id: (j['id'] as num?)?.toInt() ?? 0,
        at: DateTime.tryParse('${j['at'] ?? ''}'),
        change: _d(j['change']),
        after: _d(j['after']),
        reason: '${j['reason'] ?? ''}',
        unit: '${j['unit'] ?? ''}',
        variantLabel: '${j['variant_label'] ?? ''}',
        note: '${j['note'] ?? ''}',
        orderNumber: '${j['order_number'] ?? ''}',
        walkInNumber: '${j['walk_in_number'] ?? ''}',
        by: '${j['by'] ?? ''}',
      );
}

class StockOption {
  const StockOption(this.id, this.label, this.stock);
  final int id;
  final String label;
  final double stock;
}

class StockSheet {
  const StockSheet({
    required this.productId,
    required this.name,
    required this.unit,
    required this.quantity,
    this.options = const [],
    this.history = const [],
  });

  final int productId;
  final String name;
  final String unit;
  final double quantity;
  final List<StockOption> options;
  final List<StockChangeRow> history;

  factory StockSheet.fromJson(Map<String, dynamic> j) => StockSheet(
        productId: (j['product_id'] as num?)?.toInt() ?? 0,
        name: '${j['product_name'] ?? ''}',
        unit: '${j['unit'] ?? ''}',
        quantity: _d(j['quantity']),
        options: [
          for (final v in (j['variants'] as List? ?? const []).whereType<Map>())
            StockOption((v['id'] as num?)?.toInt() ?? 0, '${v['label'] ?? ''}', _d(v['stock'])),
        ],
        history: [
          for (final r in (j['history'] as List? ?? const []).whereType<Map>())
            StockChangeRow.fromJson(Map<String, dynamic>.from(r)),
        ],
      );
}

class WalkInSale {
  const WalkInSale({
    required this.id,
    required this.number,
    required this.total,
    this.soldAt,
    this.buyerName = '',
    this.receiptText = '',
    this.lines = const [],
  });

  final int id;
  final String number;
  final double total;
  final DateTime? soldAt;
  final String buyerName;
  final String receiptText;
  final List<Map<String, dynamic>> lines;

  factory WalkInSale.fromJson(Map<String, dynamic> j) => WalkInSale(
        id: (j['id'] as num?)?.toInt() ?? 0,
        number: '${j['number'] ?? ''}',
        total: _d(j['total']),
        soldAt: DateTime.tryParse('${j['sold_at'] ?? ''}'),
        buyerName: '${j['buyer_name'] ?? ''}',
        receiptText: '${j['receipt_text'] ?? ''}',
        lines: [
          for (final l in (j['lines'] as List? ?? const []).whereType<Map>()) Map<String, dynamic>.from(l),
        ],
      );
}

class ExpenseRow {
  const ExpenseRow({
    required this.id,
    required this.category,
    required this.amount,
    this.spentOn,
    this.note = '',
    this.photoUrl = '',
  });

  final int id;
  final String category;
  final double amount;
  final DateTime? spentOn;
  final String note;
  final String photoUrl;

  factory ExpenseRow.fromJson(Map<String, dynamic> j) => ExpenseRow(
        id: (j['id'] as num?)?.toInt() ?? 0,
        category: '${j['category'] ?? 'other'}',
        amount: _d(j['amount']),
        spentOn: DateTime.tryParse('${j['spent_on'] ?? ''}'),
        note: '${j['note'] ?? ''}',
        photoUrl: '${j['photo_url'] ?? ''}',
      );
}

class MoneyBook {
  const MoneyBook({
    required this.month,
    this.onlineSales = 0,
    this.onlineOrders = 0,
    this.walkInSales = 0,
    this.walkInCount = 0,
    this.fees = 0,
    this.seat = 0,
    this.expenses = 0,
    this.profit = 0,
    this.byCategory = const {},
  });

  final String month;
  final double onlineSales;
  final int onlineOrders;
  final double walkInSales;
  final int walkInCount;
  final double fees;
  final double seat;
  final double expenses;
  final double profit;
  final Map<String, double> byCategory;

  factory MoneyBook.fromJson(Map<String, dynamic> j) => MoneyBook(
        month: '${j['month'] ?? ''}',
        onlineSales: _d(j['online_sales']),
        onlineOrders: (j['online_orders'] as num?)?.toInt() ?? 0,
        walkInSales: _d(j['walk_in_sales']),
        walkInCount: (j['walk_in_count'] as num?)?.toInt() ?? 0,
        fees: _d(j['bagsakani_fees']),
        seat: _d(j['delivery_seat']),
        expenses: _d(j['expenses']),
        profit: _d(j['profit']),
        byCategory: {
          for (final c in (j['expenses_by_category'] as List? ?? const []).whereType<Map>())
            '${c['category']}': _d(c['amount']),
        },
      );
}

String monthKey(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// The farmer's own tools: walk-in sales, stock history, money book (/api/farm/).
class FarmToolsRepository {
  FarmToolsRepository({ApiService? api}) : _api = api;
  final ApiService? _api;
  ApiService get _a => _api ?? ApiService();

  Map<String, dynamic> _map(Object? r) => r is Map ? Map<String, dynamic>.from(r) : <String, dynamic>{};

  Future<StockSheet> stock(int productId, {int? variantId}) async => StockSheet.fromJson(_map(await _a.get(
        '/api/farm/stock/$productId/',
        queryParams: {if (variantId != null) 'variant_id': '$variantId'},
      )));

  /// action: add | spoiled | correct
  Future<StockChangeRow> adjust(int productId,
      {required String action, required double quantity, int? variantId, String note = ''}) async {
    final r = await _a.post('/api/farm/stock/$productId/', body: {
      'action': action,
      'quantity': quantity.toString(),
      'variant_id': ?variantId,
      'note': note,
    });
    return StockChangeRow.fromJson(_map(r));
  }

  Future<WalkInSale> sell(List<Map<String, dynamic>> lines, {String buyerName = ''}) async =>
      WalkInSale.fromJson(_map(await _a.post('/api/farm/walk-in/', body: {'lines': lines, 'buyer_name': buyerName})));

  Future<List<WalkInSale>> walkIns({String? month}) async {
    final r = _map(await _a.get('/api/farm/walk-in/', queryParams: {'month': ?month}));
    return [
      for (final s in (r['results'] as List? ?? const []).whereType<Map>())
        WalkInSale.fromJson(Map<String, dynamic>.from(s)),
    ];
  }

  Future<WalkInSale> walkIn(int id) async => WalkInSale.fromJson(_map(await _a.get('/api/farm/walk-in/$id/')));

  Future<List<ExpenseRow>> expenses({String? month}) async {
    final r = _map(await _a.get('/api/farm/expenses/', queryParams: {'month': ?month}));
    return [
      for (final e in (r['results'] as List? ?? const []).whereType<Map>())
        ExpenseRow.fromJson(Map<String, dynamic>.from(e)),
    ];
  }

  Future<ExpenseRow> addExpense({
    required String category,
    required double amount,
    required DateTime spentOn,
    String note = '',
    Uint8List? photo,
    String? photoName,
  }) async {
    final fields = {'category': category, 'amount': amount.toString(), 'spent_on': _ymd(spentOn), 'note': note};
    final r = photo != null && photo.isNotEmpty
        ? await _a.multipartRequest(
            method: 'POST',
            endpoint: '/api/farm/expenses/',
            fields: fields,
            fileField: 'photo',
            fileBytes: photo,
            fileName: photoName,
          )
        : await _a.post('/api/farm/expenses/', body: fields);
    return ExpenseRow.fromJson(_map(r));
  }

  Future<void> deleteExpense(int id) async {
    await _a.delete('/api/farm/expenses/$id/');
  }

  Future<MoneyBook> moneyBook({String? month}) async =>
      MoneyBook.fromJson(_map(await _a.get('/api/farm/money-book/', queryParams: {'month': ?month})));
}

final FarmToolsRepository farmToolsRepository = FarmToolsRepository();
