import 'dart:convert';

import 'package:bagsak_ani/models/meetup_location.dart';
import 'package:bagsak_ani/models/geo_point.dart';
import 'package:bagsak_ani/services/meetup_location_service.dart';
import 'package:bagsak_ani/widgets/meetup_location_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'responsive_overflow_test.dart' show hostApp, installFakeImageHttp;

Map<String, dynamic> _payload({
  String role = 'seller',
  bool active = true,
  bool ready = false,
  bool sharing = false,
  bool live = false,
  bool stale = false,
  double? distance,
}) =>
    {
      'order_id': 42,
      'order_number': 'BSA-42',
      'order_status': active ? 'TO_SHIP' : 'COMPLETED',
      'order_active': active,
      'viewer_role': role,
      'buyer_ready': ready,
      'meetup_location_confirmed': ready,
      'meetup_point': ready
          ? {
              'latitude': '10.900000',
              'longitude': '122.703400',
              'accuracy': 12.5,
              'confirmed_at': DateTime.now().toUtc().toIso8601String(),
            }
          : null,
      'location_sharing_enabled': sharing,
      'sharing_expires_at': null,
      'live_location': live
          ? {
              'latitude': '10.897000',
              'longitude': '122.703400',
              'accuracy': 8.0,
              'updated_at': DateTime.now()
                  .subtract(const Duration(minutes: 1))
                  .toUtc()
                  .toIso8601String(),
              'age_seconds': 60,
              'is_stale': stale,
            }
          : null,
      'distance_from_store_km': distance,
    };

http.Response _json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

/// Pumps the section with every HTTP call answered by [handler].
Future<void> _pumpSection(
  WidgetTester tester, {
  required bool isSeller,
  required Future<http.Response> Function(http.Request) handler,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(412, 900);
  addTearDown(tester.view.reset);

  await http.runWithClient(() async {
    await tester.pumpWidget(hostApp(Scaffold(
      body: SingleChildScrollView(
        child: MeetupLocationSection(orderId: 42, isSeller: isSeller, buyerName: 'Ana'),
      ),
    )));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }, () => MockClient(handler));
}

/// Removes the section so its refresh timer is cancelled before the test ends.
Future<void> _unmount(WidgetTester tester) => tester.pumpWidget(const SizedBox());

void main() {
  installFakeImageHttp();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('MeetupLocationState', () {
    test('parses what a seller may see', () {
      final state = MeetupLocationState.fromJson(
          _payload(ready: true, sharing: true, live: true, distance: 0.33));
      expect(state.isSellerView, isTrue);
      expect(state.buyerReady, isTrue);
      expect(state.sharingEnabled, isTrue);
      expect(state.liveLocation!.point, const GeoPoint(10.897, 122.7034));
      expect(state.liveLocation!.accuracy, 8.0);
      expect(state.meetupPoint!.point, const GeoPoint(10.9, 122.7034));
      expect(state.bestBuyerFix, same(state.liveLocation));
      expect(state.distanceFromStoreKm, 0.33);
    });

    test('a payload without locations parses to empty state', () {
      final state = MeetupLocationState.fromJson(_payload(role: 'buyer'));
      expect(state.meetupPoint, isNull);
      expect(state.liveLocation, isNull);
      expect(state.bestBuyerFix, isNull);
    });

    test('plain wording for time and distance', () {
      final now = DateTime(2026, 10, 7, 12);
      expect(meetupTimeAgo(now.subtract(const Duration(seconds: 10)), now: now), 'Just now');
      expect(meetupTimeAgo(now.subtract(const Duration(minutes: 1)), now: now), '1 minute ago');
      expect(meetupTimeAgo(now.subtract(const Duration(minutes: 7)), now: now), '7 minutes ago');
      expect(meetupTimeAgo(now.subtract(const Duration(hours: 2)), now: now), '2 hours ago');
      expect(meetupDistanceLabel(0.25), '250 m away');
      expect(meetupDistanceLabel(1.44), '1.4 km away');
    });
  });

  group('MeetupLocationService', () {
    test('confirm posts the pin to the buyer-only endpoint', () async {
      late http.Request sent;
      final state = await http.runWithClient(
        () => meetupLocationService.confirm(42, const GeoPoint(10.9, 122.7034),
            accuracy: 12.46, shareLiveLocation: true),
        () => MockClient((request) async {
          sent = request;
          return _json({'meetup_location': _payload(role: 'buyer', ready: true, sharing: true)});
        }),
      );
      expect(sent.method, 'POST');
      expect(sent.url.path, '/api/orders/42/meetup-location/confirm/');
      expect(jsonDecode(sent.body), {
        'latitude': '10.900000',
        'longitude': '122.703400',
        'accuracy': 12.5,
        'share_live_location': true,
      });
      expect(state.buyerReady, isTrue);
    });

    test('a 409 (order ended / sharing off) tells the app to stop sending', () async {
      await expectLater(
        http.runWithClient(
          () => meetupLocationService.sendLive(42, const GeoPoint(10.9, 122.7)),
          () => MockClient((_) async => _json({
                'error': 'This order is already completed, so your location is no longer shared.',
                'meetup_location': _payload(role: 'buyer', active: false),
              }, 409)),
        ),
        throwsA(isA<MeetupLocationException>()
            .having((e) => e.mustStopSharing, 'mustStopSharing', isTrue)
            .having((e) => e.current?.orderActive, 'current.orderActive', isFalse)
            .having((e) => e.message, 'message', contains('already completed'))),
      );
    });

    test('an unknown or foreign order (404) also stops sending', () async {
      await expectLater(
        http.runWithClient(
          () => meetupLocationService.sendLive(99, const GeoPoint(10.9, 122.7)),
          () => MockClient((_) async => _json({'detail': 'Meet-up location not found.'}, 404)),
        ),
        throwsA(isA<MeetupLocationException>()
            .having((e) => e.mustStopSharing, 'mustStopSharing', isTrue)),
      );
    });

    test('no network gives a friendly message and keeps the session', () async {
      await expectLater(
        http.runWithClient(
          () => meetupLocationService.fetch(42),
          () => MockClient((_) async => throw http.ClientException('offline')),
        ),
        throwsA(isA<MeetupLocationException>()
            .having((e) => e.mustStopSharing, 'mustStopSharing', isFalse)),
      );
    });
  });

  group('MeetupLocationSection — seller', () {
    testWidgets('buyer sharing: pin, distance, last update and map button', (tester) async {
      await _pumpSection(tester,
          isSeller: true,
          handler: (_) async =>
              _json(_payload(ready: true, sharing: true, live: true, distance: 0.25)));

      expect(find.text('Meet-Up Location'), findsOneWidget);
      expect(find.text('Buyer Location'), findsOneWidget);
      expect(find.text('Buyer is currently sharing their location.'), findsOneWidget);
      expect(find.text('250 m away from your store'), findsOneWidget);
      expect(find.text('Last updated: 1 minute ago'), findsOneWidget);
      expect(find.text('View Live Location'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('buyer has not shared yet: no map button', (tester) async {
      await _pumpSection(tester, isSeller: true, handler: (_) async => _json(_payload()));

      expect(find.text('The buyer has not shared their location yet.'), findsOneWidget);
      expect(find.text('View Live Location'), findsNothing);
      expect(find.text('View Meet-Up Point'), findsNothing);
      await _unmount(tester);
    });

    testWidgets('sharing off keeps only the confirmed meet-up point', (tester) async {
      await _pumpSection(tester,
          isSeller: true, handler: (_) async => _json(_payload(ready: true)));

      expect(find.textContaining('Live location is off'), findsOneWidget);
      expect(find.text('View Meet-Up Point'), findsOneWidget);
      expect(find.text('Last updated: 1 minute ago'), findsNothing);
      await _unmount(tester);
    });

    testWidgets('stale live fix is labelled temporarily unavailable', (tester) async {
      await _pumpSection(tester,
          isSeller: true,
          handler: (_) async => _json(_payload(sharing: true, live: true, stale: true)));

      expect(find.text('Buyer location is temporarily unavailable.'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('backend down: friendly message, no crash', (tester) async {
      await _pumpSection(tester,
          isSeller: true, handler: (_) async => _json({'detail': 'boom'}, 500));

      expect(find.text('Buyer location is temporarily unavailable.'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('ended order shows nothing', (tester) async {
      await _pumpSection(tester,
          isSeller: true, handler: (_) async => _json(_payload(active: false)));

      expect(find.text('Meet-Up Location'), findsNothing);
      await _unmount(tester);
    });
  });

  group('MeetupLocationSection — buyer', () {
    testWidgets('not ready yet: Ready for Meet-Up, sharing OFF', (tester) async {
      await _pumpSection(tester,
          isSeller: false, handler: (_) async => _json(_payload(role: 'buyer')));

      expect(find.text('Ready for Meet-Up'), findsOneWidget);
      expect(find.text('Live Location Sharing'), findsOneWidget);
      expect(find.text('OFF'), findsOneWidget);
      expect(find.text('Share Live Location'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('confirmed: can change the point', (tester) async {
      await _pumpSection(tester,
          isSeller: false, handler: (_) async => _json(_payload(role: 'buyer', ready: true)));

      expect(find.text('Your meet-up point was sent to the seller.'), findsOneWidget);
      expect(find.text('Change Meet-Up Location'), findsOneWidget);
      await _unmount(tester);
    });
  });
}
