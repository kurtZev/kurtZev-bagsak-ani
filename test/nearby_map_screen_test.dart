import 'package:bagsak_ani/models/geo_point.dart';
import 'package:bagsak_ani/models/nearby_store.dart';
import 'package:bagsak_ani/screens/home/home_screen.dart';
import 'package:bagsak_ani/screens/product/seller_shop_screen.dart';
import 'package:bagsak_ani/screens/stores/nearby_stores_screen.dart';
import 'package:bagsak_ani/services/location_service.dart';
import 'package:bagsak_ani/services/store_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'responsive_overflow_test.dart' show hostApp, installFakeImageHttp;

// The buyer stands in Barotac Nuevo. Stores sit at their own saved pins.
const buyerPoint = GeoPoint(10.894, 122.7034);

NearbyStore store(
  int id,
  String name, {
  required String lat,
  required String lon,
  String category = '',
  List<String> products = const [],
  bool? isOpen,
  String barangay = '',
}) {
  return NearbyStore.tryFromJson({
    'id': id,
    'store_name': name,
    'category': category,
    'address': 'Barotac Nuevo, Iloilo',
    'barangay': barangay,
    'latitude': lat,
    'longitude': lon,
    'is_open': isOpen,
    'product_categories': products,
  })!;
}

final green = store(1, 'Green Harvest Farm',
    lat: '10.895000', lon: '122.704000', category: 'Vegetables',
    products: ['Vegetables'], isOpen: true, barangay: 'Poblacion');
final coastal = store(2, 'Coastal Fish Stall',
    lat: '10.910000', lon: '122.712000', products: ['Fish', 'Meat'],
    isOpen: false);
final orchard = store(3, 'Mango Orchard',
    lat: '10.966000', lon: '122.703400', products: ['Fruits']);

class FakeBackend {
  List<NearbyStore> all;
  final List<String> searches = [];
  FakeBackend(this.all);

  Future<NearbyStoresResult> load({GeoPoint? origin, required String search}) async {
    searches.add(search);
    final term = search.trim().toLowerCase();
    final matches = term.isEmpty
        ? all
        : all.where((s) =>
            s.storeName.toLowerCase().contains(term) ||
            s.allCategories.any((c) => c.toLowerCase().contains(term))).toList();
    // Like the API without buyer coordinates: no distances, the screen
    // measures them from the buyer's real fix.
    return NearbyStoresResult(stores: matches, hasBuyerLocation: false);
  }
}

class FakeLocator {
  final GeoPoint? point;
  final LocationPermissionState failure;
  final List<bool> prompts = [];
  FakeLocator.at(this.point) : failure = LocationPermissionState.granted;
  FakeLocator.failing(this.failure) : point = null;

  Future<GeoPoint> call({required bool allowPrompt}) async {
    prompts.add(allowPrompt);
    if (point != null) return point!;
    throw LocationUnavailableException(failure.message, failure);
  }
}

Future<void> pumpMap(
  WidgetTester tester, {
  required FakeBackend backend,
  required FakeLocator locator,
  List<(GeoPoint?, GeoPoint)>? directionsCalls,
  double width = 412,
  double height = 860,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);

  await tester.pumpWidget(MaterialApp(
    home: NearbyStoresScreen(
      embedded: true,
      storeLoader: backend.load,
      buyerLocator: locator.call,
      directionsLauncher: ({GeoPoint? origin, required GeoPoint destination}) async {
        directionsCalls?.add((origin, destination));
        return true;
      },
    ),
  ));
  await settle(tester);
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

/// Scrolls the horizontal chip row until [label] is built and on screen. The
/// test font is much wider than Poppins, so later chips start off-screen.
Future<Finder> chip(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.dragUntilVisible(
    target,
    find.byType(ListView).first,
    const Offset(-120, 0),
    maxIteration: 40,
  );
  await tester.pump();
  return target;
}

Future<void> openListView(WidgetTester tester) async {
  await tester.tap(find.text('List View'));
  await settle(tester);
}

List<String> listedNames(WidgetTester tester) {
  final names = <String>[];
  for (final name in ['Green Harvest Farm', 'Coastal Fish Stall', 'Mango Orchard']) {
    if (find.text(name).evaluate().isNotEmpty) names.add(name);
  }
  return names;
}

void main() {
  installFakeImageHttp();

  setUp(NearbyStoresScreen.resetSessionState);

  group('Buyer Map screen', () {
    testWidgets('shows the search bar, chips and store data', (tester) async {
      await pumpMap(tester,
          backend: FakeBackend([green, coastal, orchard]),
          locator: FakeLocator.at(buyerPoint));

      expect(find.text('Search stores near you...'), findsOneWidget);
      expect(find.text('3 stores nearby'), findsOneWidget);
      expect(find.text('List View'), findsOneWidget);
      // Chips scroll horizontally; categories come from the stores, once each.
      for (final label in ['All Stores', 'Fish', 'Fruits', 'Meat', 'Vegetables']) {
        expect(await chip(tester, label), findsOneWidget, reason: label);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('list view sorts nearest first from the buyer\'s real fix',
        (tester) async {
      await pumpMap(tester,
          backend: FakeBackend([orchard, coastal, green]),
          locator: FakeLocator.at(buyerPoint));
      await openListView(tester);

      final greenY = tester.getTopLeft(find.text('Green Harvest Farm')).dy;
      final coastalY = tester.getTopLeft(find.text('Coastal Fish Stall')).dy;
      expect(greenY, lessThan(coastalY));
      expect(find.textContaining('Nearby'), findsWidgets);
      expect(find.text('Open'), findsOneWidget);
      expect(find.text('Closed'), findsOneWidget);
    });

    testWidgets('permission denied: no fake location, stores still browsable',
        (tester) async {
      await pumpMap(tester,
          backend: FakeBackend([green, coastal]),
          locator: FakeLocator.failing(LocationPermissionState.denied));

      expect(find.textContaining('Location permission was not allowed'), findsOneWidget);
      expect(find.text('Allow Location'), findsOneWidget);

      await openListView(tester);
      expect(listedNames(tester), containsAll(['Green Harvest Farm', 'Coastal Fish Stall']));
      expect(find.text('Distance unavailable'), findsWidgets);
      expect(find.textContaining('km away'), findsNothing);
    });

    testWidgets('permanently denied offers the settings shortcut', (tester) async {
      await pumpMap(tester,
          backend: FakeBackend([green]),
          locator: FakeLocator.failing(LocationPermissionState.deniedForever));

      expect(find.text('Open Settings'), findsOneWidget);
    });

    testWidgets('the permission dialog is auto-requested only once per session',
        (tester) async {
      final locator = FakeLocator.failing(LocationPermissionState.denied);
      await pumpMap(tester, backend: FakeBackend([green]), locator: locator);
      await tester.pumpWidget(const SizedBox());
      await pumpMap(tester, backend: FakeBackend([green]), locator: locator);

      expect(locator.prompts, [true, false]);
    });

    testWidgets('category chips filter the stores and survive a search',
        (tester) async {
      final backend = FakeBackend([green, coastal, orchard]);
      await pumpMap(tester, backend: backend, locator: FakeLocator.at(buyerPoint));
      await openListView(tester);

      await tester.tap(await chip(tester, 'Fish'));
      await settle(tester);
      expect(listedNames(tester), ['Coastal Fish Stall']);

      await tester.enterText(find.byType(TextField), 'mango');
      await tester.pump(const Duration(milliseconds: 500));
      await settle(tester);

      // Search + category combine: nothing matches both, and the chips stay.
      expect(backend.searches.last, 'mango');
      expect(listedNames(tester), isEmpty);
      expect(find.text('No matching stores'), findsOneWidget);
      expect(await chip(tester, 'Fish'), findsOneWidget);
      expect(await chip(tester, 'Vegetables'), findsOneWidget);
    });

    testWidgets('tapping a store opens its preview; Directions go buyer -> store',
        (tester) async {
      final calls = <(GeoPoint?, GeoPoint)>[];
      await pumpMap(tester,
          backend: FakeBackend([green, coastal]),
          locator: FakeLocator.at(buyerPoint),
          directionsCalls: calls);

      // Tap the marker itself (the map is centred on the buyer, next to it).
      await tester.tap(find.text('Green Harvest Farm'));
      await settle(tester);

      expect(find.text('View Store'), findsOneWidget);
      expect(find.text('Directions'), findsOneWidget);
      expect(find.text('Open'), findsOneWidget);
      expect(find.text('Brgy. Poblacion, Barotac Nuevo, Iloilo'), findsOneWidget);

      await tester.tap(find.text('Directions'));
      await settle(tester);

      expect(calls, hasLength(1));
      expect(calls.single.$1, buyerPoint, reason: 'start = buyer position');
      expect(calls.single.$2, green.point, reason: 'destination = store pin');
      expect(calls.single.$2, isNot(buyerPoint));
    });

    testWidgets('a short, slow drag lets the preview card spring back',
        (tester) async {
      await pumpMap(tester,
          backend: FakeBackend([green, coastal]),
          locator: FakeLocator.at(buyerPoint));
      await tester.tap(find.text('Green Harvest Farm'));
      await settle(tester);
      const greenAddress = 'Brgy. Poblacion, Barotac Nuevo, Iloilo';
      expect(find.text(greenAddress), findsOneWidget);
      final restingX = tester.getTopLeft(find.text(greenAddress)).dx;

      // Mid-drag, the card sits under the finger.
      final gesture =
          await tester.startGesture(tester.getCenter(find.text('View Store')));
      await gesture.moveBy(const Offset(-20, 0));
      await gesture.moveBy(const Offset(-30, 0));
      await tester.pump();
      expect(tester.getTopLeft(find.text(greenAddress)).dx,
          lessThan(restingX - 20));
      await tester.pump(const Duration(seconds: 1));
      await gesture.up();
      await settle(tester);
      expect(tester.getTopLeft(find.text(greenAddress)).dx, restingX);

      // 40px over 0.6s: under both the distance and the flick threshold.
      await tester.timedDrag(find.text('View Store'), const Offset(-40, 0),
          const Duration(milliseconds: 600));
      await settle(tester);

      expect(find.text(greenAddress), findsOneWidget);
      expect(tester.getTopLeft(find.text(greenAddress)).dx, restingX,
          reason: 'the card eases back to where it was');
    });

    testWidgets('dragging far enough or flicking moves to the next store',
        (tester) async {
      await pumpMap(tester,
          backend: FakeBackend([green, coastal]),
          locator: FakeLocator.at(buyerPoint));
      await tester.tap(find.text('Green Harvest Farm'));
      await settle(tester);
      const greenAddress = 'Brgy. Poblacion, Barotac Nuevo, Iloilo';

      // A slow drag past the distance threshold.
      await tester.timedDrag(find.text('View Store'), const Offset(-100, 0),
          const Duration(milliseconds: 1000));
      await settle(tester);
      expect(find.text(greenAddress), findsNothing);

      // A quick flick the other way comes back, whatever the distance.
      await tester.fling(find.text('View Store'), const Offset(60, 0), 1000);
      await settle(tester);
      expect(find.text(greenAddress), findsOneWidget);
    });

    testWidgets('View Store opens the matching seller shop page', (tester) async {
      await pumpMap(tester,
          backend: FakeBackend([green, coastal]),
          locator: FakeLocator.at(buyerPoint));
      await openListView(tester);

      // The second card's View Store button belongs to the second store.
      final shopButtons = find.text('View Store');
      expect(shopButtons, findsNWidgets(2));
      await tester.tap(shopButtons.at(1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final page = tester.widget<SellerShopScreen>(find.byType(SellerShopScreen));
      expect(page.sellerId, coastal.id);
      expect(page.sellerName, 'Coastal Fish Stall');
    });

    for (final width in [320.0, 360.0, 412.0, 768.0, 1024.0]) {
      testWidgets('no overflow with a store selected at ${width.toInt()}px',
          (tester) async {
        await pumpMap(tester,
            backend: FakeBackend([green, coastal, orchard]),
            locator: FakeLocator.failing(LocationPermissionState.denied),
            width: width,
            height: width < 700 ? 640 : 900);

        await tester.tap(find.text('Green Harvest Farm'));
        await settle(tester);
        expect(tester.takeException(), isNull);

        await openListView(tester);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('Buyer bottom navigation', () {
    testWidgets('Map is a visible nav item and opens the Map screen',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(hostApp(const HomeScreen()));
      await settle(tester);

      final mapNav = find.byKey(const ValueKey('buyer-nav-Map'));
      expect(mapNav, findsOneWidget);
      for (final label in ['Home', 'Orders', 'Profile']) {
        expect(find.byKey(ValueKey('buyer-nav-$label')), findsOneWidget);
      }
      // Cart and Messages moved to the top bar, so they are gone from the
      // bottom bar and appear exactly once at the top.
      for (final label in ['Cart', 'Chat', 'Messages']) {
        expect(find.byKey(ValueKey('buyer-nav-$label')), findsNothing);
      }
      expect(find.byKey(const ValueKey('top-nav-cart')), findsOneWidget);
      expect(find.byKey(const ValueKey('top-nav-messages')), findsOneWidget);
      expect(find.byKey(const ValueKey('top-nav-notifications')), findsOneWidget);

      await tester.tap(mapNav);
      await settle(tester);

      expect(find.byType(NearbyStoresScreen), findsOneWidget);
      expect(find.text('Search stores near you...'), findsOneWidget);
      // The nav stays visible on the Map tab, with Map selected.
      final semantics = tester.widget<Semantics>(mapNav);
      expect(semantics.properties.selected, isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
