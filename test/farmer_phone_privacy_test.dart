// The farmer's phone is not public (owner 2026-12-10): buyers chat in the
// app until they order; the order detail shows the number with a call
// button (the phone's own dialer, no SMS service). The shop page and
// checkout never show it - see shop_profile_test.dart for the shop page.
import 'package:bagsak_ani/models/address.dart';
import 'package:bagsak_ani/models/cart_item.dart';
import 'package:bagsak_ani/models/order.dart';
import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/screens/orders/order_details_screen.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'responsive_overflow_test.dart'
    show hostApp, installFakeImageHttp, kLongProfile, pumpAtWidth;

Order _order({required String sellerPhone}) => Order(
      id: '4321',
      items: [
        CartItem(
          product: Product(
            id: 1,
            name: 'Eggplant',
            price: 70,
            seller: 'Tiwi Farm',
            sellerId: 7,
            sellerPhone: sellerPhone,
          ),
          quantity: 1,
        ),
      ],
      address: Address(
        id: '1',
        fullName: 'Ana Buyer',
        phone: '09170000000',
        city: 'Barotac Nuevo',
        barangay: 'Tiwi',
        street: 'Purok 1',
        postalCode: '5007',
      ),
      paymentMethod: 'Cash',
      transactionMethod: 'PICKUP',
      subtotal: 70,
      shipping: 0,
      total: 70,
      sellerName: 'Tiwi Farm',
    );

void main() {
  installFakeImageHttp();

  setUp(() => authProvider.debugSeedUserData(kLongProfile, mode: 'buyer'));

  testWidgets('a placed order shows the farmer\'s number and a call button', (tester) async {
    await pumpAtWidth(
      tester,
      hostApp(OrderDetailsScreen(order: _order(sellerPhone: '09179990001'))),
      width: 360,
      height: 2400,
    );
    expect(find.byKey(const ValueKey('order-farmer-phone')), findsOneWidget);
    expect(find.text('09179990001'), findsOneWidget);
    expect(find.text('Call the farmer'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no number from the server, no call button', (tester) async {
    await pumpAtWidth(
      tester,
      hostApp(OrderDetailsScreen(order: _order(sellerPhone: ''))),
      width: 360,
      height: 2400,
    );
    expect(find.byKey(const ValueKey('order-farmer-phone')), findsNothing);
    expect(find.text('Call the farmer'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
