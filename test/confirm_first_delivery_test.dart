import 'package:bagsak_ani/services/address_service.dart';
import 'package:bagsak_ani/models/address.dart';
// Confirm first, pay, then the rider (owner 2026-12-10), and stock on every post.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:bagsak_ani/generated/app_localizations.dart';
import 'package:bagsak_ani/models/cart_item.dart';
import 'package:bagsak_ani/models/geo_point.dart';
import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/repositories/delivery_repository.dart';
import 'package:bagsak_ani/screens/chekout/checkout_screen.dart';
import 'package:bagsak_ani/services/cart_service.dart';
import 'package:bagsak_ani/widgets/order_delivery_card.dart';
import 'package:bagsak_ani/widgets/product_card.dart';

class FakeDeliveryRepository extends DeliveryRepository {
  FakeDeliveryRepository({this.farms, this.orderJson, this.status, this.link});

  List<FarmDeliveryOptions>? farms;
  Map<String, dynamic>? orderJson;
  Map<String, dynamic>? status;
  String? link;
  final pickups = <int>[];

  final asked = <List<double>>[];

  @override
  Future<List<FarmDeliveryOptions>?> options(List<Map<String, dynamic>> items, double lat, double lng) async {
    asked.add([lat, lng]);
    return farms;
  }

  @override
  Future<Map<String, dynamic>?> order(String orderId) async => orderJson;

  @override
  Future<void> pickupInstead(String orderId, int sellerId) async {
    pickups.add(sellerId);
    orderJson = {
      ...?orderJson,
      'awaiting_delivery': false,
      'payable': true,
      'total_amount': '300.00',
      'delivery_farms': [
        {'seller_id': sellerId, 'shop_name': 'Tiwi Farm', 'method': 'pickup', 'state': 'pickup', 'fee': '0.00',
         'was_method': 'rider', 'note': 'You chose to pick it up at the farm.'},
      ],
    };
  }

  @override
  Future<Map<String, dynamic>?> myDeliveries() async => status;

  @override
  Future<String?> myDeliveriesLink() async => link;

  @override
  Future<String?> riderCode() async => 'RIDE-4821';
}

Widget app(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

Widget cardApp(Product p) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: Center(child: SizedBox(width: 200, height: 330, child: ProductCard(product: p)))),
    );

Product tomato({double qty = 10, String status = ''}) => Product(
      id: 7,
      name: 'Tomato',
      seller: 'Tiwi Farm',
      sellerName: 'Tiwi Farm',
      sellerId: 5,
      price: 100,
      category: 'Vegetables',
      unit: 'kg',
      image: '',
      quantity: qty,
      availableQuantityRaw: qty,
      stockStatusRaw: status,
    );

FarmDeliveryOptions farm() => FarmDeliveryOptions.fromJson({
      'seller_id': 5,
      'shop_name': 'Tiwi Farm',
      'options': {
        'pickup': {'available': true, 'fee': '0.00'},
        'deliver': {
          'available': true,
          'fee': '120.00',
          'delivered_by': {'kind': 'group', 'name': 'Jaro'},
          'day': {
            'fee': '72.00',
            'slots': [
              {'from': '2030-01-12T00:00:00+00:00', 'label': 'Sat 8-12'},
            ],
          },
        },
        'group': {'available': false, 'reason': 'group_off'},
      },
    });

void main() {
  group('checkout', () {
    testWidgets('each farm: pick up free, or as soon as possible / delivery day at its computed price',
        (tester) async {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      final repo = FakeDeliveryRepository(farms: [farm()]);
      await tester.pumpWidget(ChangeNotifierProvider<CartService>.value(
        value: CartService(),
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CheckoutScreen(
            directItems: [CartItem(product: tomato(), quantity: 3, isSelected: true)],
            deliveryRepository: repo,
            initialDeliveryLocation: const ResolvedLocation(point: GeoPoint(10.9, 122.56)),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delivery: price per farm'));
      await tester.pumpAndSettle();

      expect(find.text("I'll pick it up at the farm - Free"), findsOneWidget);
      expect(find.text('As soon as possible - ₱120'), findsOneWidget);
      expect(find.text('Delivery day Sat 8-12 - ₱72'), findsOneWidget);
      expect(find.text("Delivered by Jaro group's rider"), findsOneWidget);
      // As soon as possible is chosen first: the delivery line is P120.
      expect(find.text('₱120'), findsWidgets);
      await tester.tap(find.text('Delivery day Sat 8-12 - ₱72'));
      await tester.pumpAndSettle();
      expect(find.text('₱72'), findsWidgets);
      await tester.tap(find.text("I'll pick it up at the farm - Free"));
      await tester.pumpAndSettle();
      expect(find.text('₱120'), findsNothing);
      expect(find.text('₱72'), findsNothing);
    });

    testWidgets('the saved address pin prices delivery at once, no map step', (tester) async {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addressService.select(Address(
        id: '1', fullName: 'Joy', phone: '09171112222', city: 'Jaro', barangay: 'Tabuc Suba',
        street: 'Blk 4', postalCode: '5000', location: const GeoPoint(10.7235, 122.556),
      ));
      final repo = FakeDeliveryRepository(farms: [farm()]);
      await tester.pumpWidget(ChangeNotifierProvider<CartService>.value(
        value: CartService(),
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CheckoutScreen(
            directItems: [CartItem(product: tomato(), quantity: 3, isSelected: true)],
            deliveryRepository: repo,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delivery: price per farm'));
      await tester.pumpAndSettle();
      expect(repo.asked, [[10.7235, 122.556]]);
      expect(find.text('As soon as possible - ₱120'), findsOneWidget);
      expect(find.text('Delivery day Sat 8-12 - ₱72'), findsOneWidget);
    });

    testWidgets('a farm nobody can deliver offers only pick up', (tester) async {
      final none = FarmDeliveryOptions.fromJson({
        'seller_id': 5,
        'shop_name': 'Tiwi Farm',
        'options': {
          'pickup': {'available': true, 'fee': '0.00'},
          'deliver': {'available': false, 'reason': 'no_rider'},
        },
      });
      expect(none.canDeliver, isFalse);
      expect(none.asapFee, isNull);
      final zero = FarmDeliveryOptions.fromJson({
        'seller_id': 5,
        'options': {
          'deliver': {'available': true, 'fee': '0.00'},
        },
      });
      expect(zero.asapFee, isNull, reason: 'a delivery is never free');
    });
  });

  group('order: confirm first', () {
    testWidgets('waiting: no Pay button, pick up instead turns it payable', (tester) async {
      final repo = FakeDeliveryRepository(orderJson: {
        'status': 'TO_PAY',
        'awaiting_delivery': true,
        'payable': false,
        'total_amount': '420.00',
        'waiting_delivery_until': '2030-01-10T07:30:00Z',
        'delivery_farms': [
          {'seller_id': 5, 'shop_name': 'Tiwi Farm', 'method': 'rider', 'state': 'waiting', 'fee': '120.00',
           'delivered_by': {'kind': 'group', 'name': 'Jaro'}},
        ],
      });
      await tester.pumpWidget(app(OrderDeliveryCard(orderId: '9', repository: repo)));
      await tester.pumpAndSettle();
      expect(find.textContaining('Waiting for the delivery to be confirmed (by'), findsOneWidget);
      expect(find.text("Delivered by Jaro group's rider - ₱120"), findsOneWidget);
      expect(find.byKey(const Key('order-pay-now')), findsNothing);

      await tester.tap(find.byKey(const Key('pickup-instead-5')));
      await tester.pumpAndSettle();
      expect(repo.pickups, [5]);
      expect(find.byKey(const Key('order-pay-now')), findsOneWidget);
      expect(find.text('Pay now ₱300'), findsOneWidget);
    });

    testWidgets('accepted: time and rider shown, Pay now with the deadline', (tester) async {
      final repo = FakeDeliveryRepository(orderJson: {
        'status': 'TO_PAY',
        'awaiting_delivery': false,
        'payable': true,
        'pay_by': '2030-01-10T10:30:00Z',
        'total_amount': '420.00',
        'delivery_farms': [
          {'seller_id': 5, 'shop_name': 'Tiwi Farm', 'method': 'farmer', 'state': 'confirmed', 'fee': '120.00',
           'delivered_by': {'kind': 'farmer'}, 'window_from': '2030-01-11T01:00:00Z',
           'window_to': '2030-01-11T02:00:00Z', 'rider_name': 'Mang Jose'},
        ],
      });
      await tester.pumpWidget(app(OrderDeliveryCard(orderId: '9', repository: repo)));
      await tester.pumpAndSettle();
      expect(find.text('Delivered by the farmer - ₱120'), findsOneWidget);
      expect(find.textContaining('Accepted:'), findsOneWidget);
      expect(find.text('Rider: Mang Jose'), findsOneWidget);
      expect(find.text('Pay now ₱420'), findsOneWidget);
      expect(find.textContaining('or the order is cancelled'), findsOneWidget);
    });
  });

  group('buyer: hand-over code', () {
    testWidgets('after pickup she sees where the rider is and the code to give him', (tester) async {
      final repo = FakeDeliveryRepository(orderJson: {
        'status': 'TO_SHIP',
        'total_amount': '172.00',
        'delivery_farms': [
          {'seller_id': 5, 'shop_name': 'Tiwi Farm', 'method': 'rider', 'state': 'released', 'fee': '106.00',
           'delivered_by': {'kind': 'group', 'name': 'Jaro'}, 'rider_name': 'Ella',
           'booking_status': 'picked_up', 'pin': '5894', 'pin_for': 'buyer'},
        ],
      });
      await tester.pumpWidget(app(OrderDeliveryCard(orderId: '9', repository: repo)));
      await tester.pumpAndSettle();
      expect(find.text('Picked up - on the way to you'), findsOneWidget);
      expect(find.text('5894'), findsOneWidget);
      expect(find.text('On its way to the rider'), findsNothing);
    });

    testWidgets('delivered: the code is gone', (tester) async {
      final repo = FakeDeliveryRepository(orderJson: {
        'status': 'TO_RECEIVE',
        'total_amount': '172.00',
        'delivery_farms': [
          {'seller_id': 5, 'shop_name': 'Tiwi Farm', 'method': 'rider', 'state': 'released', 'fee': '106.00',
           'booking_status': 'delivered', 'pin': '5894', 'pin_for': 'buyer'},
        ],
      });
      await tester.pumpWidget(app(OrderDeliveryCard(orderId: '9', repository: repo)));
      await tester.pumpAndSettle();
      expect(find.text('Delivered'), findsOneWidget);
      expect(find.text('5894'), findsNothing);
    });
  });

  group('farmer: open my deliveries', () {
    testWidgets('only with a seat; opens the one-time link', (tester) async {
      final opened = <String>[];
      final repo = FakeDeliveryRepository(
          status: {'available': true, 'has_seat': true, 'to_accept': 2}, link: 'https://delivery.test/l/x');
      await tester.pumpWidget(app(MyDeliveriesButton(repository: repo, open: (u) async {
        opened.add(u);
        return true;
      })));
      await tester.pumpAndSettle();
      expect(find.text('2 to accept'), findsOneWidget);
      await tester.tap(find.byKey(const Key('open-my-deliveries')));
      await tester.pumpAndSettle();
      expect(opened, ['https://delivery.test/l/x']);
      await tester.tap(find.byKey(const Key('get-rider-code')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Your rider code: RIDE-4821.'), findsOneWidget);

      await tester.pumpWidget(app(MyDeliveriesButton(
          key: const Key('noseat'), repository: FakeDeliveryRepository(status: {'available': false}))));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('open-my-deliveries')), findsNothing);
    });
  });

  group('stock on every post', () {
    testWidgets('card says how many are left, low, or sold out', (tester) async {
      await tester.pumpWidget(cardApp(tomato(qty: 10)));
      expect(find.text('10 kg available'), findsOneWidget);
      await tester.pumpWidget(cardApp(tomato(qty: 3, status: 'low')));
      expect(find.text('Only 3 kg left'), findsOneWidget);
      await tester.pumpWidget(cardApp(tomato(qty: 0)));
      expect(find.text('Sold out'), findsOneWidget);
      expect(tomato(qty: 0).isSoldOut, isTrue);
    });
  });
}
