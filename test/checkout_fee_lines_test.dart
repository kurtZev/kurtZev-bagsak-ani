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
  testWidgets('CheckoutScreen: delivery is priced per farm after the pin; one Delivery line, no fixed fee', (tester) async {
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
    await tester.tap(find.text('Delivery: price per farm'));
    await tester.pumpAndSettle();

    expect(find.text('Pin your place on the map to see the delivery price.'), findsOneWidget);
    expect(find.text('Goods'), findsOneWidget);
    expect(find.text('Delivery (BagsakAni Delivery)'), findsOneWidget);
    // Before the pin there is no price: never P0 (reads as free delivery).
    expect(find.text('Shown after you pin your place'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('checkout-delivery-line')), matching: find.text('₱0')), findsNothing);
    expect(find.text('Service fee (BagsakAni Delivery)'), findsNothing, reason: 'no fixed P15 fee any more');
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
    expect(find.text('Service fee (BagsakAni Delivery)'), findsNothing);
    expect(find.text('₱45'), findsWidgets, reason: 'the whole delivery price on one line');
    expect(
      find.text('Delivery money is collected on behalf of BagsakAni Delivery.'),
      findsOneWidget,
    );
  });

  testWidgets('OrderConfirmationScreen: a GCash (pay to account) order is never told to have cash ready', (tester) async {
    Order make(String label, String code) => Order(
          id: '13',
          orderNumber: '#BSA-13',
          items: [CartItem(product: Product(id: 1, name: 'Tomato', seller: 'Rodel', price: 66, category: 'Vegetables', unit: 'kg', image: ''), quantity: 1, isSelected: true)],
          address: Address(id: '1', fullName: 'Joy', phone: '09171112222', region: '', city: '', barangay: '', street: '', postalCode: ''),
          paymentMethod: label,
          paymentMethodCode: code,
          transactionMethod: 'DELIVERY',
          subtotal: 66,
          shipping: 106,
          total: 172,
          status: OrderStatus.toPay,
        );
    Future<void> show(Order o) => tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: OrderConfirmationScreen(order: o),
        ));
    await show(make('Pay to account (GCash)', 'ONLINE'));
    await tester.pumpAndSettle();
    expect(find.text('Have ₱172 ready in cash when you get your order.'), findsNothing);
    expect(find.text('Pay ₱172 to the account shown once the order is accepted. We tell you when.'), findsOneWidget);
    await show(make('Cash on Delivery', 'COD'));
    await tester.pumpAndSettle();
    expect(find.text('Have ₱172 ready in cash when you get your order.'), findsOneWidget);
  });
}
