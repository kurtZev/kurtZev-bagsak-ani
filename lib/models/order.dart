import 'cart_item.dart';
import 'address.dart';
import 'product.dart';

enum OrderStatus { toPay, toShip, toReceive, completed, cancelled }

extension OrderStatusLabel on OrderStatus {
  String get label {
    switch (this) {
      case OrderStatus.toPay:
        return 'To Pay';
      case OrderStatus.toShip:
        return 'To Ship';
      case OrderStatus.toReceive:
        return 'To Receive';
      case OrderStatus.completed:
        return 'Completed';
      case OrderStatus.cancelled:
        return 'Cancelled';
    }
  }

  static OrderStatus fromString(String? status) {
    if (status == null) return OrderStatus.toShip;
    final clean = status.replaceAll('_', '').replaceAll(' ', '').toLowerCase();
    switch (clean) {
      case 'topay':
        return OrderStatus.toPay;
      case 'toship':
        return OrderStatus.toShip;
      case 'toreceive':
        return OrderStatus.toReceive;
      case 'completed':
        return OrderStatus.completed;
      case 'cancelled':
      case 'canceled':
        return OrderStatus.cancelled;
      default:
        return OrderStatus.toShip;
    }
  }
}

class Order {
  final String id;
  final String orderNumber;
  final List<CartItem> items;
  final Address address;
  final String paymentMethod;
  final double subtotal;
  final double shipping;
  final double total;
  final DateTime createdAt;
  final String trackingNumber;
  OrderStatus status;

  Order({
    required this.id,
    String? orderNumber,
    required this.items,
    required this.address,
    required this.paymentMethod,
    required this.subtotal,
    required this.shipping,
    required this.total,
    this.status = OrderStatus.toShip,
    this.trackingNumber = '',
    DateTime? createdAt,
  })  : orderNumber = orderNumber ?? id,
        createdAt = createdAt ?? DateTime.now();

  factory Order.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final List<CartItem> parsedItems = [];

    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          final prod = Product(
            id: raw['product'] is int ? raw['product'] : int.tryParse(raw['product']?.toString() ?? '') ?? 0,
            name: raw['product_name']?.toString() ?? 'Produce Item',
            price: double.tryParse(raw['price']?.toString() ?? '') ?? 0.0,
            imageUrl: raw['image_url']?.toString(),
            category: 'Vegetables',
            seller: raw['seller_name']?.toString(),
          );

          parsedItems.add(
            CartItem(
              id: raw['id'] is int ? raw['id'] : int.tryParse(raw['id']?.toString() ?? '') ?? 0,
              product: prod,
              quantity: (double.tryParse(raw['quantity']?.toString() ?? '') ?? 1.0).toInt(),
              unitPrice: double.tryParse(raw['price']?.toString() ?? '') ?? prod.price,
              subtotal: double.tryParse(raw['total_price']?.toString() ?? '') ?? 0.0,
            ),
          );
        }
      }
    }

    final addrStr = json['delivery_address']?.toString() ?? '';
    final address = Address(
      id: 'addr_1',
      fullName: json['recipient_name']?.toString() ?? '',
      phone: json['recipient_phone']?.toString() ?? '',
      city: '',
      barangay: '',
      street: addrStr,
      postalCode: '',
    );

    final sub = double.tryParse(json['subtotal']?.toString() ?? '') ?? 0.0;
    final ship = double.tryParse(json['shipping_fee']?.toString() ?? '') ?? 50.0;
    final tot = double.tryParse(json['total_amount']?.toString() ?? '') ?? (sub + ship);

    return Order(
      id: json['id'] != null ? json['id'].toString() : (json['order_number']?.toString() ?? ''),
      orderNumber: json['order_number']?.toString() ?? '',
      items: parsedItems,
      address: address,
      paymentMethod: json['payment_method_display']?.toString() ?? json['payment_method']?.toString() ?? 'COD',
      subtotal: sub,
      shipping: ship,
      total: tot,
      status: OrderStatusLabel.fromString(json['status']?.toString()),
      trackingNumber: json['tracking_number']?.toString() ?? '',
      createdAt: json['created_at'] != null ? DateTime.tryParse(json['created_at'].toString()) : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'payment_method': paymentMethod,
      'subtotal': subtotal,
      'shipping_fee': shipping,
      'total_amount': total,
      'recipient_name': address.fullName,
      'recipient_phone': address.phone,
      'delivery_address': address.formattedAddress.isNotEmpty ? address.formattedAddress : address.street,
      'items': items.map((e) => {
        'product_id': e.product.id > 0 ? e.product.id : null,
        'product_name': e.product.name,
        'quantity': e.quantity,
        'price': e.unitPrice,
        'unit': 'kg',
        'image_url': e.product.imageUrl,
      }).toList(),
    };
  }
}
