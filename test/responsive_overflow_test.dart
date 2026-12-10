import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bagsak_ani/theme/theme_controller.dart';
import 'package:bagsak_ani/widgets/skeleton/skeleton_layouts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/models/review.dart';
import 'package:bagsak_ani/screens/seller/seller_dashboard_screen.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/cart_service.dart';
import 'package:bagsak_ani/services/notification_service.dart';
import 'package:bagsak_ani/theme/app_theme.dart';
import 'package:bagsak_ani/models/cart_item.dart';
import 'package:bagsak_ani/widgets/cart_item_card.dart';
import 'package:bagsak_ani/widgets/category_chip.dart';
import 'package:bagsak_ani/widgets/location_selector.dart';
import 'package:bagsak_ani/widgets/product_card.dart';
import 'package:bagsak_ani/widgets/product_options_sheet.dart';
import 'package:bagsak_ani/widgets/search_bar.dart';
import 'package:bagsak_ani/widgets/section_header.dart';
import 'package:bagsak_ani/widgets/star_rating.dart';
import 'package:bagsak_ani/widgets/responsive_layout.dart';
import 'package:bagsak_ani/widgets/review_card.dart';

/// A 1x1 transparent PNG, served for every `Image.network` in these tests so a
/// placeholder URL cannot fail the run with an unrelated image-load error.
final Uint8List _kTransparentPng = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

class _FakeImageHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _FakeHttpClient();
}

class _FakeHttpClient extends Fake implements HttpClient {
  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _FakeHttpClientRequest();

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeHttpClientRequest();

  /// flutter_map's tile provider closes its HTTP client on dispose, so the
  /// fake has to accept that rather than throwing out of a widget teardown.
  @override
  void close({bool force = false}) {}
}

class _FakeHttpClientRequest extends Fake implements HttpClientRequest {
  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  Future<HttpClientResponse> close() async => _FakeHttpClientResponse();
}

class _FakeHttpHeaders extends Fake implements HttpHeaders {
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _FakeHttpClientResponse extends Fake implements HttpClientResponse {
  @override
  int get statusCode => HttpStatus.ok;

  @override
  int get contentLength => _kTransparentPng.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(_kTransparentPng).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}

/// Widths BagSakAni must support, from the smallest Android phone still in use
/// up to a tablet / desktop window.
const List<double> kTestWidths = [320, 360, 390, 412, 480, 600, 768, 1024, 1440];

/// Deliberately long dynamic values - names, produce lists and addresses are
/// user supplied and must never be assumed short.
final Map<String, dynamic> kLongProfile = {
  'id': 1,
  'name': 'Precious Bernadette Villanueva-Porlas',
  'email': 'precious.villanueva.porlas@bagsakani-cooperative.example.com',
  'phone': '+63 917 555 0123',
  'is_seller': true,
  'seller_status': 'APPROVED',
  'seller_profile': {
    'id': 1,
    'status': 'APPROVED',
    'shop_name': 'Villanueva-Porlas Integrated Family Farm and Trading',
    'owner_name': 'Precious Bernadette Villanueva-Porlas',
    'seller_type': 'BUSINESS',
    'seller_type_display': 'Agri-Business / Cooperative Association',
    'produce_type': 'Corn, Rice, Root Crops and Leafy Vegetables',
    'address': 'Purok 5, Barangay Poblacion Norte, Banate, Iloilo, Region VI',
  },
};

/// Renders [child] at [width] and fails if any render object overflowed.
Future<void> pumpAtWidth(
  WidgetTester tester,
  Widget child, {
  required double width,
  double height = 900,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);

  await tester.pumpWidget(child);
  // Let one-shot animations and failed network futures settle without waiting
  // on the never-ending progress spinners.
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Widget hostApp(Widget child) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
      ChangeNotifierProvider<CartService>.value(value: cartService),
      ChangeNotifierProvider<NotificationService>.value(value: notificationService),
    ],
    // Same theme and text size as the real app, so overflows are checked at
    // the sizes people actually see.
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      // Follows the theme controller like main.dart, so a test that turns
      // on dark mode gets the dark text roles as well as the dark palette.
      darkTheme: AppTheme.dark(),
      themeMode: themeController.themeMode,
      builder: (context, app) =>
          AppTheme.comfortText(context, app ?? const SizedBox.shrink()),
      home: child,
    ),
  );
}

Product longProduct() => Product.fromJson({
      'id': 99,
      'name': 'Sweet Glutinous White Corn from the Highlands of Banate',
      'price': '1234567.00',
      'original_price': '1500000.00',
      'quantity': '250.00',
      'unit': 'sack (50 kilograms)',
      'is_available': true,
      'category': 'Vegetables and Root Crops',
      'seller': {
        'id': 2,
        'shop_name': 'Villanueva-Porlas Integrated Family Farm and Trading',
        'address': 'Purok 5, Barangay Poblacion Norte, Banate, Iloilo',
        'phone': '09171234567',
      },
    });

/// Serves a 1x1 PNG for every network image so placeholder URLs cannot fail a
/// layout test with an unrelated image-load error. Call from `main()`.
void installFakeImageHttp() {
  setUpAll(() => HttpOverrides.global = _FakeImageHttpOverrides());
  tearDownAll(() => HttpOverrides.global = null);
}

void main() {
  installFakeImageHttp();

  setUp(() {
    authProvider.debugSeedUserData(kLongProfile, mode: 'seller');
  });

  group('ResponsiveWrapGrid', () {
    testWidgets('never exceeds the available width and drops columns instead',
        (tester) async {
      for (final width in kTestWidths) {
        await pumpAtWidth(
          tester,
          MaterialApp(
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: ResponsiveWrapGrid(
                  minItemWidth: 104,
                  spacing: 9,
                  children: List.generate(
                    3,
                    (i) => Container(height: 60, color: Colors.green),
                  ),
                ),
              ),
            ),
          ),
          width: width,
        );

        final gridWidth = tester.getSize(find.byType(ResponsiveWrapGrid)).width;
        for (final item in tester.widgetList<SizedBox>(
          find.descendant(
            of: find.byType(ResponsiveWrapGrid),
            matching: find.byType(SizedBox),
          ),
        )) {
          expect(item.width, isNotNull, reason: 'width $width');
          expect(item.width! <= gridWidth, isTrue, reason: 'width $width');
        }
        expect(tester.takeException(), isNull, reason: 'width $width');
      }
    });

    testWidgets('falls back to a single column when space is tiny',
        (tester) async {
      await pumpAtWidth(
        tester,
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 90,
              child: ResponsiveWrapGrid(
                minItemWidth: 150,
                children: List.generate(
                  3,
                  (i) => Container(height: 40, color: Colors.green),
                ),
              ),
            ),
          ),
        ),
        width: 320,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Seller dashboard', () {
    testWidgets('renders without overflow across every supported width',
        (tester) async {
      for (final width in kTestWidths) {
        await pumpAtWidth(
          tester,
          hostApp(const SellerDashboardScreen()),
          width: width,
        );
        expect(
          tester.takeException(),
          isNull,
          reason: 'Seller dashboard overflowed at ${width}px',
        );
      }
    });

    testWidgets('exposes exactly one Switch Mode control per layout',
        (tester) async {
      for (final width in kTestWidths) {
        await pumpAtWidth(
          tester,
          hostApp(const SellerDashboardScreen()),
          width: width,
        );

        expect(
          find.text('Buyer Mode'),
          findsOneWidget,
          reason: 'expected a single mode switch at ${width}px',
        );
        expect(
          find.text('Switch to Buyer Mode'),
          findsNothing,
          reason: 'the duplicate switch card is gone (${width}px)',
        );
        expect(find.byIcon(Icons.swap_horiz_rounded), findsOneWidget,
            reason: 'only one switch control at ${width}px');
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('the remaining Switch Mode control is tappable', (tester) async {
      await pumpAtWidth(
        tester,
        hostApp(const SellerDashboardScreen()),
        width: 360,
      );

      final button = find.ancestor(
        of: find.text('Buyer Mode'),
        matching: find.byType(OutlinedButton),
      );
      expect(button, findsOneWidget);
      expect(
        tester.widget<OutlinedButton>(button).onPressed,
        isNotNull,
        reason: 'the surviving switch must still be wired up',
      );
    });
  });

  group('Shared widgets with long dynamic content', () {
    testWidgets('ProductCard', (tester) async {
      for (final width in [320.0, 360.0, 412.0]) {
        await pumpAtWidth(
          tester,
          hostApp(
            Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                // Narrowest realistic slot: a two-column product grid.
                child: SizedBox(
                  width: (width - 32 - 12) / 2,
                  child: ProductCard(product: longProduct()),
                ),
              ),
            ),
          ),
          width: width,
        );
        expect(tester.takeException(), isNull, reason: 'ProductCard @$width');
      }
    });

    testWidgets('ProductCard in the real grid with the largest text size',
        (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final width in [360.0, 412.0]) {
        await pumpAtWidth(
          tester,
          hostApp(
            Scaffold(
              body: Builder(
                builder: (context) => GridView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: 4,
                  gridDelegate: productGridDelegate(context),
                  itemBuilder: (_, _) => ProductCard(product: longProduct()),
                ),
              ),
            ),
          ),
          width: width,
        );
        expect(tester.takeException(), isNull,
            reason: 'ProductCard grid @$width with large text');
      }
    });

    testWidgets('ReviewCard', (tester) async {
      final review = Review.fromJson({
        'id': 1,
        'rating': 5,
        'comment':
            'Sobrang sariwa ang mais at napakabilis ng delivery, salamat po sa maayos na serbisyo!',
        'buyer_name': 'Ma. Cristina Dela Cruz-Villanueva',
        'created_at': '2026-01-05T10:00:00Z',
        'product_name': 'Sweet Glutinous White Corn from the Highlands',
      });

      for (final width in [320.0, 360.0]) {
        await pumpAtWidth(
          tester,
          hostApp(
            Scaffold(
              body: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: ReviewCard(review: review),
                ),
              ),
            ),
          ),
          width: width,
        );
        expect(tester.takeException(), isNull, reason: 'ReviewCard @$width');
      }
    });
  });

  group('Data-driven widgets with long content', () {
    // The narrowest realistic content slot on a 320px phone.
    const narrow = 320.0 - 32;

    Widget slot(Widget child, {double width = narrow}) => Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(width: width, child: child),
            ),
          ),
        );

    testWidgets('CartItemCard', (tester) async {
      await pumpAtWidth(
        tester,
        hostApp(slot(CartItemCard(
          item: CartItem(product: longProduct(), quantity: 999),
          onRemove: () {},
        ))),
        width: 320,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('CartItemCard shows the price per unit like the product card, not "each"', (tester) async {
      final p = Product(id: 7, name: 'Tomato', seller: 'Rodel', price: 66, category: 'Vegetables', unit: 'kg', image: '');
      await pumpAtWidth(
        tester,
        hostApp(slot(CartItemCard(item: CartItem(product: p, quantity: 1), onRemove: () {}))),
        width: 360,
      );
      expect(find.text('₱66 / kg'), findsOneWidget);
      expect(find.text('₱66 each'), findsNothing);
    });

    testWidgets('ProductOptionsSheet', (tester) async {
      await pumpAtWidth(
        tester,
        hostApp(Scaffold(
          body: ProductOptionsSheet(product: longProduct()),
        )),
        width: 320,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('RatingBreakdown and star rows', (tester) async {
      const summary = SellerRatingSummary(
        averageRating: 4.87,
        reviewCount: 12345,
        distribution: {5: 10000, 4: 1500, 3: 500, 2: 300, 1: 45},
      );
      await pumpAtWidth(
        tester,
        hostApp(slot(const Column(
          children: [
            RatingBreakdown(summary: summary),
            SizedBox(height: 12),
            StarRatingDisplay(rating: 4.87),
          ],
        ))),
        width: 320,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('small shared widgets', (tester) async {
      await pumpAtWidth(
        tester,
        hostApp(slot(Column(
          children: [
            const SectionHeader(
              title: 'Bagsak Presyo Surplus Deals in the 4th District',
            ),
            const SizedBox(height: 8),
            CategoryChip(
              label: 'Vegetables and Root Crops',
              onTap: () {},
            ),
            const SizedBox(height: 8),
            LocationSelector(
              location: 'Purok 5, Barangay Poblacion Norte, Banate, Iloilo',
              onTap: () {},
            ),
            const SizedBox(height: 8),
            AppSearchBar(controller: TextEditingController()),
          ],
        ))),
        width: 320,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
