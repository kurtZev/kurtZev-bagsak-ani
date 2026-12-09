import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/generated/app_localizations.dart';
import 'package:bagsak_ani/models/address.dart';
import 'package:bagsak_ani/models/cart_item.dart';
import 'package:bagsak_ani/models/order.dart';
import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/repositories/needs_repository.dart';
import 'package:bagsak_ani/screens/orders/order_confirmation_screen.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/order_service.dart';
import 'package:bagsak_ani/widgets/price_change_dialog.dart';

Widget _app(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('PriceChangeLine parses 409 PRICE_CHANGED and ignores other errors', () {
    final err = ApiException(
      'Price changed',
      statusCode: 409,
      data: {
        'error_code': 'PRICE_CHANGED',
        'lines': [
          {
            'product_id': 7,
            'variant_id': null,
            'product': 'Tomatoes',
            'unit': 'kg',
            'old_unit_price': '80.00',
            'new_unit_price': '95.00',
          },
        ],
      },
    );
    final lines = PriceChangeLine.fromApiException(err);
    expect(lines, isNotNull);
    expect(lines!.length, 1);
    expect(lines.first.product, 'Tomatoes');
    expect(lines.first.oldUnitPrice, 80.0);
    expect(lines.first.newUnitPrice, 95.0);
    expect(lines.first.rawNewUnitPrice, '95.00');
    expect(lines.first.itemKey, '7:');

    final other = ApiException('Bad request', statusCode: 400, data: {'error_code': 'OTHER'});
    expect(PriceChangeLine.fromApiException(other), isNull);
  });

  testWidgets('showPriceChangeDialog shows old -> new price and returns buyer choice', (tester) async {
    bool? choice;
    const line = PriceChangeLine(
      productId: 7,
      product: 'Tomatoes',
      unit: 'kg',
      oldUnitPrice: 80,
      newUnitPrice: 95,
      rawNewUnitPrice: '95.00',
    );

    await tester.pumpWidget(_app(Builder(
      builder: (context) => ElevatedButton(
        onPressed: () async {
          choice = await showPriceChangeDialog(context, const [line]);
        },
        child: const Text('Open'),
      ),
    )));

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Tomatoes'), findsOneWidget);
    expect(find.textContaining('80'), findsOneWidget);
    expect(find.textContaining('95'), findsOneWidget);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(choice, isTrue);

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(choice, isFalse);
  });

  testWidgets('OrderConfirmationScreen shows price savings banner when price dropped', (tester) async {
    final product = Product(
      id: 1,
      name: 'Tomatoes',
      seller: 'Mang Ben',
      price: 18,
      category: 'Vegetables',
      unit: 'kg',
      image: '',
    );
    final order = Order(
      id: '10',
      orderNumber: '#BSA-10',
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
      subtotal: 36,
      shipping: 0,
      total: 36,
      status: OrderStatus.toPay,
    );

    await tester.pumpWidget(_app(OrderConfirmationScreen(
      order: order,
      priceSavings: const [
        PriceChangeLine(
          productId: 1,
          product: 'Tomatoes',
          unit: 'kg',
          oldUnitPrice: 20,
          newUnitPrice: 18,
          rawNewUnitPrice: '18.00',
        ),
      ],
    )));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('price-savings-banner')), findsOneWidget);
    expect(find.textContaining('Tomatoes'), findsWidgets);
  });

  test('OrderService.placeOrder sends seen_unit_price and records price_savings', () async {
    Map<String, dynamic>? capturedBody;
    final client = MockClient((request) async {
      capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'order': {
            'id': 42,
            'order_number': 'BSA-42',
            'status': 'TO_PAY',
            'payment_method': 'COD',
            'transaction_method': 'PICKUP',
            'subtotal': '36.00',
            'shipping_fee': '0.00',
            'total_amount': '36.00',
            'items': [],
          },
          'price_savings': [
            {
              'product_id': 5,
              'variant_id': null,
              'product': 'Rice',
              'unit': 'kg',
              'old_unit_price': '50.00',
              'new_unit_price': '45.00',
            },
          ],
        }),
        201,
        headers: {'content-type': 'application/json'},
      );
    });

    await http.runWithClient(() async {
      final product = Product(
        id: 5,
        name: 'Rice',
        seller: 'Farm',
        price: 45,
        category: 'Grains',
        unit: 'kg',
        image: '',
      );
      final order = await OrderService().placeOrder(
        items: [CartItem(product: product, quantity: 2, isSelected: true)],
        transactionMethod: TransactionMethod.pickup,
        seenUnitPrices: const {'5:': '50.00'},
      );
      expect(order.id, '42');
      expect(OrderService().lastPriceSavings.length, 1);
      expect(OrderService().lastPriceSavings.first.newUnitPrice, 45.0);
      expect((capturedBody!['items'] as List).first['seen_unit_price'], '50.00');
    }, () => client);
  });

  testWidgets('NeedsRepository.decideWithPriceConfirm shows dialog and resends seen_prices', (tester) async {
    var calls = 0;
    Map<String, dynamic>? secondBody;
    final client = MockClient((request) async {
      calls++;
      if (calls == 1) {
        return http.Response(
          jsonEncode({
            'error_code': 'PRICE_CHANGED',
            'detail': 'Price changed',
            'lines': [
              {
                'offer_id': 99,
                'product_id': 12,
                'product': 'Tomatoes',
                'unit': 'kg',
                'old_unit_price': '60.00',
                'new_unit_price': '75.00',
              },
            ],
          }),
          409,
          headers: {'content-type': 'application/json'},
        );
      }
      secondBody = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({'order': {'id': 77}}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    await http.runWithClient(() async {
      Map<String, dynamic>? result;
      final repo = NeedsRepository();

      await tester.pumpWidget(_app(Builder(
        builder: (context) => ElevatedButton(
          onPressed: () async {
            result = await repo.decideWithPriceConfirm(
              context,
              needId: 3,
              choice: 'TAKE_PARTIAL',
              transactionMethod: 'PICKUP',
            );
          },
          child: const Text('Accept'),
        ),
      )));

      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();

      expect(find.textContaining('75'), findsOneWidget);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(calls, 2);
      expect(secondBody!['seen_prices'], {'99': '75.00'});
      expect(result!['order']['id'], 77);
    }, () => client);
  });
}
