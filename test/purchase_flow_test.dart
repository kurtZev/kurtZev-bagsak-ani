import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bagsak_ani/models/cart_item.dart';
import 'package:bagsak_ani/models/order.dart';
import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/models/product_variant.dart';
import 'package:bagsak_ani/services/order_service.dart';
import 'package:bagsak_ani/widgets/product_options_sheet.dart';

/// Product with three options, mirroring what the API returns.
Product _variantProduct() {
  return Product.fromJson({
    'id': 7,
    'name': 'Flow Test Tomatoes',
    // Not a farm category: farm produce hides colour (870647a), and this
    // test is about the colour + size pickers themselves.
    'category': 'Clothing',
    'price': '50.00',
    'quantity': '100.00',
    'unit': 'kg',
    'is_available': true,
    'seller': {
      'id': 2,
      'shop_name': 'Flow Farm',
      'address': 'Brgy. Tiwi, Barotac Nuevo',
      'phone': '09171234567',
      'delivery_enabled': true,
    },
    'variants': [
      {'id': 11, 'color': 'Red', 'size': '1kg', 'stock': '3.00', 'effective_price': '50.00', 'is_active': true},
      {'id': 12, 'color': 'Green', 'size': '1kg', 'stock': '5.00', 'price': '60.00', 'effective_price': '60.00', 'is_active': true},
      {'id': 13, 'color': 'Yellow', 'size': '1kg', 'stock': '0.00', 'effective_price': '50.00', 'is_active': true},
    ],
  });
}

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  group('Product variant parsing', () {
    test('parses variants and seller delivery capability from the API', () {
      final product = _variantProduct();

      expect(product.hasVariants, isTrue);
      expect(product.activeVariants.length, 3);
      expect(product.availableColors, ['Red', 'Green', 'Yellow']);
      expect(product.availableSizes, ['1kg']);
      expect(product.sellerDeliveryEnabled, isTrue);
      expect(product.sellerAddress, 'Brgy. Tiwi, Barotac Nuevo');
    });

    test('variant price override wins over the product price', () {
      final product = _variantProduct();
      final green = product.activeVariants.firstWhere((v) => v.color == 'Green');
      final red = product.activeVariants.firstWhere((v) => v.color == 'Red');

      expect(green.effectivePrice, 60.00);
      expect(red.effectivePrice, 50.00);
    });

    test('product without variants needs no option selection', () {
      final plain = Product(id: 1, name: 'Rice', price: 20);
      expect(plain.hasVariants, isFalse);
      expect(plain.availableColors, isEmpty);
    });

    test('reads seller delivery capability from flat cart-item payload', () {
      // Cart items embed the product without the nested seller object, so the
      // checkout screen relies on these flat fields to gate the Delivery option.
      final fromCart = Product.fromJson({
        'id': 7,
        'name': 'Flow Test Tomatoes',
        'price': '50.00',
        'quantity': '100.00',
        'unit': 'kg',
        'seller_id': 2,
        'seller_name': 'Flow Farm',
        'seller_delivery_enabled': true,
        'seller_address': 'Brgy. Tiwi, Barotac Nuevo',
        'seller_phone': '09171234567',
      });

      expect(fromCart.sellerDeliveryEnabled, isTrue);
      expect(fromCart.sellerName, 'Flow Farm');
      expect(fromCart.sellerAddress, 'Brgy. Tiwi, Barotac Nuevo');
      expect(fromCart.sellerPhone, '09171234567');
    });

    test('delivery capability defaults to false when the seller has not opted in', () {
      final fromCart = Product.fromJson({
        'id': 8,
        'name': 'No Delivery Produce',
        'price': '20.00',
        'seller_name': 'Pickup Only Farm',
        'seller_delivery_enabled': false,
      });

      expect(fromCart.sellerDeliveryEnabled, isFalse);
    });

    test('variant label joins colour and size', () {
      const v = ProductVariant(id: 1, color: 'Red', size: '1kg');
      expect(v.label, 'Red / 1kg');
      expect(const ProductVariant(id: 2, color: 'Blue').label, 'Blue');
      expect(const ProductVariant(id: 3).label, 'Default');
    });
  });

  group('Cart line identity', () {
    test('same product in two options are distinct lines', () {
      final product = _variantProduct();
      final red = CartItem(product: product, variant: product.activeVariants[0], quantity: 1);
      final green = CartItem(product: product, variant: product.activeVariants[1], quantity: 1);

      expect(red.lineKey, isNot(green.lineKey));
      expect(red.variantLabel, 'Red / 1kg');
      expect(green.unitPrice, 60.00);
    });

    test('cart item payload carries the variant id', () {
      final product = _variantProduct();
      final item = CartItem(product: product, variant: product.activeVariants[1], quantity: 2);

      expect(item.toJson()['variant_id'], 12);
      expect(item.toJson()['product_id'], 7);
    });
  });

  group('Order transaction method', () {
    test('payment method and transaction method stay separate', () {
      final order = Order.fromJson({
        'id': 5,
        'order_number': 'BSA-TEST',
        'payment_method': 'COD',
        'payment_method_display': 'Cash on Delivery',
        'transaction_method': 'MEET_UP',
        'transaction_method_display': 'Meet Up with Seller',
        'meetup_details': 'Public market, 8am',
        'subtotal': '100.00',
        'shipping_fee': '0.00',
        'total_amount': '100.00',
        'status': 'TO_SHIP',
        'items': [],
      });

      expect(order.paymentMethod, 'Cash on Delivery');
      expect(order.transactionMethod, 'MEET_UP');
      expect(order.isMeetUp, isTrue);
      expect(order.isDelivery, isFalse);
      expect(order.meetupDetails, 'Public market, 8am');
    });

    test('an unpaid order says who it waits for: the delivery, your payment, or the seller', () {
      Order make(Map<String, dynamic> extra) => Order.fromJson({
            'id': 9, 'order_number': 'BSA-W', 'payment_method': 'ONLINE', 'transaction_method': 'DELIVERY',
            'subtotal': '66.00', 'shipping_fee': '106.00', 'total_amount': '172.00', 'status': 'TO_PAY', 'items': [],
            ...extra,
          });
      expect(make({'awaiting_delivery': true, 'payable': false}).statusLabel, 'Waiting for the delivery to be confirmed');
      expect(make({'awaiting_delivery': false, 'payable': true}).statusLabel, 'Waiting for your payment');
      expect(make({'payment_method': 'COD'}).statusLabel, 'Waiting for the seller');
    });

    test('a delivered order says so until the buyer taps Received', () {
      Order make(Map<String, dynamic> extra) => Order.fromJson({
            'id': 10, 'order_number': 'BSA-D', 'payment_method': 'ONLINE', 'transaction_method': 'DELIVERY',
            'subtotal': '66.00', 'shipping_fee': '106.00', 'total_amount': '172.00', 'status': 'TO_RECEIVE', 'items': [],
            ...extra,
          });
      expect(make({'goods_delivered': true}).statusLabel, 'Delivered - tap Received if all is right');
      expect(make({'goods_delivered': false}).statusLabel, isNot('Delivered - tap Received if all is right'));
    });

    test('delivery orders are flagged and labelled', () {
      final order = Order.fromJson({
        'id': 6,
        'order_number': 'BSA-DEL',
        'payment_method': 'COD',
        'transaction_method': 'DELIVERY',
        'transaction_method_display': 'Delivery',
        'subtotal': '100.00',
        'shipping_fee': '45.00',
        'total_amount': '145.00',
        'status': 'TO_SHIP',
        'items': [
          {
            'id': 1,
            'product': 7,
            'product_name': 'Flow Test Tomatoes',
            'variant_label': 'Red / 1kg',
            'quantity': '2.00',
            'price': '50.00',
            'total_price': '100.00',
            'seller_id': 2,
            'seller_name': 'Flow Farm',
          }
        ],
      });

      expect(order.isDelivery, isTrue);
      expect(order.shipping, 45.0);
      expect(order.items.first.variantLabel, 'Red / 1kg');
      expect(order.sellerId, 2);
    });

    test('order payload never sends prices or totals', () {
      final product = _variantProduct();
      final order = Order.fromJson({
        'id': 7,
        'order_number': 'BSA-X',
        'transaction_method': 'PICKUP',
        'subtotal': '0',
        'shipping_fee': '0',
        'total_amount': '0',
        'items': [],
      });

      final payload = Order(
        id: order.id,
        items: [CartItem(product: product, variant: product.activeVariants[0], quantity: 2)],
        address: order.address,
        paymentMethod: 'COD',
        transactionMethod: 'PICKUP',
        subtotal: 100,
        shipping: 0,
        total: 100,
      ).toJson();

      expect(payload.containsKey('subtotal'), isFalse);
      expect(payload.containsKey('total_amount'), isFalse);
      expect(payload['transaction_method'], 'PICKUP');
      expect((payload['items'] as List).first, {
        'product_id': 7,
        'variant_id': 11,
        'quantity': 2,
      });
    });

    test('transaction method labels', () {
      expect(TransactionMethod.label(TransactionMethod.meetUp), 'Meet Up with Seller');
      expect(TransactionMethod.label(TransactionMethod.pickup), 'Store Pickup');
      expect(TransactionMethod.label(TransactionMethod.delivery), 'Delivery');
      expect(PaymentMethod.label(PaymentMethod.cod), 'Cash on Delivery');
    });
  });

  group('Product options sheet', () {
    testWidgets('shows colour and size pickers driven by product data',
        (tester) async {
      await tester.pumpWidget(_host(ProductOptionsSheet(product: _variantProduct())));
      await tester.pumpAndSettle();

      expect(find.text('Color'), findsOneWidget);
      expect(find.text('Size'), findsOneWidget);
      expect(find.text('Red'), findsOneWidget);
      expect(find.text('Green'), findsOneWidget);
      // A zero-stock option is shown but marked sold out.
      expect(find.text('Yellow (sold out)'), findsOneWidget);
      expect(find.text('Add to Cart'), findsOneWidget);
      expect(find.text('Buy Now'), findsOneWidget);
    });

    testWidgets('hides option pickers for products without variants',
        (tester) async {
      final plain = Product(id: 1, name: 'Rice', price: 20, quantity: 10, unit: 'kg');
      await tester.pumpWidget(_host(ProductOptionsSheet(product: plain)));
      await tester.pumpAndSettle();

      expect(find.text('Color'), findsNothing);
      expect(find.text('Size'), findsNothing);
      expect(find.text('Quantity'), findsOneWidget);
    });

    testWidgets('quantity cannot exceed the selected option stock',
        (tester) async {
      await tester.pumpWidget(_host(ProductOptionsSheet(product: _variantProduct())));
      await tester.pumpAndSettle();

      // Red is preselected with 3 in stock.
      expect(find.text('Stock: 3 kg'), findsOneWidget);

      final plus = find.byIcon(Icons.add_rounded);
      await tester.tap(plus);
      await tester.pump();
      await tester.tap(plus);
      await tester.pump();
      expect(find.text('3'), findsOneWidget);

      // Fourth tap is refused — the button is disabled at the stock ceiling.
      await tester.tap(plus, warnIfMissed: false);
      await tester.pump();
      expect(find.text('3'), findsOneWidget);
      expect(find.text('4'), findsNothing);
    });

    testWidgets('quantity cannot go below one', (tester) async {
      await tester.pumpWidget(_host(ProductOptionsSheet(product: _variantProduct())));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.remove_rounded), warnIfMissed: false);
      await tester.pump();
      expect(find.text('1'), findsOneWidget);
      expect(find.text('0'), findsNothing);
    });

    testWidgets('subtotal follows the selected option price and quantity',
        (tester) async {
      await tester.pumpWidget(_host(ProductOptionsSheet(product: _variantProduct())));
      await tester.pumpAndSettle();

      // Red @ 50 x 1
      expect(find.text('₱50'), findsWidgets);

      await tester.tap(find.text('Green'));
      await tester.pumpAndSettle();
      // Green overrides to 60
      expect(find.text('₱60'), findsWidgets);

      await tester.tap(find.byIcon(Icons.add_rounded));
      await tester.pump();
      expect(find.text('₱120'), findsOneWidget);
    });

    testWidgets('initial quantity carries over from the detail screen',
        (tester) async {
      await tester.pumpWidget(
        _host(ProductOptionsSheet(product: _variantProduct(), initialQuantity: 2)),
      );
      await tester.pumpAndSettle();

      expect(find.text('2'), findsOneWidget);
    });

    testWidgets('initial quantity is clamped to available stock',
        (tester) async {
      await tester.pumpWidget(
        _host(ProductOptionsSheet(product: _variantProduct(), initialQuantity: 99)),
      );
      await tester.pumpAndSettle();

      // Red only has 3 in stock.
      expect(find.text('3'), findsOneWidget);
    });
  });
}
