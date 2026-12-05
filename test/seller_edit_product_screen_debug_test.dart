import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/screens/seller/seller_edit_product_screen.dart';
import 'package:bagsak_ani/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('renders all fields when heightFactor: 1.0 is set on Center', (tester) async {
    final product = Product(
      id: 1,
      name: 'Sweet corn',
      sellerName: 'Farmer Juan',
      sellerLocation: 'Iloilo',
      sellerRating: '5.0',
      sellerImage: '',
      variants: [],
      images: [],
      sellerDeliveryEnabled: true,
      sellerPhone: '',
      sellerAddress: '',
      category: 'Grains',
      price: 50.0,
      quantity: 97.0,
      unit: 'kg',
      description: 'Fresh corn',
      isAvailable: true,
      availableForDelivery: true,
      barangay: '',
      city: '',
      province: 'Iloilo',
      locationName: '',
      district: '',
      municipality: '',
      distanceTier: '',
      relevanceLabel: '',
      viewCount: 0,
      orderCount: 0,
      isBagsakPresyo: false,
      bagsakIsActive: false,
      bagsakReason: '',
      isBagsakCurrentlyActive: false,
      freshnessStatus: '',
      aiVerified: false,
      aiVerificationActive: false,
    );

    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    // Let's test what happens when SellerEditProductScreen is pumped!
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: SellerEditProductScreen(product: product),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsWidgets);
    expect(find.text('Save Changes'), findsOneWidget);
    expect(find.text('Edit Product'), findsOneWidget);
  });
}
