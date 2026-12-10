import 'dart:convert';

import 'package:bagsak_ani/models/seller.dart';
import 'package:bagsak_ani/screens/product/seller_shop_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_profile_screen.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/subscription_service.dart';
import 'package:bagsak_ani/theme/theme_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'responsive_overflow_test.dart' show hostApp, installFakeImageHttp, kLongProfile;
import 'subscription_service_test.dart' show activeState, backendState;

const _bannerUrl = 'https://cdn.test/shop_banners/rain-or-shine.jpg';

Map<String, dynamic> _shopJson({
  String? banner = _bannerUrl,
  String? paidPlan = 'premium',
  bool isVerified = true,
  Object? followingCount = 37,
  Object? followersCount = 1204,
  Object? verifiedSales = 128,
}) =>
    {
      'id': 7,
      'shop_name': 'Rain or Shine Harvest',
      'description': 'Fresh rice from our farm.',
      'phone': '09171234567',
      'address': 'Estancia, Iloilo',
      'shop_image': null,
      'banner_image': banner,
      'paid_plan': paidPlan,
      'is_verified': isVerified,
      'followers_count': followersCount,
      'following_count': followingCount,
      'is_following': false,
      'average_rating': 0,
      'review_count': 0,
      'verified_sales_count': verifiedSales,
    };

http.Response _json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

Finder _networkImage(String url) => find.byWidgetPredicate(
      (w) => w is Image && w.image is NetworkImage && (w.image as NetworkImage).url == url,
    );

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

void _tallView(WidgetTester tester, {double width = 412}) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(width, 2600);
  addTearDown(tester.view.reset);
}

void main() {
  installFakeImageHttp();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Seller payload', () {
    test('reads banner, plan, verification and follow counts', () {
      final seller = Seller.fromJson(_shopJson());
      expect(seller.bannerImage, _bannerUrl);
      expect(seller.paidPlan, 'premium');
      expect(seller.isVerified, isTrue);
      expect(seller.followingCount, 37);
      expect(seller.followersCount, 1204);
    });

    test('missing values stay missing, never defaults', () {
      final seller = Seller.fromJson({'id': 7, 'shop_name': 'X'});
      expect(seller.bannerImage, isEmpty);
      expect(seller.paidPlan, isNull);
      expect(seller.isVerified, isNull);
      expect(seller.followingCount, isNull);
    });

    test('only an active Pro or Premium plan earns a badge', () {
      expect(paidPlanBadgeLabel('premium'), 'Premium Seller');
      expect(paidPlanBadgeLabel('pro'), 'Pro Seller');
      for (final other in [null, 'trial', 'free', 'gold']) {
        expect(paidPlanBadgeLabel(parsePaidPlan(other)), isNull, reason: '$other');
      }
    });

    test('a copy keeps the new fields', () {
      final copy = Seller.fromJson(_shopJson()).copyWith(followersCount: 1205);
      expect(copy.followersCount, 1205);
      expect(copy.bannerImage, _bannerUrl);
      expect(copy.paidPlan, 'premium');
      expect(copy.followingCount, 37);
    });
  });

  group('Buyer shop page', () {
    Future<void> openShop(WidgetTester tester, Map<String, dynamic> shop) async {
      authProvider.debugSeedUserData(kLongProfile, mode: 'buyer');
      final client = MockClient((request) async {
        final path = request.url.path;
        if (path == '/api/sellers/7/') return _json(shop);
        if (path == '/api/sellers/7/products/') {
          return _json({'seller_id': 7, 'products': [], 'count': 0});
        }
        return _json({'detail': 'Not found.'}, 404);
      });
      await http.runWithClient(() async {
        await tester.pumpWidget(hostApp(const SellerShopScreen(sellerId: 7)));
        await _settle(tester);
      }, () => client);
    }

    testWidgets('shows the real banner, badges, counts and Chat, never the phone', (tester) async {
      _tallView(tester);
      await openShop(tester, _shopJson());

      expect(_networkImage(_bannerUrl), findsOneWidget);
      expect(find.text('Rain or Shine Harvest'), findsOneWidget);
      expect(find.text('Verified'), findsOneWidget);
      expect(find.text('Premium Seller'), findsOneWidget);
      expect(find.text('No reviews yet'), findsWidgets);
      // Orders completed in the app, beside the rating.
      expect(find.text('128 verified sales (completed in the app)'), findsOneWidget);
      expect(find.text('37'), findsOneWidget);
      expect(find.text('1,204'), findsOneWidget);
      expect(find.text('Estancia, Iloilo'), findsOneWidget);
      // The farmer's phone is not on the shop page, even if a payload carried
      // it (owner 2026-12-10): buyers chat until they order.
      expect(find.text('09171234567'), findsNothing);
      expect(find.byIcon(Icons.phone_outlined), findsNothing);
      expect(find.text('About this shop'), findsOneWidget);
      expect(find.text('Fresh rice from our farm.'), findsOneWidget);
      // Existing buyer actions are still there.
      expect(find.text('Follow'), findsOneWidget);
      expect(find.text('Chat'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a free, unverified shop gets the plain banner and no badges',
        (tester) async {
      _tallView(tester);
      await openShop(
        tester,
        _shopJson(banner: null, paidPlan: null, isVerified: false, followingCount: null),
      );

      expect(_networkImage(_bannerUrl), findsNothing);
      expect(find.text('Verified'), findsNothing);
      expect(find.text('Premium Seller'), findsNothing);
      expect(find.text('Pro Seller'), findsNothing);
      // Unknown following count is an em dash, never a made-up 0.
      expect(find.text('—'), findsOneWidget);
      expect(find.text('1,204'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('works in dark mode and on a 320px phone', (tester) async {
      await themeController.setDark(true);
      addTearDown(() => themeController.setDark(false));
      _tallView(tester, width: 320);
      await openShop(tester, _shopJson());

      expect(find.text('Premium Seller'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Seller own profile banner', () {
    late List<http.Request> requests;
    late String? storedBanner;

    MockClient backend() => MockClient((request) async {
          requests.add(request);
          final path = request.url.path;
          if (path == '/api/sellers/me/') {
            if (request.method == 'PATCH') {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              if (body.containsKey('banner_image') && body['banner_image'] == null) {
                storedBanner = null;
              }
            }
            final profile = Map<String, dynamic>.from(
              kLongProfile['seller_profile'] as Map,
            );
            return _json({
              ...profile,
              'banner_image': storedBanner,
              'followers_count': 1204,
              'following_count': 37,
            });
          }
          return _json({'detail': 'Not found.'}, 404);
        });

    setUp(() {
      requests = [];
      storedBanner = _bannerUrl;
      // Decoded from JSON, the way a real sign-in payload arrives.
      authProvider.debugSeedUserData(
        jsonDecode(jsonEncode(kLongProfile)) as Map<String, dynamic>,
        mode: 'seller',
      );
    });

    tearDown(() => subscriptionService.applyBackendState(backendState()));

    testWidgets('a Pro seller sees their banner and can remove it', (tester) async {
      subscriptionService.applyBackendState(activeState('pro'));
      _tallView(tester);
      final client = backend();

      await http.runWithClient(() async {
        await tester.pumpWidget(hostApp(const SellerProfileScreen()));
        await _settle(tester);

        // Fresh from GET /api/sellers/me/.
        expect(_networkImage(_bannerUrl), findsOneWidget);
        expect(find.text('Pro Seller'), findsOneWidget);
        expect(find.text('1,204'), findsOneWidget);
        expect(find.text('37'), findsOneWidget);

        await tester.tap(find.text('Edit banner'));
        await _settle(tester);
        await tester.tap(find.text('Remove banner'));
        await _settle(tester);
        await tester.tap(find.widgetWithText(TextButton, 'Remove'));
        await _settle(tester);
      }, () => client);

      final patch = requests.where((r) => r.method == 'PATCH').toList();
      expect(patch, hasLength(1));
      expect(jsonDecode(patch.single.body), {'banner_image': null});
      expect(authProvider.shopBannerUrl, isEmpty);
      expect(_networkImage(_bannerUrl), findsNothing);
      expect(find.text('Add banner'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a free seller is told banners need Pro, and nothing is sent',
        (tester) async {
      subscriptionService.applyBackendState(backendState());
      _tallView(tester);
      storedBanner = null;
      final client = backend();

      await http.runWithClient(() async {
        await tester.pumpWidget(hostApp(const SellerProfileScreen()));
        await _settle(tester);
        await tester.tap(find.text('Add banner'));
        await _settle(tester);
      }, () => client);

      expect(find.text('A store banner is part of the Pro and Premium plans.'), findsOneWidget);
      expect(find.text('View plans'), findsOneWidget);
      expect(requests.where((r) => r.method != 'GET'), isEmpty);
    });

    testWidgets('a lapsed plan keeps the banner for the owner with a notice',
        (tester) async {
      subscriptionService.applyBackendState(backendState());
      _tallView(tester);
      final client = backend();

      await http.runWithClient(() async {
        await tester.pumpWidget(hostApp(const SellerProfileScreen()));
        await _settle(tester);
      }, () => client);

      expect(_networkImage(_bannerUrl), findsOneWidget);
      expect(find.textContaining('Buyers cannot see your banner'), findsOneWidget);
      expect(find.text('Premium Seller'), findsNothing);
      expect(find.text('Pro Seller'), findsNothing);
    });
  });
}
