import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/models/chat_conversation.dart';
import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/models/seller.dart';
import 'package:bagsak_ani/repositories/market_repository.dart';
import 'package:bagsak_ani/screens/seller/delivery_days_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_order_detail_screen.dart' as detail;
import 'package:bagsak_ani/widgets/farm_info_lines.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget home) => MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalization.supportedLocales,
      localizationsDelegates: AppLocalization.delegates,
      home: Scaffold(body: home),
    );

void main() {
  group('parsing', () {
    test('conversation says whether numbers show; old servers mean visible', () {
      final hidden = ChatConversation.fromJson({'id': 1, 'contacts_visible': false});
      final shown = ChatConversation.fromJson({'id': 2, 'contacts_visible': true});
      final old = ChatConversation.fromJson({'id': 3});
      expect(hidden.contactsVisible, isFalse);
      expect(shown.contactsVisible, isTrue);
      expect(old.contactsVisible, isTrue);
    });

    test('store and product carry the delivery days line', () {
      final seller = Seller.fromJson({'id': 4, 'shop_name': 'Farm', 'delivery_schedule': 'Delivers: Tue, Fri'});
      expect(seller.deliverySchedule, 'Delivers: Tue, Fri');
      expect(seller.copyWith(followersCount: 2).deliverySchedule, 'Delivers: Tue, Fri');
      expect(Seller.fromJson({'id': 5, 'shop_name': 'Farm'}).deliverySchedule, '');
      final product = Product.fromJson({
        'id': 9, 'name': 'Tomato', 'price': '50', 'seller_delivery_schedule': 'Delivers: Sat',
      });
      expect(product.sellerDeliverySchedule, 'Delivers: Sat');
    });

    test('suki status', () {
      final s = SukiStatus.fromJson({'is_suki': true, 'completed_orders': 3, 'orders_to_go': 0});
      expect((s.isSuki, s.completedOrders, s.ordersToGo), (true, 3, 0));
      expect(SukiStatus.fromJson({}).isSuki, isFalse);
    });

    test('farmer order money: fee, you receive, suki', () {
      const order = detail.SellerOrder(
        orderId: 'BA-1', date: null, status: 'TO_SHIP', buyerName: 'Ana', buyerAddress: '',
        items: [], deliveryFee: 0, paymentMethod: 'COD',
        sellerSummary: {'sale': '400.00', 'commission': '12.00', 'you_receive': '388.00', 'rate': '3.00', 'suki': true},
      );
      expect(order.youReceive, 388);
      expect(order.feeAmount, 12);
      expect(order.feePercent, '3%');
      expect(order.isSuki, isTrue);
      const old = detail.SellerOrder(
        orderId: 'BA-2', date: null, status: 'TO_SHIP', buyerName: 'Ana', buyerAddress: '',
        items: [], deliveryFee: 0, paymentMethod: 'COD',
      );
      expect(old.youReceive, isNull);
      expect(old.isSuki, isFalse);
      expect(DeliveryDaysScreen.parseTime('17:00:00'), const TimeOfDay(hour: 17, minute: 0));
      expect(DeliveryDaysScreen.parseTime(''), isNull);
      expect(DeliveryDaysScreen.parseTime('25:00'), isNull);
    });
  });

  group('widgets', () {
    testWidgets('delivery line hides when empty', (tester) async {
      await tester.pumpWidget(_app(const DeliveryScheduleLine(text: '')));
      expect(find.byIcon(Icons.local_shipping_outlined), findsNothing);
      await tester.pumpWidget(_app(const DeliveryScheduleLine(text: 'Delivers: Tue, Fri')));
      expect(find.text('Delivers: Tue, Fri'), findsOneWidget);
    });

    testWidgets('suki line only for a suki', (tester) async {
      await tester.pumpWidget(_app(SukiLine(
        sellerId: 3,
        load: (_) async => const SukiStatus(isSuki: true, completedOrders: 3),
      )));
      await tester.pump();
      expect(find.text(l10n.sukiBadge), findsOneWidget);
      expect(find.text(l10n.sukiBuyerLine), findsOneWidget);

      await tester.pumpWidget(_app(SukiLine(sellerId: 4, load: (_) async => null)));
      await tester.pump();
      expect(find.text(l10n.sukiBuyerLine), findsNothing);
    });

    testWidgets('store page shows progress toward suki; the cart does not', (tester) async {
      Future<SukiStatus?> two(int _) async => const SukiStatus(isSuki: false, completedOrders: 2, ordersToGo: 1);
      await tester.pumpWidget(_app(SukiLine(sellerId: 5, load: two, showProgress: true)));
      await tester.pump();
      expect(
        find.text('You have ordered here 2 times. 1 more order to become a suki: the farm then pays a lower fee.'),
        findsOneWidget,
      );
      await tester.pumpWidget(_app(SukiLine(sellerId: 6, load: two)));
      await tester.pump();
      expect(find.byKey(const ValueKey('suki-progress')), findsNothing);
      // No orders yet: nothing to count.
      await tester.pumpWidget(_app(SukiLine(
        sellerId: 7,
        showProgress: true,
        load: (_) async => const SukiStatus(isSuki: false, completedOrders: 0, ordersToGo: 3),
      )));
      await tester.pump();
      expect(find.byKey(const ValueKey('suki-progress')), findsNothing);
    });

    testWidgets('farmer picks days and a cut-off; save sends the codes in week order', (tester) async {
      Map<String, dynamic>? sent;
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalization.supportedLocales,
        localizationsDelegates: AppLocalization.delegates,
        home: DeliveryDaysScreen(
          initial: const {
            'delivery_days': ['FRI'],
            'delivery_cutoff_time': '17:00:00',
            'delivery_cutoff_day_before': true,
            'delivery_days_note': 'Pototan only',
          },
          save: (body) async {
            sent = body;
            return {'delivery_schedule': 'Delivers: Tue, Fri · order by 5 PM the day before · Pototan only'};
          },
        ),
      ));
      await tester.tap(find.text(l10n.dayTue));
      await tester.pump();
      await tester.tap(find.text(l10n.theSameDay));
      await tester.pump();
      await tester.ensureVisible(find.text(l10n.save));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.save));
      await tester.pumpAndSettle();
      expect(sent, {
        'delivery_days': ['TUE', 'FRI'],
        'delivery_cutoff_time': '17:00',
        'delivery_cutoff_day_before': false,
        'delivery_days_note': 'Pototan only',
      });
      expect(find.text('Delivers: Tue, Fri · order by 5 PM the day before · Pototan only'), findsOneWidget);
    });
  });
}
