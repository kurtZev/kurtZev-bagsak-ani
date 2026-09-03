import 'product.dart';

class CartItem {
  final int id;
  final Product product;
  int quantity;
  bool isSelected;
  final double unitPrice;
  final double subtotal;

  CartItem({
    this.id = 0,
    required this.product,
    this.quantity = 1,
    this.isSelected = false,
    double? unitPrice,
    double? subtotal,
  })  : unitPrice = unitPrice ?? product.price,
        subtotal = subtotal ?? (product.price * quantity);

  factory CartItem.fromJson(Map<String, dynamic> json, {bool isSelected = false}) {
    Product prod;
    if (json['product'] is Map<String, dynamic>) {
      prod = Product.fromJson(json['product'] as Map<String, dynamic>);
    } else {
      prod = Product(
        id: json['product_id'] is int
            ? json['product_id']
            : int.tryParse(json['product_id']?.toString() ?? '') ?? 0,
        name: json['product_name']?.toString() ?? 'Product',
        category: 'Vegetables',
        price: double.tryParse(json['unit_price']?.toString() ?? '') ?? 0.0,
      );
    }

    final int qty = json['quantity'] is int
        ? json['quantity']
        : int.tryParse(json['quantity']?.toString() ?? '') ?? 1;

    final double uPrice = double.tryParse(json['unit_price']?.toString() ?? '') ?? prod.price;
    final double sTotal = double.tryParse(json['subtotal']?.toString() ?? '') ?? (uPrice * qty);

    return CartItem(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id']?.toString() ?? '') ?? 0,
      product: prod,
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
      'quantity': quantity,
      'unit_price': unitPrice,
      'subtotal': subtotal,
    };
  }

  CartItem copyWith({
    int? id,
    Product? product,
    int? quantity,
    bool? isSelected,
    double? unitPrice,
    double? subtotal,
  }) {
    return CartItem(
      id: id ?? this.id,
      product: product ?? this.product,
      quantity: quantity ?? this.quantity,
      isSelected: isSelected ?? this.isSelected,
      unitPrice: unitPrice ?? this.unitPrice,
      subtotal: subtotal ?? this.subtotal,
    );
  }
}
