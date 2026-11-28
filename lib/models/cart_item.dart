import 'product.dart';
import 'product_variant.dart';
import 'package:bagsak_ani/localization/l10n.dart';

class CartItem {
  final int id;
  final Product product;

  /// Selected option, when the product offers variants.
  final ProductVariant? variant;
  final String variantLabel;

  /// Stock the buyer may draw from for this line (variant stock when applicable).
  final double availableStock;

  int quantity;
  bool isSelected;
  final double unitPrice;
  final double subtotal;

  CartItem({
    this.id = 0,
    required this.product,
    this.variant,
    String? variantLabel,
    double? availableStock,
    this.quantity = 1,
    this.isSelected = false,
    double? unitPrice,
    double? subtotal,
  })  : variantLabel = variantLabel ?? variant?.label ?? '',
        availableStock = availableStock ?? variant?.stock ?? product.quantity,
        unitPrice = unitPrice ?? variant?.effectivePrice ?? product.price,
        subtotal = subtotal ??
            ((unitPrice ?? variant?.effectivePrice ?? product.price) * quantity);

  /// Stable key that keeps the same product in two options as separate lines.
  String get lineKey =>
      id > 0 ? 'item_$id' : '${product.id}_${variant?.id ?? 0}';

  factory CartItem.fromJson(Map<String, dynamic> json, {bool isSelected = false}) {
    Product prod;
    if (json['product'] is Map<String, dynamic>) {
      prod = Product.fromJson(json['product'] as Map<String, dynamic>);
    } else {
      prod = Product(
        id: json['product_id'] is int
            ? json['product_id']
            : int.tryParse(json['product_id']?.toString() ?? '') ?? 0,
        name: json['product_name']?.toString() ?? l10n.product,
        category: '',
        price: double.tryParse(json['unit_price']?.toString() ?? '') ?? 0.0,
      );
    }

    final int qty = json['quantity'] is int
        ? json['quantity']
        : int.tryParse(json['quantity']?.toString() ?? '') ?? 1;

    ProductVariant? parsedVariant;
    if (json['variant'] is Map<String, dynamic>) {
      parsedVariant = ProductVariant.fromJson(json['variant'] as Map<String, dynamic>);
    }

    final double uPrice = double.tryParse(json['unit_price']?.toString() ?? '') ??
        parsedVariant?.effectivePrice ??
        prod.price;
    final double sTotal = double.tryParse(json['subtotal']?.toString() ?? '') ?? (uPrice * qty);
    final double? stock = double.tryParse(json['available_stock']?.toString() ?? '');

    return CartItem(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id']?.toString() ?? '') ?? 0,
      product: prod,
      variant: parsedVariant,
      variantLabel: json['variant_label']?.toString() ?? parsedVariant?.label ?? '',
      availableStock: stock,
      quantity: qty,
      isSelected: isSelected,
      unitPrice: uPrice,
      subtotal: sTotal,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'product_id': product.id,
      if (variant != null) 'variant_id': variant!.id,
      'quantity': quantity,
      'unit_price': unitPrice,
      'subtotal': subtotal,
    };
  }

  CartItem copyWith({
    int? id,
    Product? product,
    ProductVariant? variant,
    String? variantLabel,
    double? availableStock,
    int? quantity,
    bool? isSelected,
    double? unitPrice,
    double? subtotal,
  }) {
    return CartItem(
      id: id ?? this.id,
      product: product ?? this.product,
      variant: variant ?? this.variant,
      variantLabel: variantLabel ?? this.variantLabel,
      availableStock: availableStock ?? this.availableStock,
      quantity: quantity ?? this.quantity,
      isSelected: isSelected ?? this.isSelected,
      unitPrice: unitPrice ?? this.unitPrice,
      subtotal: subtotal ?? this.subtotal,
    );
  }
}
