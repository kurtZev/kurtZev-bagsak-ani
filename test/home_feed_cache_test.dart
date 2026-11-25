import 'dart:async';
import 'dart:convert';

import 'package:bagsak_ani/screens/home/home_screen.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/home_feed_cache.dart';
import 'package:bagsak_ani/services/product_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'responsive_overflow_test.dart' show hostApp, installFakeImageHttp, kLongProfile;

Map<String, dynamic> _product(int id, String name) => {
      'id': id,
      'name': name,
      'description': 'fixture',
      'price': '50.00',
      'quantity': '10.00',
      'unit': 'kg',
      'is_available': true,
      'category': {'id': 1, 'name': 'Vegetables'},
      'seller': {'id': 7, 'shop_name': 'Fixture Farm'},
      'created_at': '2026-11-20T10:00:00Z',
    };

Map<String, dynamic> _page(List<Map<String, dynamic>> rows) =>
    {'count': rows.length, 'next': null, 'previous': null, 'results': rows};

/// Answers every API call: the product feed with [feed] (or [status] when it
/// is not 200), everything else with an empty list.
MockClient _backend({List<Map<String, dynamic>> feed = const [], int status = 200, List<Uri>? seen}) {
  return MockClient((request) async {
    seen?.add(request.url);
    if (request.url.path == '/api/products/') {
      if (status != 200) return http.Response('{"detail": "down"}', status);
      return http.Response(jsonEncode(_page(feed)), 200);
    }
    return http.Response('[]', 200);
  });
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('HomeFeedCache', () {
    test('round-trips the saved feed, categories and featured row', () async {
      await HomeFeedCache.saveProducts(_page([_product(1, 'Saved Tomato')]));
      await HomeFeedCache.saveCategories([
        {'id': 1, 'name': 'Vegetables'},
      ]);
      await HomeFeedCache.saveFeatured([_product(2, 'Saved Mango')]);

      final saved = await HomeFeedCache.load();
      expect(saved, isNotNull);
      expect(saved!.products.items.single.name, 'Saved Tomato');
      expect(saved.categories.single.name, 'Vegetables');
      expect(saved.featured.single.name, 'Saved Mango');
    });

    test('ignores a feed older than maxAge', () async {
      await HomeFeedCache.saveProducts(_page([_product(1, 'Old')]));
      final later = DateTime.now().add(HomeFeedCache.maxAge + const Duration(minutes: 1));
      expect(await HomeFeedCache.load(now: later), isNull);
    });

    test('discards an unreadable cache instead of failing', () async {
      SharedPreferences.setMockInitialValues({
        'home_cache_products_v1': '{not json',
        'home_cache_saved_at_v1': DateTime.now().millisecondsSinceEpoch,
      });
      expect(await HomeFeedCache.load(), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('home_cache_products_v1'), isNull);
    });

    test('sign-out clears it', () async {
      await HomeFeedCache.saveProducts(_page([_product(1, 'Mine')]));
      ProductService().resetForSignOut();
      await Future<void>.delayed(Duration.zero);
      expect(await HomeFeedCache.load(), isNull);
    });
  });

  group('ProductService caching', () {
    test('saves page 1 only when asked to', () async {
      final service = ProductService.withApi(ApiService());
      await http.runWithClient(() async {
        await service.getProducts(feed: true);
        await Future<void>.delayed(Duration.zero);
        expect(await HomeFeedCache.load(), isNull, reason: 'not asked to cache');

        await service.getProducts(feed: true, page: 2, cacheForHome: true);
        await Future<void>.delayed(Duration.zero);
        expect(await HomeFeedCache.load(), isNull, reason: 'only page 1 is saved');

        await service.getProducts(feed: true, cacheForHome: true);
        await Future<void>.delayed(Duration.zero);
        expect((await HomeFeedCache.load())!.products.items.single.name, 'Live Tomato');
      }, () => _backend(feed: [_product(1, 'Live Tomato')]));
    });
  });

  group('Home screen', () {
    installFakeImageHttp();

    setUp(() => authProvider.debugSeedUserData(kLongProfile, mode: 'buyer'));

    Future<void> pumpHome(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(420, 900);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(hostApp(const HomeScreen()));
    }

    testWidgets('shows the saved feed, then replaces it with the live one', (tester) async {
      await HomeFeedCache.saveProducts(_page([_product(1, 'Saved Tomato')]));
      final gate = Completer<void>();
      final seen = <Uri>[];
      final client = MockClient((request) async {
        seen.add(request.url);
        if (request.url.path == '/api/products/') {
          await gate.future;
          return http.Response(jsonEncode(_page([_product(3, 'Live Eggplant')])), 200);
        }
        return http.Response('[]', 200);
      });

      await http.runWithClient(() async {
        await pumpHome(tester);
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Saved Tomato'), findsWidgets, reason: 'saved feed is shown before the network answers');


        gate.complete();
        // The location lookup answers over a platform channel, which only
        // completes on the real clock in widget tests.
        for (var i = 0; i < 10 && !find.text('Live Eggplant').evaluate().isNotEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(find.text('Live Eggplant'), findsWidgets);
        expect(find.text('Saved Tomato'), findsNothing);
      }, () => client);
    });

    testWidgets('keeps the saved feed when the refresh fails', (tester) async {
      await HomeFeedCache.saveProducts(_page([_product(1, 'Saved Tomato')]));
      final seen = <Uri>[];

      await http.runWithClient(() async {
        await pumpHome(tester);
        for (var i = 0; i < 10 && !seen.any((u) => u.path == '/api/products/'); i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(seen.any((u) => u.path == '/api/products/'), isTrue);
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Saved Tomato'), findsWidgets, reason: 'a failed refresh must not blank the screen');
        await tester.pump(const Duration(seconds: 8)); // let the notice time out
      }, () => _backend(status: 503, seen: seen));
    });
  });
}
