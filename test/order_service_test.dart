import 'package:flutter_test/flutter_test.dart';
import 'package:bagsak_ani/models/address.dart';
import 'package:bagsak_ani/models/cart_item.dart';
import 'package:bagsak_ani/models/order.dart';
import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/services/order_service.dart';

void main() {
  test('OrderService stores orders with To Ship status', () {
    final service = OrderService();

    final product = Product(
      name: 'Organic Tomatoes',
      seller: 'Mang Rio • Benguet',
      price: 80,
      category: 'Vegetables',
      unit: 'per kg',
      image: '',
    );

    final order = Order(
      id: '#BSA-TEST-001',

      items: [CartItem(product: product, quantity: 2, isSelected: true)],

      address: Address(
        id: 'a1',
        fullName: 'Maria Santos',
        phone: '+63 917 123 4567',
        region: 'Metro Manila',
        city: 'Quezon City',
        barangay: 'Loyola Heights',
        street: '123 Katipunan Ave',
        postalCode: '1108',
      ),

      paymentMethod: 'Cash on Delivery',
      subtotal: 160,
      shipping: 45,
      total: 205,
      status: OrderStatus.toShip,
    );

    service.addOrder(order);

    expect(service.orders, isNotEmpty);
    expect(service.orders.first.status, OrderStatus.toShip);
    expect(service.orders.first.total, 205);
  });
}
