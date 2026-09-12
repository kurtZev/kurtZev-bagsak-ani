import 'package:bagsak_ani/models/geo_point.dart';
import 'package:bagsak_ani/models/nearby_store.dart';
import 'package:bagsak_ani/models/order.dart';
import 'package:bagsak_ani/models/seller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Barotac Nuevo town centre, and a point ~8 km due north of it.
  const barotacNuevo = GeoPoint(10.894, 122.7034);
  const eightKmNorth = GeoPoint(10.966, 122.7034);

  group('GeoPoint validation', () {
    test('accepts coordinates inside the valid range', () {
      expect(GeoPoint.tryCreate(10.894, 122.7034), isNotNull);
      expect(GeoPoint.tryCreate(-90, -180), isNotNull);
      expect(GeoPoint.tryCreate(90, 180), isNotNull);
    });

    test('rejects out-of-range coordinates', () {
      expect(GeoPoint.tryCreate(95, 122.7), isNull);
      expect(GeoPoint.tryCreate(-91, 122.7), isNull);
      expect(GeoPoint.tryCreate(10.8, 181), isNull);
      expect(GeoPoint.tryCreate(10.8, -181), isNull);
    });

    test('rejects a half-supplied or unparseable pair', () {
      expect(GeoPoint.tryCreate(10.894, null), isNull);
      expect(GeoPoint.tryCreate(null, 122.7), isNull);
      expect(GeoPoint.tryParse('not-a-number', '122.7'), isNull);
      expect(GeoPoint.tryParse(null, null), isNull);
    });

    test('parses Django decimal strings as well as numbers', () {
      expect(GeoPoint.tryParse('10.894000', '122.703400'), isNotNull);
      expect(GeoPoint.tryParse(10.894, 122.7034), isNotNull);
    });
  });

  group('Straight-line distance', () {
    test('is zero between a point and itself', () {
      expect(barotacNuevo.distanceKmTo(barotacNuevo), closeTo(0, 0.001));
    });

    test('measures a known separation', () {
      expect(barotacNuevo.distanceKmTo(eightKmNorth), closeTo(8.0, 0.5));
    });

    test('is symmetric', () {
      expect(
        barotacNuevo.distanceKmTo(eightKmNorth),
        closeTo(eightKmNorth.distanceKmTo(barotacNuevo), 0.0001),
      );
    });

    test('formats metres below one kilometre', () {
      expect(formatDistanceKm(0.85), '850 m');
      expect(formatDistanceKm(5.83), '5.8 km');
      expect(formatDistanceKm(null), '');
    });
  });

  group('NearbyStore parsing', () {
    Map<String, dynamic> storeJson({
      dynamic latitude = '10.894000',
      dynamic longitude = '122.703400',
      dynamic id = 12,
    }) =>
        {
          'id': id,
          'store_name': 'Green Harvest Farm',
          'seller_name': 'Juan Dela Cruz',
          'description': 'Fresh vegetables & produce',
          'category': 'Vegetables',
          'address': 'Barotac Nuevo, Iloilo',
          'latitude': latitude,
          'longitude': longitude,
          'contact_number': '09171234567',
          'opening_time': '06:00:00',
          'closing_time': '18:00:00',
          'average_rating': 4.8,
          'review_count': 12,
          'distance_km': 2.4,
        };

    test('reads the fields the map and list need', () {
      final store = NearbyStore.tryFromJson(storeJson())!;

      expect(store.id, 12);
      expect(store.storeName, 'Green Harvest Farm');
      expect(store.sellerName, 'Juan Dela Cruz');
      expect(store.category, 'Vegetables');
      expect(store.latitude, closeTo(10.894, 0.0001));
      expect(store.distanceKm, 2.4);
      expect(store.distanceLabel, '2.4 km away');
      expect(store.rating, '4.8');
      expect(store.hasRating, isTrue);
    });

    test('formats opening hours, and hides them when unset', () {
      expect(NearbyStore.tryFromJson(storeJson())!.openingHoursLabel,
          '6:00 AM - 6:00 PM');

      final noHours = storeJson()
        ..remove('opening_time')
        ..remove('closing_time');
      expect(NearbyStore.tryFromJson(noHours)!.openingHoursLabel, '');
    });

    test('drops a store whose coordinates are missing or invalid', () {
      expect(NearbyStore.tryFromJson(storeJson(latitude: null)), isNull);
      expect(NearbyStore.tryFromJson(storeJson(latitude: '95.0')), isNull);
      expect(NearbyStore.tryFromJson(storeJson(longitude: 'abc')), isNull);
      expect(NearbyStore.tryFromJson(storeJson(id: 0)), isNull);
    });

    test('computes a distance locally when the server could not', () {
      final store = NearbyStore.tryFromJson(storeJson()..remove('distance_km'))!;
      expect(store.distanceKm, isNull);

      final measured = store.withDistanceFrom(eightKmNorth);
      expect(measured.distanceKm, closeTo(8.0, 0.5));
      expect(measured.storeName, store.storeName);
    });
  });

  group('Store radius filter', () {
    test('defaults to 10 km', () {
      expect(StoreRadiusOption.defaultOption.radiusKm, 10);
      expect(StoreRadiusOption.defaultOption.label, '10 km');
    });

    test('offers an unlimited option', () {
      expect(StoreRadiusOption.options.last.label, 'All');
      expect(StoreRadiusOption.options.last.radiusKm, isNull);
    });
  });

  group('Seller store parsing', () {
    test('reads the store pin, category and hours', () {
      final seller = Seller.fromJson({
        'id': 3,
        'shop_name': 'Green Harvest Farm',
        'address': 'Barotac Nuevo, Iloilo',
        'produce_type': 'Vegetables',
        'latitude': '10.894000',
        'longitude': '122.703400',
        'opening_time': '06:00:00',
        'closing_time': '18:00:00',
      });

      expect(seller.hasMapLocation, isTrue);
      expect(seller.location!.latitude, closeTo(10.894, 0.0001));
      expect(seller.produceType, 'Vegetables');
      expect(seller.openingTime, '06:00:00');
    });

    test('a shop with no pin still loads', () {
      final seller = Seller.fromJson({
        'id': 4,
        'shop_name': 'Unpinned Farm',
        'address': 'Iloilo',
      });

      expect(seller.hasMapLocation, isFalse);
      expect(seller.location, isNull);
      expect(seller.shopName, 'Unpinned Farm');
    });

    test('SellerLocation falls back to coordinates without an address', () {
      final location = SellerLocation.fromJson({
        'id': 3,
        'shop_name': 'Green Harvest Farm',
        'address': '',
        'latitude': '10.894000',
        'longitude': '122.703400',
      });

      expect(location.hasMapLocation, isTrue);
      expect(location.displayLabel, '10.89400, 122.70340');
    });
  });

  group('Order delivery location', () {
    Map<String, dynamic> orderJson({
      dynamic latitude = '10.966000',
      dynamic longitude = '122.703400',
    }) =>
        {
          'id': 7,
          'order_number': 'BSA-TESTMAP',
          'status': 'TO_SHIP',
          'transaction_method': 'DELIVERY',
          'delivery_address': 'Barotac Nuevo, Iloilo',
          'delivery_latitude': latitude,
          'delivery_longitude': longitude,
          'delivery_instructions': 'Blue gate beside the sari-sari store.',
          'estimated_distance_km': 8.0,
          'subtotal': '100.00',
          'shipping_fee': '45.00',
          'total_amount': '145.00',
          'items': const [],
        };

    test('carries the drop-off pin, instructions and distance', () {
      final order = Order.fromJson(orderJson());

      expect(order.hasDeliveryLocation, isTrue);
      expect(order.deliveryLocation!.latitude, closeTo(10.966, 0.0001));
      expect(order.deliveryLocation!.address, 'Barotac Nuevo, Iloilo');
      expect(order.deliveryInstructions,
          'Blue gate beside the sari-sari store.');
      expect(order.estimatedDistanceKm, 8.0);
    });

    test('an order placed before the map feature still loads', () {
      final order = Order.fromJson(
        orderJson(latitude: null, longitude: null)
          ..remove('estimated_distance_km'),
      );

      expect(order.hasDeliveryLocation, isFalse);
      expect(order.deliveryLocation, isNull);
      expect(order.estimatedDistanceKm, isNull);
      expect(order.orderNumber, 'BSA-TESTMAP');
    });

    test('invalid coordinates are treated as no location, not a crash', () {
      final order = Order.fromJson(orderJson(latitude: '200.0'));

      expect(order.hasDeliveryLocation, isFalse);
    });

    test('falls back to delivery_notes for the instructions', () {
      final json = orderJson()..remove('delivery_instructions');
      json['delivery_notes'] = 'Near the chapel';

      expect(Order.fromJson(json).deliveryInstructions, 'Near the chapel');
    });

    test('the payload sent to the backend carries the pin', () {
      final order = Order.fromJson(orderJson());
      final payload = order.toJson();

      expect(payload['delivery_latitude'], '10.966000');
      expect(payload['delivery_longitude'], '122.703400');
      expect(payload['delivery_instructions'],
          'Blue gate beside the sari-sari store.');
    });
  });

  group('ResolvedLocation', () {
    test('shows the address when it has one', () {
      const location = ResolvedLocation(
        point: barotacNuevo,
        address: 'Barotac Nuevo, Iloilo',
      );

      expect(location.hasAddress, isTrue);
      expect(location.displayLabel, 'Barotac Nuevo, Iloilo');
    });

    test('falls back to coordinates when reverse geocoding failed', () {
      const location = ResolvedLocation(point: barotacNuevo);

      expect(location.hasAddress, isFalse);
      expect(location.displayLabel, '10.89400, 122.70340');
    });

    test('serialises at the precision the backend stores', () {
      expect(
        barotacNuevo.toJson(),
        {'latitude': '10.894000', 'longitude': '122.703400'},
      );
    });
  });
}
