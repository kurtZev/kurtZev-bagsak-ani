import 'package:bagsak_ani/models/geo_point.dart';
import 'package:bagsak_ani/models/seller.dart';
import 'package:bagsak_ani/screens/home/home_screen.dart';
import 'package:bagsak_ani/screens/location/location_picker_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_dashboard_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_navigation.dart';
import 'package:bagsak_ani/screens/seller/seller_product_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_profile_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_shop_map_screen.dart';
import 'package:bagsak_ani/screens/stores/nearby_stores_screen.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'responsive_overflow_test.dart'
    show hostApp, installFakeImageHttp, kLongProfile;

const shopPoint = GeoPoint(10.9, 122.71);
const movedPoint = GeoPoint(10.91234, 122.72345);

Seller shop({GeoPoint? point, String address = 'Barotac Nuevo, Iloilo'}) {
  return Seller.fromJson({
    'id': 7,
    'shop_name': 'Green Harvest Farm',
    'address': address,
    'barangay': 'Poblacion',
    if (point != null) 'latitude': point.latitude.toStringAsFixed(6),
    if (point != null) 'longitude': point.longitude.toStringAsFixed(6),
  });
}

/// Stands in for PATCH /api/sellers/me/: stores what was sent and returns it
/// the way the server would, so reloading reads the persisted pin.
class FakeShopBackend {
  Seller? stored;
  final List<({GeoPoint point, String address, String? barangay})> saves = [];
  Object? failNextSaveWith;

  FakeShopBackend(this.stored);

  Future<Seller?> load() async => stored;

  Future<Seller> save({
    required GeoPoint point,
    required String address,
    String? barangay,
  }) async {
    saves.add((point: point, address: address, barangay: barangay));
    final failure = failNextSaveWith;
    if (failure != null) {
      failNextSaveWith = null;
      throw failure;
    }
    stored = Seller.fromJson({
      'id': 7,
      'shop_name': 'Green Harvest Farm',
      'address': address,
      'barangay': barangay ?? '',
      'latitude': point.latitude.toStringAsFixed(6),
      'longitude': point.longitude.toStringAsFixed(6),
    });
    return stored!;
  }
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

void setSize(WidgetTester tester, double width, double height) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
}

Future<void> pumpShopMap(
  WidgetTester tester,
  FakeShopBackend backend, {
  LocationPickerResult? pick,
  double width = 412,
  double height = 860,
}) async {
  setSize(tester, width, height);
  await tester.pumpWidget(MaterialApp(
    home: SellerShopMapScreen(
      shopLoader: backend.load,
      locationSaver: backend.save,
      locationPicker: (context, current) async => pick,
    ),
  ));
  await settle(tester);
}

Future<void> saveThroughSheet(WidgetTester tester) async {
  await tester.tap(find.text('Save pickup point'));
  await settle(tester);
}

void main() {
  installFakeImageHttp();

  setUp(() {
    authProvider.debugSeedUserData(kLongProfile, mode: 'seller');
  });

  group('Seller Map screen (add / edit shop location)', () {
    testWidgets('a seller with no pin can set one, and it is saved', (tester) async {
      final backend = FakeShopBackend(shop());
      await pumpShopMap(
        tester,
        backend,
        pick: const LocationPickerResult(
          location: ResolvedLocation(
            point: movedPoint,
            address: 'Sohoton, Barotac Nuevo, Iloilo',
          ),
        ),
      );

      expect(find.text('Not on map'), findsOneWidget);
      expect(find.text('No pickup point saved yet.'), findsOneWidget);

      await tester.tap(find.text('Set your pickup point'));
      await settle(tester);

      expect(find.text('Confirm pickup point'), findsOneWidget);
      expect(find.text('Coordinates: ${movedPoint.formattedCoordinates}'), findsOneWidget);
      await saveThroughSheet(tester);

      expect(backend.saves, hasLength(1));
      expect(backend.saves.single.point, movedPoint);
      expect(backend.saves.single.address, 'Sohoton, Barotac Nuevo, Iloilo');
      expect(backend.saves.single.barangay, 'Poblacion');

      // The UI shows the server's saved pin, not just local state.
      expect(find.text('On the map'), findsOneWidget);
      expect(find.text(movedPoint.formattedCoordinates), findsOneWidget);
      expect(find.text('Change your pickup point'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('reopening the screen loads the saved pin from the backend',
        (tester) async {
      final backend = FakeShopBackend(shop(point: shopPoint));
      await pumpShopMap(tester, backend);

      expect(find.text('On the map'), findsOneWidget);
      expect(find.text(shopPoint.formattedCoordinates), findsOneWidget);
      expect(find.text('Change your pickup point'), findsOneWidget);

      // A fresh screen instance (app restart / re-login / mode switch) reads
      // the same persisted value.
      await tester.pumpWidget(const SizedBox());
      await pumpShopMap(tester, backend);
      expect(find.text(shopPoint.formattedCoordinates), findsOneWidget);
    });

    testWidgets('editing moves the existing pin', (tester) async {
      final backend = FakeShopBackend(shop(point: shopPoint));
      await pumpShopMap(
        tester,
        backend,
        pick: const LocationPickerResult(
          location: ResolvedLocation(point: movedPoint, address: 'New Road'),
        ),
      );

      await tester.tap(find.text('Change your pickup point'));
      await settle(tester);
      await saveThroughSheet(tester);

      expect(backend.stored!.location, movedPoint);
      expect(find.text(movedPoint.formattedCoordinates), findsOneWidget);
      expect(find.text(shopPoint.formattedCoordinates), findsNothing);
    });

    testWidgets('an unresolved address never replaces the saved address',
        (tester) async {
      final backend = FakeShopBackend(shop(point: shopPoint));
      await pumpShopMap(
        tester,
        backend,
        pick: LocationPickerResult(
          location: ResolvedLocation(
            point: movedPoint,
            // What the picker returns when reverse geocoding failed.
            address: movedPoint.formattedCoordinates,
          ),
        ),
      );

      await tester.tap(find.text('Change your pickup point'));
      await settle(tester);
      await saveThroughSheet(tester);

      expect(backend.saves.single.address, 'Barotac Nuevo, Iloilo');
    });

    testWidgets('cancelling the picker or the sheet saves nothing', (tester) async {
      final backend = FakeShopBackend(shop(point: shopPoint));
      await pumpShopMap(tester, backend); // picker returns null

      await tester.tap(find.text('Change your pickup point'));
      await settle(tester);
      expect(find.text('Confirm pickup point'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await pumpShopMap(
        tester,
        backend,
        pick: const LocationPickerResult(
          location: ResolvedLocation(point: movedPoint, address: 'X'),
        ),
      );
      await tester.tap(find.text('Change your pickup point'));
      await settle(tester);
      await tester.tap(find.text('Cancel'));
      await settle(tester);

      expect(backend.saves, isEmpty);
      expect(backend.stored!.location, shopPoint);
    });

    testWidgets('a failed save is shown visibly and Try Again retries it',
        (tester) async {
      final backend = FakeShopBackend(shop(point: shopPoint))
        ..failNextSaveWith = ApiException(
          'You can only update your own farm location.',
          statusCode: 403,
        );
      await pumpShopMap(
        tester,
        backend,
        pick: const LocationPickerResult(
          location: ResolvedLocation(point: movedPoint, address: 'New Road'),
        ),
      );

      await tester.tap(find.text('Change your pickup point'));
      await settle(tester);
      await saveThroughSheet(tester);

      expect(
        find.text('Not saved: You can only update your own farm location.'),
        findsOneWidget,
      );
      // Still the old, persisted pin.
      expect(find.text(shopPoint.formattedCoordinates), findsOneWidget);

      await tester.tap(find.text('Try Again'));
      await settle(tester);

      expect(backend.saves, hasLength(2));
      expect(find.textContaining('Not saved:'), findsNothing);
      expect(find.text(movedPoint.formattedCoordinates), findsOneWidget);
    });

    testWidgets('a load failure is visible with a working retry', (tester) async {
      var calls = 0;
      setSize(tester, 412, 860);
      await tester.pumpWidget(MaterialApp(
        home: SellerShopMapScreen(
          shopLoader: () async {
            calls++;
            if (calls == 1) throw NetworkException();
            return shop(point: shopPoint);
          },
          locationSaver: FakeShopBackend(null).save,
        ),
      ));
      await settle(tester);

      expect(find.text('Could not load your shop'), findsOneWidget);
      await tester.tap(find.text('Try Again'));
      await settle(tester);

      expect(find.text(shopPoint.formattedCoordinates), findsOneWidget);
    });

    testWidgets('an account without a seller profile is told so', (tester) async {
      await pumpShopMap(tester, FakeShopBackend(null));
      expect(find.text('No seller profile yet'), findsOneWidget);
      expect(find.text('Set your pickup point'), findsNothing);
    });

    testWidgets('lays out on small, normal and wide screens', (tester) async {
      for (final size in const [Size(320, 568), Size(412, 860), Size(1280, 800)]) {
        await pumpShopMap(
          tester,
          FakeShopBackend(shop(point: shopPoint)),
          width: size.width,
          height: size.height,
        );
        expect(find.text('Change your pickup point'), findsOneWidget, reason: '$size');
        expect(tester.takeException(), isNull, reason: '$size');
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('Seller navigation is separate from buyer navigation', () {
    testWidgets('seller bottom nav has its own Map that opens the Seller Map',
        (tester) async {
      for (final width in const [320.0, 412.0, 768.0]) {
        setSize(tester, width, 800);
        await tester.pumpWidget(hostApp(const SellerDashboardScreen()));
        await settle(tester);

        final nav = find.byKey(const ValueKey('seller-bottom-nav'));
        expect(nav, findsOneWidget, reason: '${width}px');
        for (final label in ['My harvest', 'Orders', 'Map', 'Profile']) {
          expect(
            find.descendant(of: nav, matching: find.text(label)),
            findsOneWidget,
            reason: '$label at ${width}px',
          );
        }
        // Products moved to the dashboard's Products card.
        expect(find.byKey(const ValueKey('seller-nav-Products')), findsNothing);
        // No buyer destinations in Seller Mode.
        for (final label in ['Cart', 'Categories', 'Home']) {
          expect(find.descendant(of: nav, matching: find.text(label)), findsNothing);
        }
        expect(find.byKey(const ValueKey('buyer-nav-Map')), findsNothing);
        expect(tester.takeException(), isNull, reason: '${width}px');
      }

      await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('seller-bottom-nav')),
        matching: find.text('Map'),
      ));
      await settle(tester);

      expect(find.byType(SellerShopMapScreen), findsOneWidget);
      expect(find.byType(NearbyStoresScreen), findsNothing);
    });

    testWidgets('desktop seller sidebar has a Pickup point map entry',
        (tester) async {
      setSize(tester, 1440, 900);
      await tester.pumpWidget(hostApp(const SellerDashboardScreen()));
      await settle(tester);

      final entry = find.text('Pickup point map');
      expect(entry, findsOneWidget);
      await tester.tap(entry);
      await settle(tester);

      expect(find.byType(SellerShopMapScreen), findsOneWidget);
    });

    testWidgets('seller profile uses the seller nav, not the buyer nav',
        (tester) async {
      setSize(tester, 412, 860);
      await tester.pumpWidget(hostApp(const SellerProfileScreen()));
      await settle(tester);

      final nav = find.byKey(const ValueKey('seller-bottom-nav'));
      expect(nav, findsOneWidget);
      expect(find.descendant(of: nav, matching: find.text('Cart')), findsNothing);

      await tester.tap(find.descendant(of: nav, matching: find.text('Map')));
      await settle(tester);
      expect(find.byType(SellerShopMapScreen), findsOneWidget);
    });

    testWidgets('buyer Map still opens the buyer map, never the Seller Map',
        (tester) async {
      authProvider.debugSeedUserData(kLongProfile, mode: 'buyer');
      setSize(tester, 412, 860);
      await tester.pumpWidget(hostApp(const HomeScreen()));
      await settle(tester);

      expect(find.byKey(const ValueKey('seller-bottom-nav')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('buyer-nav-Map')));
      await settle(tester);

      expect(find.byType(NearbyStoresScreen), findsOneWidget);
      expect(find.byType(SellerShopMapScreen), findsNothing);
    });

    testWidgets('Products card opens the product list; cards stay equal',
        (tester) async {
      for (final scale in const [1.0, 2.0]) {
        for (final width in const [320.0, 360.0, 412.0]) {
          setSize(tester, width, 800);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await tester.pumpWidget(hostApp(const SellerDashboardScreen()));
          await settle(tester);

          final card = find.byKey(const Key('dashboardProductsCard'));
          expect(card, findsOneWidget, reason: '${width}px @${scale}x');
          // Sales, Active Orders and Products share one height.
          final heights = ['Sales', 'Active Orders']
              .map((label) => tester
                  .getSize(find
                      .ancestor(of: find.text(label), matching: find.byType(Material))
                      .first)
                  .height)
              .toList();
          final productsHeight = tester
              .getSize(find
                  .descendant(of: card, matching: find.byType(Material))
                  .first)
              .height;
          for (final h in heights) {
            expect(h, productsHeight, reason: '${width}px @${scale}x');
          }
          expect(tester.takeException(), isNull, reason: '${width}px @${scale}x');
          await tester.pumpWidget(const SizedBox());
        }
      }

      setSize(tester, 412, 860);
      await tester.pumpWidget(hostApp(const SellerDashboardScreen()));
      await settle(tester);
      await tester.ensureVisible(find.byKey(const Key('dashboardProductsCard')));
      await tester.tap(find.byKey(const Key('dashboardProductsCard')));
      await settle(tester);
      expect(find.byType(SellerProductScreen), findsOneWidget);
    });

    test('every seller tab has exactly one destination', () {
      expect(SellerNavTab.values.map((t) => t.name).toList(),
          ['dashboard', 'orders', 'map', 'profile']);
    });
  });
}
