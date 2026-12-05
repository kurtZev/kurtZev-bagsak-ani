import 'package:bagsak_ani/models/geo_point.dart';
import 'package:bagsak_ani/models/nearby_store.dart';
import 'package:bagsak_ani/models/seller.dart';
import 'package:bagsak_ani/services/directions_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const buyer = GeoPoint(10.894, 122.7034);

  Map<String, dynamic> storeJson([Map<String, dynamic> overrides = const {}]) => {
        'id': 7,
        'store_name': 'Green Harvest Farm',
        'category': 'Vegetables',
        'address': 'Barotac Nuevo, Iloilo',
        'barangay': 'Sohoton',
        'latitude': '10.894000',
        'longitude': '122.703400',
        'is_open': true,
        'product_categories': ['Fish', 'Vegetables'],
        'product_count': 4,
        ...overrides,
      };

  group('NearbyStore map fields', () {
    test('reads open status, barangay and product categories', () {
      final store = NearbyStore.tryFromJson(storeJson())!;

      expect(store.isOpen, isTrue);
      expect(store.openStatusLabel, 'Open');
      expect(store.barangay, 'Sohoton');
      expect(store.productCategories, ['Fish', 'Vegetables']);
      expect(store.productCount, 4);
    });

    test('shows no open status when the seller has not set hours', () {
      final store = NearbyStore.tryFromJson(storeJson({'is_open': null}))!;

      expect(store.isOpen, isNull);
      expect(store.openStatusLabel, '');
    });

    test('identical opening and closing times read as all day', () {
      final store = NearbyStore.tryFromJson(storeJson({
        'opening_time': '00:00:00',
        'closing_time': '00:00:00',
      }))!;
      expect(store.openingHoursLabel, 'Open 24 hours');
    });

    test('closed stores say so', () {
      final store = NearbyStore.tryFromJson(storeJson({'is_open': false}))!;
      expect(store.openStatusLabel, 'Closed');
    });

    test('location line prefers the barangay with the address', () {
      final store = NearbyStore.tryFromJson(storeJson())!;
      expect(store.locationLabel, 'Brgy. Sohoton, Barotac Nuevo, Iloilo');

      final noBarangay =
          NearbyStore.tryFromJson(storeJson({'barangay': ''}))!;
      expect(noBarangay.locationLabel, 'Barotac Nuevo, Iloilo');
    });

    test('categories merge the store category with product categories', () {
      final store = NearbyStore.tryFromJson(storeJson())!;

      expect(store.allCategories, ['Vegetables', 'Fish']);
      expect(store.categorySummary, 'Vegetables • Fish');
      expect(store.matchesCategory('fish'), isTrue);
      expect(store.matchesCategory('Meat'), isFalse);
    });

    test('is nearby only with a real measured distance inside the radius', () {
      final store = NearbyStore.tryFromJson(storeJson())!;
      expect(store.isNearby, isFalse, reason: 'no distance measured yet');

      expect(store.withDistanceFrom(buyer).isNearby, isTrue);

      const farAway = GeoPoint(11.294, 122.7034); // ~44 km north
      expect(store.withDistanceFrom(farAway).isNearby, isFalse);
    });

    test('distance keeps the new fields intact', () {
      final measured =
          NearbyStore.tryFromJson(storeJson())!.withDistanceFrom(buyer);

      expect(measured.barangay, 'Sohoton');
      expect(measured.isOpen, isTrue);
      expect(measured.productCategories, ['Fish', 'Vegetables']);
    });

    test('distance labels use metres below a kilometre', () {
      expect(formatDistanceKm(0.35), '350 m');
      expect(formatDistanceKm(1.23), '1.2 km');
      expect(formatDistanceKm(3.5), '3.5 km');
    });
  });

  group('Seller store fields', () {
    test('reads barangay and open status from the shop payload', () {
      final seller = Seller.fromJson({
        'id': 3,
        'shop_name': 'Green Harvest Farm',
        'barangay': 'Sohoton',
        'is_open': false,
      });

      expect(seller.barangay, 'Sohoton');
      expect(seller.isOpen, isFalse);
    });
  });

  group('Directions', () {
    const store = GeoPoint(10.966, 122.7034);

    test('external link routes from the buyer to the saved store pin', () {
      final uri = directionsService.externalDirectionsUri(
        origin: buyer,
        destination: store,
      );

      expect(uri.scheme, 'https');
      expect(uri.queryParameters['origin'], '10.894000,122.703400');
      expect(uri.queryParameters['destination'], '10.966000,122.703400');
    });

    test('without a buyer location the navigation app picks the start', () {
      final uri = directionsService.externalDirectionsUri(destination: store);

      expect(uri.queryParameters.containsKey('origin'), isFalse);
      expect(uri.queryParameters['destination'], '10.966000,122.703400');
    });

    test('parses a road route from the routing service', () {
      final route = DirectionsService.parseOsrmRoute({
        'code': 'Ok',
        'routes': [
          {
            'distance': 8200.0,
            'duration': 660.0,
            'geometry': {
              'coordinates': [
                [122.7034, 10.894],
                [122.7040, 10.930],
                [122.7034, 10.966],
              ],
            },
          },
        ],
      })!;

      expect(route.isApproximate, isFalse);
      expect(route.points.first, buyer);
      expect(route.points.last, store);
      expect(route.distanceKm, closeTo(8.2, 0.001));
      expect(route.durationLabel, '11 min');
    });

    test('an unusable routing response yields no route', () {
      expect(DirectionsService.parseOsrmRoute({'code': 'NoRoute'}), isNull);
      expect(DirectionsService.parseOsrmRoute('garbage'), isNull);
    });

    test('the fallback is a clearly approximate straight line', () {
      final route = DirectionsService.straightLine(buyer, store);

      expect(route.isApproximate, isTrue);
      expect(route.points, [buyer, store]);
      expect(route.distanceKm, closeTo(8.0, 0.5));
      expect(route.durationLabel, '');
    });
  });
}
