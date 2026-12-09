import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:bagsak_ani/generated/app_localizations.dart';
import 'package:bagsak_ani/models/address.dart';
import 'package:bagsak_ani/models/cart_item.dart';
import 'package:bagsak_ani/models/order.dart';
import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/screens/chekout/checkout_screen.dart';
import 'package:bagsak_ani/screens/orders/order_confirmation_screen.dart';
import 'package:bagsak_ani/services/cart_service.dart';

void main() {
  testWidgets('CheckoutScreen shows Goods, Delivery, Service fee, explanation and Total for delivery', (tester) async {
    final product = Product(
      id: 1,
      name: 'Carrots',
      seller: 'Benguet Farm',
      sellerName: 'Benguet Farm',
      sellerDeliveryEnabled: true,
      price: 100,
      category: 'Vegetables',
      unit: 'kg',
      image: '',
      quantity: 10,
    );
    final item = CartItem(product: product, quantity: 2, isSelected: true);

    await tester.pumpWidget(
      ChangeNotifierProvider<CartService>.value(
        value: CartService(),
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CheckoutScreen(directItems: [item]),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Switch transaction method to Delivery.
    await tester.tap(find.text('Delivery'));
    await tester.pumpAndSettle();

    expect(find.text('Goods'), findsOneWidget);
    expect(find.text('Delivery (BagsakAni Delivery)'), findsOneWidget);
    expect(find.text('Service fee (BagsakAni Delivery)'), findsOneWidget);
    expect(
      find.text('Tracking, photos at pickup and hand-over, and payment protection.'),
      findsOneWidget,
    );
    expect(
      find.text('Delivery money is collected on behalf of BagsakAni Delivery.'),
      findsOneWidget,
    );
    expect(find.text('Total'), findsOneWidget);
  });

  testWidgets('OrderConfirmationScreen receipt labels delivery money as collected on behalf of BagsakAni Delivery', (tester) async {
    final product = Product(
      id: 1,
      name: 'Carrots',
      seller: 'Benguet Farm',
      price: 100,
      category: 'Vegetables',
      unit: 'kg',
      image: '',
    );
    final order = Order(
      id: '12',
      orderNumber: '#BSA-12',
      items: [CartItem(product: product, quantity: 2, isSelected: true)],
      address: Address(
        id: '1',
        fullName: 'Buyer',
        phone: '09170000000',
        region: '',
        city: '',
        barangay: '',
        street: '',
        postalCode: '',
      ),
      paymentMethod: 'Cash on Delivery',
      transactionMethod: 'DELIVERY',
      subtotal: 200,
      shipping: 45,
      total: 245,
      status: OrderStatus.toShip,
    );

    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: OrderConfirmationScreen(order: order),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Goods'), findsOneWidget);
    expect(find.text('Delivery (BagsakAni Delivery)'), findsOneWidget);
    expect(find.text('Service fee (BagsakAni Delivery)'), findsOneWidget);
    expect(
      find.text('Delivery money is collected on behalf of BagsakAni Delivery.'),
      findsOneWidget,
    );
  });
}
