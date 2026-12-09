import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bagsak_ani/generated/app_localizations.dart';
import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/models/product_variant.dart';
import 'package:bagsak_ani/widgets/product_options_sheet.dart';

Widget _app(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );

void main() {
  test('isFarmProduceCategory classifies farm vs non-farm categories', () {
    expect(isFarmProduceCategory('Vegetables'), isTrue);
    expect(isFarmProduceCategory('Fruits'), isTrue);
    expect(isFarmProduceCategory('Rice & Grains'), isTrue);
    expect(isFarmProduceCategory('Fresh Fish'), isTrue);
    expect(isFarmProduceCategory(''), isTrue);
    expect(isFarmProduceCategory('Apparel'), isFalse);
    expect(isFarmProduceCategory('Handicrafts'), isFalse);
    expect(isFarmProduceCategory('Farm Tools'), isFalse);
  });

  testWidgets('ProductOptionsSheet shows Size or grade and hides Colour for farm products', (tester) async {
    final mango = Product(
      id: 1,
      name: 'Guimaras Mango',
      seller: 'Mang Ben',
      price: 120,
      category: 'Fruits',
      unit: 'kg',
      image: '',
      quantity: 20,
      variants: const [
        ProductVariant(id: 10, color: 'Yellow', size: 'Class A', stock: 10, price: 150),
        ProductVariant(id: 11, color: 'Yellow', size: 'Class B', stock: 10, price: 100),
      ],
    );

    await tester.pumpWidget(_app(ProductOptionsSheet(product: mango)));
    await tester.pumpAndSettle();

    expect(find.text('Size or grade'), findsOneWidget);
    expect(find.text('Color'), findsNothing);
    expect(find.textContaining('Class A'), findsOneWidget);
    expect(find.textContaining('150'), findsWidgets);
    expect(find.textContaining('Class B'), findsOneWidget);
    expect(find.textContaining('100'), findsWidgets);
  });

  testWidgets('ProductOptionsSheet still shows Color and Size for non-farm products', (tester) async {
    final shirt = Product(
      id: 2,
      name: 'Farm Shirt',
      seller: 'Coop',
      price: 250,
      category: 'Apparel',
      unit: 'piece',
      image: '',
      quantity: 10,
      variants: const [
        ProductVariant(id: 20, color: 'Green', size: 'Large', stock: 5, price: 250),
      ],
    );

    await tester.pumpWidget(_app(ProductOptionsSheet(product: shirt)));
    await tester.pumpAndSettle();

    expect(find.text('Color'), findsOneWidget);
    expect(find.text('Size'), findsOneWidget);
    expect(find.text('Size or grade'), findsNothing);
  });
}
