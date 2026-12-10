import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/utils/peso.dart';

import '../models/product.dart';

/// "10 kg available" / "Only 3 kg left" / "Sold out" (owner 2026-12-10).
/// The farmer reads "Sold out - add stock to show it again" on his own post.
String stockLabel(Product p, {bool farmer = false}) {
  final unit = (p.unit ?? '').trim();
  final qty = formatQuantity(p.availableQuantity);
  switch (p.stockStatus) {
    case 'sold_out':
      return farmer ? l10n.stockSoldOutFarmer : l10n.stockSoldOut;
    case 'low':
      return l10n.stockOnlyLeft(qty, unit).trim();
    default:
      return l10n.stockAvailable(qty, unit).replaceAll('  ', ' ').trim();
  }
}
