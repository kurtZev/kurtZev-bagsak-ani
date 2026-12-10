import 'package:bagsak_ani/models/address.dart';
import 'package:bagsak_ani/models/cart_item.dart';
import 'package:bagsak_ani/models/order.dart';
import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/screens/orders/order_confirmation_screen.dart';
import 'package:flutter_test/flutter_test.dart';

import 'responsive_overflow_test.dart' show hostApp, installFakeImageHttp, pumpAtWidth;

Product _product({int? sellerId = 7}) => Product(
      id: 1,
      name: 'Native tomatoes',
      sellerName: 'Mang Ramon Farm',
      sellerId: sellerId,
      sellerLocation: 'Dingle',
      sellerRating: '',
      sellerImage: '',
      category: 'Vegetables',
      image: '',
      price: 45,
      quantity: 50,
      unit: 'kg',
      description: '',
    );

Order _order({required String method, String meetup = '', int? sellerId = 7}) => Order(
      id: 'BSA-1',
      items: [CartItem(product: _product(sellerId: sellerId), quantity: 3)],
      address: Address(
        id: '1',
        fullName: 'Ana',
        phone: '0917',
        province: 'Iloilo',
        city: 'Dingle',
        barangay: 'Poblacion',
        street: 'Purok 1',
        postalCode: '',
      ),
      paymentMethod: 'Cash on Delivery',
      transactionMethod: method,
      meetupDetails: meetup,
      subtotal: 135,
      shipping: 0,
      total: 135,
      sellerName: 'Mang Ramon Farm',
    );

void main() {
  installFakeImageHttp();

  testWidgets('a meet-up order says what happens next and offers a chat', (tester) async {
    await pumpAtWidth(tester, hostApp(OrderConfirmationScreen(order: _order(method: 'MEET_UP'))),
        width: 412);

    expect(find.text('What happens next'), findsOneWidget);
    expect(find.textContaining('Agree on where and when to meet'), findsOneWidget);
    expect(find.text('Have ₱135 ready in cash when you get your order.'), findsOneWidget);
    expect(find.text('Message the seller'), findsOneWidget);
  });

  testWidgets('an agreed meeting place is shown instead of asking to agree one',
      (tester) async {
    await pumpAtWidth(
        tester,
        hostApp(OrderConfirmationScreen(
            order: _order(method: 'MEET_UP', meetup: 'Dingle public market, 7am'))),
        width: 412);

    expect(find.text('Meet at: Dingle public market, 7am'), findsOneWidget);
  });

  testWidgets('a delivery order has no meet-up step and no chat button', (tester) async {
    await pumpAtWidth(tester, hostApp(OrderConfirmationScreen(order: _order(method: 'DELIVERY'))),
        width: 412);

    expect(find.text('The farmer or a rider brings it to your address.'), findsOneWidget);
    expect(find.text('Message the seller'), findsNothing);
  });

  testWidgets('no chat button when the seller is unknown', (tester) async {
    await pumpAtWidth(
        tester,
        hostApp(OrderConfirmationScreen(order: _order(method: 'MEET_UP', sellerId: null))),
        width: 412);

    expect(find.text('Message the seller'), findsNothing);
  });
}
