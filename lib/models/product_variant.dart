import 'package:bagsak_ani/localization/l10n.dart';
/// A selectable option of a product (colour / size), mirroring the Django
/// `ProductVariant` model. Products without variants simply have an empty list.
class ProductVariant {
  final int id;
  final String color;
  final String size;
  final double stock;

  /// Optional price override. Null means "use the product price".
  final double? price;
  final double effectivePrice;
  final bool isActive;

  const ProductVariant({
    required this.id,
    this.color = '',
    this.size = '',
    this.stock = 0,
    this.price,
    double? effectivePrice,
    this.isActive = true,
  }) : effectivePrice = effectivePrice ?? price ?? 0;

  /// Human readable option name, e.g. "Apricot / 36".
  String get label {
    final parts = [color, size].where((p) => p.isNotEmpty).toList();
    return parts.isEmpty ? l10n.defaultLabel : parts.join(' / ');
  }

  bool get inStock => stock > 0;

  factory ProductVariant.fromJson(Map<String, dynamic> json) {
    double? parseNullableDouble(dynamic value) {
      if (value == null) return null;
      return double.tryParse(value.toString());
    }

    return ProductVariant(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id']?.toString() ?? '') ?? 0,
      color: json['color']?.toString() ?? '',
      size: json['size']?.toString() ?? '',
      stock: parseNullableDouble(json['stock']) ?? 0,
      price: parseNullableDouble(json['price']),
      effectivePrice: parseNullableDouble(json['effective_price']),
      isActive: json['is_active'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'color': color,
      'size': size,
      'stock': stock.toStringAsFixed(2),
      if (price != null) 'price': price!.toStringAsFixed(2),
      'is_active': isActive,
    };
  }
}
