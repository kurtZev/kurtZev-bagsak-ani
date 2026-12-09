import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/generated/app_localizations.dart';
import 'package:bagsak_ani/services/order_service.dart';
import 'package:bagsak_ani/widgets/priced_by_weight_notice.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('isWeightUnit recognises weight units and excludes piece/bundle', () {
    expect(isWeightUnit('kg'), isTrue);
    expect(isWeightUnit('per kg'), isTrue);
    expect(isWeightUnit('Kilo'), isTrue);
    expect(isWeightUnit('g'), isTrue);
    expect(isWeightUnit('lb'), isTrue);
    expect(isWeightUnit('piece'), isFalse);
    expect(isWeightUnit('bundle'), isFalse);
    expect(isWeightUnit('sack'), isFalse);
  });

  testWidgets('PricedByWeightNotice renders plain-language buyer text', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: PricedByWeightNotice()),
    ));
    await tester.pumpAndSettle();

    expect(
      find.text('Priced by weight: final price after the farmer weighs it. You only pay for what you get.'),
      findsOneWidget,
    );
  });

  test('OrderService.respondToWeightAdjustment posts buyer approval', () async {
    Map<String, dynamic>? sent;
    final client = MockClient((request) async {
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'order': {
            'id': 88,
            'order_number': 'BSA-88',
            'status': 'TO_SHIP',
            'payment_method': 'COD',
            'transaction_method': 'PICKUP',
            'subtotal': '215.00',
            'shipping_fee': '0.00',
            'total_amount': '215.00',
            'items': [],
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    await http.runWithClient(() async {
      final order = await OrderService().respondToWeightAdjustment(
        orderId: '88',
        itemId: 5,
        approve: true,
      );
      expect(sent?['approve'], isTrue);
      expect(order.total, 215.0);
    }, () => client);
  });
}
