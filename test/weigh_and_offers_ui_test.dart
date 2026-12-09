import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/generated/app_localizations.dart';
import 'package:bagsak_ani/repositories/needs_repository.dart';
import 'package:bagsak_ani/screens/simple/need_offers_screen.dart';
import 'package:bagsak_ani/widgets/weigh_item_sheet.dart';

Widget _app(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('BuyerWeightApprovalCard approves extra weight', (tester) async {
    bool approvedCalled = false;
    final client = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      approvedCalled = body['approve'] == true;
      return http.Response(
        jsonEncode({
          'order': {
            'id': 55,
            'order_number': 'BSA-55',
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
      double? updatedTotal;
      await tester.pumpWidget(_app(Scaffold(
        body: BuyerWeightApprovalCard(
          orderId: '55',
          itemId: 9,
          productName: 'Bangus',
          unit: 'kg',
          orderedQty: 2.0,
          actualWeight: 2.15,
          extraAmount: 15.0,
          onUpdated: (o) => updatedTotal = o.total,
        ),
      )));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Approve extra'));
      await tester.pumpAndSettle();

      expect(approvedCalled, isTrue);
      expect(updatedTotal, 215.0);
    }, () => client);
  });

  testWidgets('NeedOffersScreen lists offers and accepts with price-change confirmation', (tester) async {
    var decideCalls = 0;
    final client = MockClient((req) async {
      if (req.method == 'GET') {
        return http.Response(
          jsonEncode({
            'id': 4,
            'commodity_code': 'tomato',
            'quantity': '10.00',
            'unit': 'kg',
            'status': 'PARTIAL',
            'offers': [
              {
                'id': 21,
                'seller_name': 'Mang Ben Farm',
                'product_name': 'Tomato',
                'quantity': '10.00',
                'unit_price': '60.00',
                'status': 'ACCEPTED',
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      decideCalls++;
      return http.Response(
        jsonEncode({'order': {'id': 91}}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(_app(NeedOffersScreen(
        needId: 4,
        title: 'Tomato',
        repository: NeedsRepository(),
      )));
      await tester.pumpAndSettle();

      expect(find.text('Mang Ben Farm'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('need-accept-offers')));
      await tester.pumpAndSettle();
      expect(decideCalls, 1);
    }, () => client);
  });
}
