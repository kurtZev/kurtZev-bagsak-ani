import 'package:bagsak_ani/localization/l10n.dart';

/// What a buyer says they need, sent with a home feed request and never
/// saved. The server ranks products that meet all of it first among products
/// in the same distance tier; distance always comes first.
///
/// There is no quality grade here: listings do not record one. [minFreshness]
/// is the AI photo freshness score only.
class BuyerRequirements {
  final String item;
  final double? quantity;
  final String unit;
  final double? maxPrice;
  final DateTime? neededBy;
  final int? minFreshness;

  /// Ask the server for confirmed matches only.
  final bool confirmedOnly;

  const BuyerRequirements({
    this.item = '',
    this.quantity,
    this.unit = '',
    this.maxPrice,
    this.neededBy,
    this.minFreshness,
    this.confirmedOnly = false,
  });

  /// Nothing to match against. A unit or [confirmedOnly] alone is not a need.
  bool get isEmpty =>
      item.trim().isEmpty &&
      quantity == null &&
      maxPrice == null &&
      neededBy == null &&
      minFreshness == null;

  /// The `need_*` parameters of GET /api/products/?feed=true.
  Map<String, dynamic> toQueryParams() {
    if (isEmpty) return const {};
    final date = neededBy;
    return {
      if (item.trim().isNotEmpty) 'need': item.trim(),
      // The server refuses a quantity without a unit, so both go together.
      if (quantity != null && unit.trim().isNotEmpty) ...{
        'need_quantity': formatNumber(quantity!),
        'need_unit': unit.trim(),
      },
      if (maxPrice != null) 'need_max_price': formatNumber(maxPrice!),
      if (date != null)
        'need_by': '${date.year.toString().padLeft(4, '0')}-'
            '${date.month.toString().padLeft(2, '0')}-'
            '${date.day.toString().padLeft(2, '0')}',
      if (minFreshness != null) 'need_min_freshness': minFreshness,
      if (confirmedOnly) 'need_only': 'true',
    };
  }

  /// "50" rather than "50.0"; "2.5" stays "2.5".
  static String formatNumber(double value) =>
      value == value.roundToDouble() ? value.toInt().toString() : value.toString();
}

/// Match states the feed reports on each product.
class RequirementMatch {
  const RequirementMatch._();

  static const String confirmed = 'CONFIRMED';
  static const String partial = 'PARTIAL';
}

/// Words for one requirement a partial match does not meet.
String unmetRequirementLabel(String code) {
  switch (code) {
    case 'AVAILABILITY':
      return l10n.unmetAvailability;
    case 'QUANTITY':
      return l10n.unmetQuantity;
    case 'UNIT':
      return l10n.unmetUnit;
    case 'PRICE':
      return l10n.unmetPrice;
    case 'DATE':
      return l10n.unmetDate;
    case 'FRESHNESS':
      return l10n.unmetFreshness;
    default:
      return code.toLowerCase();
  }
}
