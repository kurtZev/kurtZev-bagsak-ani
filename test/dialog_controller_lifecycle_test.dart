import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/screens/seller/seller_tools_screen.dart';
import 'package:bagsak_ani/widgets/product_selling_options.dart';

import 'responsive_overflow_test.dart' show hostApp, installFakeImageHttp;

/// A dialog's text fields stay mounted while the dialog animates out. The
/// controllers behind them must outlive that animation: disposing them as soon
/// as showDialog returns makes the closing TextField touch a disposed
/// controller, and the half-torn-down tree then fails Flutter's
/// `_dependents.isEmpty` check (red screen).
void main() {
  installFakeImageHttp();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  // Locations endpoint: an empty list the seller may add to.
  final backend = MockClient((request) async {
    if (request.url.path == '/api/sellers/me/locations/') {
      return http.Response(
        request.method == 'GET'
            ? '{"results": [], "can_manage": true, "limit": 3}'
            : '{"id": 1}',
        request.method == 'GET' ? 200 : 201,
        headers: {'content-type': 'application/json'},
      );
    }
    return http.Response('{}', 200, headers: {'content-type': 'application/json'});
  });

  for (final button in ['Cancel', 'Save']) {
    testWidgets('closing Add location with $button tears down cleanly',
        (tester) => http.runWithClient(() async {
      await tester.pumpWidget(hostApp(const SellerLocationsScreen()));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      await tester.tap(find.byIcon(Icons.add_location_alt_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Add location'), findsWidgets);

      // Focus a field and type, as a seller would, so the closing TextField
      // has a focus change and a non-empty controller to react to.
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Stall 4');
      await tester.pump();

      await tester.tap(find.text(button));
      // Walk through the dialog's exit animation frame by frame.
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(seconds: 1));

      expect(tester.takeException(), isNull);
      expect(find.widgetWithText(TextField, 'Name'), findsNothing);
    }, () => backend));
  }

  for (final removed in [0, 1]) {
    testWidgets('removing bulk tier $removed while its field is focused',
        (tester) async {
      final options = SellingOptionsController();
      addTearDown(options.dispose);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ProductSellingOptions(controller: options),
          ),
        ),
      ));
      await tester.tap(find.text('Add bulk tier'));
      await tester.pump();
      await tester.tap(find.text('Add bulk tier'));
      await tester.pump();

      final minQty = find.widgetWithText(TextField, 'Min qty');
      await tester.enterText(minQty.at(removed), '10');
      await tester.pump();

      await tester.tap(find.byTooltip('Remove tier').at(removed));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }

      expect(tester.takeException(), isNull);
      expect(options.tiers, hasLength(1));
      expect(minQty, findsOneWidget);
    });
  }
}
