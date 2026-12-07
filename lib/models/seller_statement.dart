/// A weekly Statement of Account (or the running week's live preview).
///
/// Amounts arrive as decimal strings computed by the server; they are parsed
/// only to be displayed, never added up here.
class SellerStatement {
  /// Null for the running week, which is not stored yet.
  final int? id;
  final String statementNumber;
  final int? sellerId;
  final int? sellerAccountId;
  final String sellerName;
  final DateTime? periodStart;
  final DateTime? periodEnd;
  final DateTime? generatedAt;
  final String status;
  final String statusLabel;
  final String statusHint;
  final int completedSalesCount;
  final int transactionCount;
  final double grossSales;
  final double commissionRatePercent;
  final double platformFees;
  final double refundsAdjustments;
  final double otherDeductions;
  final double netEarnings;
  final DateTime? paidAt;
  final String payoutReference;
  final String payoutNote;
  final List<StatementDeduction> deductions;
  final List<StatementLine> items;

  const SellerStatement({
    this.id,
    this.statementNumber = '',
    this.sellerId,
    this.sellerAccountId,
    this.sellerName = '',
    this.periodStart,
    this.periodEnd,
    this.generatedAt,
    this.status = 'PENDING',
    this.statusLabel = '',
    this.statusHint = '',
    this.completedSalesCount = 0,
    this.transactionCount = 0,
    this.grossSales = 0,
    this.commissionRatePercent = 0,
    this.platformFees = 0,
    this.refundsAdjustments = 0,
    this.otherDeductions = 0,
    this.netEarnings = 0,
    this.paidAt,
    this.payoutReference = '',
    this.payoutNote = '',
    this.deductions = const [],
    this.items = const [],
  });

  bool get isPending => status == 'PENDING';
  bool get isPaid => status == 'PAID';

  factory SellerStatement.fromJson(Map<String, dynamic> json) => SellerStatement(
        id: (json['id'] as num?)?.toInt(),
        statementNumber: json['statement_number']?.toString() ?? '',
        sellerId: (json['seller_id'] as num?)?.toInt(),
        sellerAccountId: (json['seller_account_id'] as num?)?.toInt(),
        sellerName: json['seller_name']?.toString() ?? '',
        periodStart: _date(json['period_start']),
        periodEnd: _date(json['period_end']),
        generatedAt: _date(json['generated_at']),
        status: json['status']?.toString() ?? 'PENDING',
        statusLabel: json['status_label']?.toString() ?? '',
        statusHint: json['status_hint']?.toString() ?? '',
        completedSalesCount: (json['completed_sales_count'] as num?)?.toInt() ?? 0,
        transactionCount: (json['transaction_count'] as num?)?.toInt() ?? 0,
        grossSales: _amount(json['gross_sales']),
        commissionRatePercent: _amount(json['commission_rate_percent']),
        platformFees: _amount(json['platform_fees']),
        refundsAdjustments: _amount(json['refunds_adjustments']),
        otherDeductions: _amount(json['other_deductions']),
        netEarnings: _amount(json['net_earnings']),
        paidAt: _date(json['paid_at']),
        payoutReference: json['payout_reference']?.toString() ?? '',
        payoutNote: json['payout_note']?.toString() ?? '',
        deductions: [
          for (final d in (json['deductions_breakdown'] as List? ?? const []))
            if (d is Map)
              StatementDeduction(label: d['label']?.toString() ?? '', amount: _amount(d['amount'])),
        ],
        items: [
          for (final i in (json['items'] as List? ?? const []))
            if (i is Map) StatementLine.fromJson(Map<String, dynamic>.from(i)),
        ],
      );
}

class StatementDeduction {
  final String label;
  final double amount;

  const StatementDeduction({required this.label, required this.amount});
}

class StatementLine {
  final bool isAdjustment;
  final String orderNumber;
  final String description;
  final String variantLabel;
  final double? quantity;
  final String unit;
  final double? unitPrice;
  final String paymentMethod;
  final String orderStatus;
  final DateTime? transactionAt;
  final bool isLate;
  final double grossAmount;
  final double feeAmount;
  final double netAmount;

  const StatementLine({
    required this.isAdjustment,
    required this.orderNumber,
    required this.description,
    required this.variantLabel,
    required this.quantity,
    required this.unit,
    required this.unitPrice,
    required this.paymentMethod,
    required this.orderStatus,
    required this.transactionAt,
    required this.isLate,
    required this.grossAmount,
    required this.feeAmount,
    required this.netAmount,
  });

  factory StatementLine.fromJson(Map<String, dynamic> json) => StatementLine(
        isAdjustment: json['item_type'] == 'ADJUSTMENT',
        orderNumber: json['order_number']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        variantLabel: json['variant_label']?.toString() ?? '',
        quantity: json['quantity'] == null ? null : _amount(json['quantity']),
        unit: json['unit']?.toString() ?? '',
        unitPrice: json['unit_price'] == null ? null : _amount(json['unit_price']),
        paymentMethod: json['payment_method']?.toString() ?? '',
        orderStatus: json['order_status']?.toString() ?? '',
        transactionAt: _date(json['transaction_at']),
        isLate: json['is_late'] == true,
        grossAmount: _amount(json['gross_amount']),
        feeAmount: _amount(json['fee_amount']),
        netAmount: _amount(json['net_amount']),
      );
}

class StatementList {
  final SellerStatement? currentWeek;
  final List<SellerStatement> statements;

  const StatementList({required this.currentWeek, required this.statements});
}

double _amount(dynamic value) => double.tryParse(value?.toString() ?? '') ?? 0;

DateTime? _date(dynamic value) => DateTime.tryParse(value?.toString() ?? '');

/// A seller's totals to date: every finalized statement plus the running
/// week, added up by the server (GET /api/statements/summary/).
class SellerEarningsSummary {
  final double commissionRatePercent;
  final double grossSales;
  final double platformFees;
  final double refundsAdjustments;
  final double otherDeductions;
  final double netEarnings;
  final int completedSalesCount;

  const SellerEarningsSummary({
    required this.commissionRatePercent,
    required this.grossSales,
    required this.platformFees,
    required this.refundsAdjustments,
    required this.otherDeductions,
    required this.netEarnings,
    required this.completedSalesCount,
  });

  factory SellerEarningsSummary.fromJson(Map<String, dynamic> json) => SellerEarningsSummary(
        commissionRatePercent: _amount(json['commission_rate_percent']),
        grossSales: _amount(json['gross_sales']),
        platformFees: _amount(json['platform_fees']),
        refundsAdjustments: _amount(json['refunds_adjustments']),
        otherDeductions: _amount(json['other_deductions']),
        netEarnings: _amount(json['net_earnings']),
        completedSalesCount: (json['completed_sales_count'] as num?)?.toInt() ?? 0,
      );
}
