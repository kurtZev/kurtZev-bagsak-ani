import 'dart:convert';

import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/connectivity_service.dart';
import 'package:bagsak_ani/services/listing_draft_store.dart';
import 'package:bagsak_ani/services/product_service.dart';
import 'package:bagsak_ani/services/viewed_product_cache.dart';
import 'package:bagsak_ani/widgets/offline_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _product(int id) => {
      'id': id,
      'name': 'Native Tomato',
      'description': 'fixture',
      'price': '50.00',
      'quantity': '10.00',
      'unit': 'kg',
      'is_available': true,
      'category': {'id': 1, 'name': 'Vegetables'},
      'seller': {'id': 7, 'shop_name': 'Fixture Farm', 'phone': '09171234567'},
      'seller_phone': '09171234567',
      'created_at': '2026-11-20T10:00:00Z',
    };

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ViewedProductCache.enabled = true;
    ListingDraftStore.enabled = true;
    connectivityService.debugSetOnline(true);
  });
  tearDown(() {
    ViewedProductCache.enabled = false;
    ListingDraftStore.enabled = false;
    connectivityService.debugSetOnline(true);
  });

  group('offline requests', () {
    test('fail at once with NetworkException and send nothing', () async {
      var sent = 0;
      connectivityService.debugSetOnline(false);
      await http.runWithClient(() async {
        await expectLater(ApiService().get('/api/products/'), throwsA(isA<NetworkException>()));
      }, () => MockClient((_) async {
            sent++;
            return http.Response('{}', 200);
          }));
      expect(sent, 0);
    });
  });

  group('ViewedProductCache', () {
    test('a listing opened online is shown offline, without the seller phone', () async {
      await http.runWithClient(() async {
        await ProductService().getProductDetail(5);
      }, () => MockClient((_) async => http.Response(jsonEncode(_product(5)), 200)));

      final raw = (await SharedPreferences.getInstance()).getString('viewed_products_cache_v1')!;
      expect(raw.contains('09171234567'), isFalse);

      connectivityService.debugSetOnline(false);
      final offline = await ProductService().getProductDetail(5);
      expect(offline.name, 'Native Tomato');
      expect(offline.sellerPhone, isEmpty);
    });

    test('a listing never opened still reports the offline error', () async {
      connectivityService.debugSetOnline(false);
      await expectLater(ProductService().getProductDetail(99), throwsA(isA<NetworkException>()));
    });

    test('is off on Android and cleared on sign-out', () async {
      await ViewedProductCache.save(1, _product(1));
      ProductService().resetForSignOut();
      await Future<void>.delayed(Duration.zero);
      expect(await ViewedProductCache.load(1), isNull);

      ViewedProductCache.enabled = false;
      await ViewedProductCache.save(2, _product(2));
      ViewedProductCache.enabled = true;
      expect(await ViewedProductCache.load(2), isNull);
    });

    test('ignores entries older than maxAge', () async {
      await ViewedProductCache.save(3, _product(3), now: DateTime(2026, 1, 1));
      expect(await ViewedProductCache.load(3, now: DateTime(2026, 1, 20)), isNull);
    });
  });

  group('ListingDraftStore', () {
    final draft = ListingDraft(
      name: 'Native Tomato',
      price: '80',
      stock: '20',
      description: 'Fresh',
      category: 'Vegetables',
      unit: 'kg',
      availableForDelivery: false,
      savedAt: DateTime(2026, 12, 1, 9),
    );

    test('saves and restores per account only', () async {
      expect(await ListingDraftStore.save(7, draft), isTrue);
      final restored = await ListingDraftStore.load(7);
      expect(restored!.name, 'Native Tomato');
      expect(restored.availableForDelivery, isFalse);
      expect(await ListingDraftStore.load(8), isNull);

      await ListingDraftStore.clear(7);
      expect(await ListingDraftStore.load(7), isNull);
    });

    test('does nothing on Android', () async {
      ListingDraftStore.enabled = false;
      expect(await ListingDraftStore.save(7, draft), isFalse);
      expect(await ListingDraftStore.load(7), isNull);
    });
  });

  group('OfflineBanner', () {
    Widget host(bool enabled) => MaterialApp(
          builder: (context, child) => OfflineBanner(enabled: enabled, child: child!),
          home: const _Counter(),
        );

    testWidgets('appears offline and keeps the current screen state', (tester) async {
      await tester.pumpWidget(host(true));
      expect(find.byIcon(Icons.wifi_off_rounded), findsNothing);

      await tester.tap(find.byType(ElevatedButton));
      await tester.pump();
      expect(find.text('1'), findsOneWidget);

      connectivityService.debugSetOnline(false);
      await tester.pump();
      expect(find.byIcon(Icons.wifi_off_rounded), findsOneWidget);
      expect(find.text('1'), findsOneWidget, reason: 'going offline must not rebuild the navigator');

      connectivityService.debugSetOnline(true);
      await tester.pump();
      expect(find.byIcon(Icons.wifi_off_rounded), findsNothing);
      expect(find.text('1'), findsOneWidget);
    });

    testWidgets('never shows when disabled (Android)', (tester) async {
      connectivityService.debugSetOnline(false);
      await tester.pumpWidget(host(false));
      expect(find.byIcon(Icons.wifi_off_rounded), findsNothing);
    });
  });
}

class _Counter extends StatefulWidget {
  const _Counter();

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int _count = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          Text('$_count'),
          ElevatedButton(onPressed: () => setState(() => _count++), child: const Text('add')),
        ]),
      );
}
