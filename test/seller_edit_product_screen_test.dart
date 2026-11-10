import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/models/product_image.dart';
import 'package:bagsak_ani/screens/seller/product_repository_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_edit_product_screen.dart';
import 'package:bagsak_ani/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Product createSampleProduct({
    int id = 1,
    String name = 'Sweet corn',
    double price = 50.0,
    double quantity = 97.0,
    String unit = 'kg',
    String category = 'Grains',
    int? categoryId = 1,
    String description = 'Fresh sweet corn from Iloilo',
    List<ProductImage> images = const [],
    DateTime? harvestDate,
  }) {
    return Product(
      id: id,
      name: name,
      sellerName: 'Farmer Juan',
      sellerLocation: 'Iloilo',
      sellerRating: '5.0',
      sellerImage: '',
      variants: [],
      images: images,
      sellerDeliveryEnabled: true,
      sellerPhone: '',
      sellerAddress: '',
      category: category,
      categoryId: categoryId,
      price: price,
      quantity: quantity,
      unit: unit,
      description: description,
      harvestDate: harvestDate,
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
  }

  testWidgets('Primary Bug Fix: Edit Product screen displays all form fields and Save Changes at the bottom',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final product = createSampleProduct();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: SellerEditProductScreen(product: product),
      ),
    );

    await tester.pumpAndSettle();

    // Verify AppBar
    expect(find.text('Edit Product'), findsOneWidget);

    // Verify Save Changes button is present and located near the bottom of the screen
    final saveButtonFinder = find.widgetWithText(ElevatedButton, 'Save Changes');
    expect(saveButtonFinder, findsOneWidget);

    final saveButtonBox = tester.renderObject(saveButtonFinder) as RenderBox;
    final saveButtonPosition = saveButtonBox.localToGlobal(Offset.zero);
    // On 1200 logical height, the button should be pinned at the bottom (y > 1000), NOT in the middle (~600)
    expect(saveButtonPosition.dy, greaterThan(1000.0));

    // Name controller has 'Sweet corn'
    final nameField = find.widgetWithText(TextFormField, 'Sweet corn');
    expect(nameField, findsOneWidget);

    // Category shows 'Grains'
    expect(find.text('Grains'), findsWidgets);

    // The rest of the form sits below the freshness panel (whose AI disclaimer
    // makes it taller), so scroll each field into view instead of assuming
    // fixed pixel positions.
    Future<void> scrollTo(Finder finder) async {
      await tester.scrollUntilVisible(finder, 150, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(finder, findsOneWidget);
    }

    // Price controller has '50.00'
    await scrollTo(find.widgetWithText(TextFormField, '50.00'));

    // Stock, description, harvest date and delivery
    await scrollTo(find.widgetWithText(TextFormField, '97'));
    await scrollTo(find.widgetWithText(TextFormField, 'Fresh sweet corn from Iloilo'));
    await scrollTo(find.text('Harvest Date'));
    await scrollTo(find.text('Available for Delivery'));

    // Save Changes stays pinned at the bottom after scrolling.
    expect(tester.getRect(saveButtonFinder).top, greaterThan(1000.0));
  });

  testWidgets('Edit Product handles products without images safely', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final product = createSampleProduct(images: []);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: SellerEditProductScreen(product: product),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Product Photos'), findsOneWidget);
    expect(find.byIcon(Icons.add_a_photo_outlined), findsOneWidget);
  });

  testWidgets('Edit Product handles products with images', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final product = createSampleProduct(
      images: [
        ProductImage(id: 101, image: 'https://example.com/corn.jpg', isPrimary: true, displayOrder: 0),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: SellerEditProductScreen(product: product),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Product Photos'), findsOneWidget);
    expect(find.byKey(const ValueKey('existing-101')), findsOneWidget);
  });

  testWidgets('Validation prevents submitting invalid price or stock', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final product = createSampleProduct();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: SellerEditProductScreen(product: product),
      ),
    );

    await tester.pumpAndSettle();

    // Clear price field (scrolled into view: it sits below the freshness panel)
    final priceFinder = find.widgetWithText(TextFormField, '50.00');
    await tester.scrollUntilVisible(priceFinder, 150, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.enterText(priceFinder, '');
    await tester.pumpAndSettle();

    // Tap Save Changes
    final saveButtonFinder = find.widgetWithText(ElevatedButton, 'Save Changes');
    await tester.tap(saveButtonFinder);
    await tester.pumpAndSettle();

    expect(find.text('Price is required'), findsOneWidget);
  });

  testWidgets('Handles keyboard inset without RenderFlex overflow', (tester) async {
    final product = createSampleProduct();

    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: SellerEditProductScreen(product: product),
      ),
    );

    await tester.pumpAndSettle();

    // Simulate keyboard opening (800 physical pixels inset)
    tester.view.viewInsets = const FakeViewPadding(bottom: 800.0);
    await tester.pumpAndSettle();

    expect(find.text('Save Changes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Edit Product keeps decimal stock instead of truncating it', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: SellerEditProductScreen(product: createSampleProduct(quantity: 3.75)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView).first, const Offset(0, -400));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextFormField, '3.75'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '3'), findsNothing);
  });

  testWidgets('Harvest date picker opens for a product harvested years ago', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: SellerEditProductScreen(
          product: createSampleProduct(harvestDate: DateTime(2020, 1, 15)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dateField = find.ancestor(
      of: find.byIcon(Icons.keyboard_arrow_down),
      matching: find.byType(InkWell),
    );
    await tester.scrollUntilVisible(find.text('Harvest Date'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.drag(find.byType(ListView).first, const Offset(0, -150));
    await tester.pumpAndSettle();

    // The harvest-date row is the InkWell that sits right under its label.
    final labelY = tester.getCenter(find.text('Harvest Date')).dy;
    final candidates = dateField.evaluate().map((e) => find.byWidget(e.widget)).where((f) {
      final y = tester.getCenter(f).dy;
      return y > labelY && y < labelY + 80;
    }).toList();
    expect(candidates, isNotEmpty);
    await tester.tap(candidates.first);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(DatePickerDialog), findsOneWidget);
  });
}
