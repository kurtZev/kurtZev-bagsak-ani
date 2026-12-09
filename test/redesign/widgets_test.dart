import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/models/commodity.dart';
import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/repositories/catalog_repository.dart';
import 'package:bagsak_ani/repositories/market_repository.dart';
import 'package:bagsak_ani/repositories/price_repository.dart';
import 'package:bagsak_ani/screens/seller/become_a_seller_screen.dart';
import 'package:bagsak_ani/screens/home/home_screen.dart';
import 'package:bagsak_ani/screens/simple/commodity_picker_screen.dart';
import 'package:bagsak_ani/screens/simple/quick_sell_screen.dart';
import 'package:bagsak_ani/screens/simple/simple_home_screen.dart';
import 'package:bagsak_ani/screens/simple/what_i_need_screen.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/utils/image_picking.dart';
import 'package:bagsak_ani/widgets/big_number_pad.dart';
import 'package:bagsak_ani/widgets/freshness_fact_chip.dart';
import 'package:flutter/foundation.dart' show Uint8List;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget home) => ChangeNotifierProvider<AuthProvider>.value(
      value: authProvider,
      child: MaterialApp(
        locale: localeController.locale,
        supportedLocales: AppLocalization.supportedLocales,
        localizationsDelegates: AppLocalization.delegates,
        home: home,
      ),
    );

const _tomato = Commodity(
  code: 'tomato',
  sector: Commodity.crops,
  group: 'vegetables',
  nameEn: 'Tomato',
  nameFil: 'Kamatis',
  units: ['kg', 'kaing'],
);
const _bangus = Commodity(
  code: 'bangus',
  sector: Commodity.fisheries,
  group: 'fish',
  nameEn: 'Milkfish',
  nameFil: 'Bangus',
  freshnessFact: 'CATCH_TIME',
  needsColdChain: true,
);
const _pig = Commodity(
  code: 'pig-live',
  sector: Commodity.livestock,
  group: 'swine',
  nameEn: 'Pig (live)',
  defaultUnit: 'head',
  units: ['head'],
  freshnessFact: 'LIVE_ANIMAL',
  saleRule: 'LIVE_ONLY',
);

class _FakeCatalog extends CatalogRepository {
  @override
  Future<List<Commodity>> commodities({bool refresh = false}) async => const [_tomato, _bangus, _pig];
}

class _FakePrices extends PriceRepository {
  @override
  Future<PriceHint?> hintFor(String commodityCode) async => PriceHint(
        daLow: 80,
        daHigh: 100,
        daUnit: 'kilo',
        daDate: DateTime(2026, 12, 8),
        suggestedLow: 60,
        suggestedHigh: 70,
      );
}

class _FakeMarket extends MarketRepository {
  @override
  Future<CommissionPreview?> commissionPreview(double amount) async => CommissionPreview(
        amount: amount,
        rate: 0.05,
        commission: amount * 0.05,
        youReceive: amount * 0.95,
      );
}

Future<void> _type(WidgetTester tester, String digits) async {
  for (final d in digits.split('')) {
    await tester.tap(find.byKey(ValueKey('pad-$d')).last);
    await tester.pump();
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('NumberPadValue', () {
    test('typing, decimals and backspace', () {
      var v = const NumberPadValue();
      for (final k in ['1', '2', '.', '5', '0', '9']) {
        v = v.press(k, allowDecimal: true);
      }
      expect(v.text, '12.50'); // centavos stop at two digits
      v = v.press('⌫', allowDecimal: true);
      expect(v.value, 12.5);
      expect(const NumberPadValue('0').press('7', allowDecimal: true).text, '7');
      expect(const NumberPadValue('3').press('.', allowDecimal: false).text, '3');
      expect(NumberPadValue.fromNumber(150, allowDecimal: true).text, '150');
    });
  });

  testWidgets('BigNumberPad reports the typed number with 64 dp keys', (tester) async {
    double? value;
    await tester.pumpWidget(_app(Scaffold(
      body: SingleChildScrollView(child: BigNumberPad(showMic: false, onChanged: (v) => value = v)),
    )));
    await _type(tester, '45');
    expect(value, 45);
    expect(find.text('45'), findsOneWidget);
    expect(tester.getSize(find.byKey(const ValueKey('pad-4'))).height, greaterThanOrEqualTo(64));
  });

  testWidgets('commodity picker: sector tabs, search, pick', (tester) async {
    Commodity? picked;
    await tester.pumpWidget(_app(Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () async {
              picked = await Navigator.of(context).push<Commodity>(
                MaterialPageRoute(builder: (_) => CommodityPickerScreen(repository: _FakeCatalog())),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    )));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Tomato'), findsOneWidget);
    expect(find.text('Milkfish'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('sector-FISHERIES')));
    await tester.pumpAndSettle();
    expect(find.text('Milkfish'), findsOneWidget);
    expect(find.text('Tomato'), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('commodity-search')), 'kamatis');
    await tester.pumpAndSettle();
    expect(find.text('Tomato'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('commodity-tomato')));
    await tester.pumpAndSettle();
    expect(picked?.code, 'tomato');
  });

  testWidgets('simple home: Sell leads a non-seller to apply, Buy to the buyer home', (tester) async {
    final opened = <Widget>[];
    await tester.pumpWidget(_app(SimpleHomeScreen(opener: (_, screen) => opened.add(screen))));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('home-sell')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-buy')), findsOneWidget);
    expect(find.byKey(const ValueKey('read-aloud-button')), findsOneWidget);
    expect(tester.getSize(find.byKey(const ValueKey('home-sell'))).height, greaterThanOrEqualTo(56));

    await tester.tap(find.byKey(const ValueKey('home-sell')));
    await tester.pumpAndSettle();
    expect(opened.last, isA<BecomeASellerScreen>());

    await tester.tap(find.byKey(const ValueKey('home-buy')));
    await tester.pumpAndSettle();
    expect(opened.last, isA<HomeScreen>());

    await tester.tap(find.byKey(const ValueKey('home-need')));
    await tester.pumpAndSettle();
    expect(opened.last, isA<WhatINeedScreen>());
  });

  testWidgets('quick sell: photo -> commodity -> amount -> price with DA hint and commission', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    Map<String, dynamic>? posted;
    final now = DateTime(2026, 12, 9, 9);
    await tester.pumpWidget(_app(QuickSellScreen(
      now: () => now,
      takePhoto: (_) async => PickedImage(bytes: _png, filename: 'p.png'),
      pickCommodity: (_) async => _tomato,
      prices: _FakePrices(),
      market: _FakeMarket(),
      post: (payload, photo) async => posted = payload,
    )));

    await tester.tap(find.byKey(const ValueKey('quick-sell-main'))); // take photo
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('quick-sell-main'))); // next
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('quick-sell-main'))); // choose -> tomato
    await tester.pumpAndSettle();

    expect(find.text('Tomato'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('unit-kaing')));
    await _type(tester, '10');
    await tester.tap(find.byKey(const ValueKey('when-yesterday')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('quick-sell-main'))); // next
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('da-price-hint')), findsOneWidget);
    expect(find.textContaining('₱80 – ₱100'), findsOneWidget);
    await _type(tester, '100');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('You receive ₱950'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('quick-sell-main')));
    await tester.tap(find.byKey(const ValueKey('quick-sell-main'))); // post
    await tester.pumpAndSettle();

    expect(posted, isNotNull);
    expect(posted!['commodity_code'], 'tomato');
    expect(posted!['unit'], 'kaing');
    expect(posted!['quantity'], '10.00');
    expect(posted!['price'], '100.00');
    expect(posted!['photo_source'], 'CAMERA');
    expect(posted!['harvest_date'], '2026-12-08');
    expect(posted!.containsKey('harvested_at'), isTrue);
  });

  test('freshness fact text', () {
    final now = DateTime(2026, 12, 9, 12);
    Product p({DateTime? harvest, DateTime? caught, String? fact}) => Product(
          id: 1,
          name: 'x',
          price: 1,
          quantity: 1,
          harvestDate: harvest,
          caughtAt: caught,
          freshnessFact: fact,
        );
    expect(freshnessFactText(p(harvest: DateTime(2026, 12, 9)), now: now), 'Harvested today');
    expect(freshnessFactText(p(harvest: DateTime(2026, 12, 8)), now: now), 'Harvested yesterday');
    expect(freshnessFactText(p(harvest: DateTime(2026, 12, 5)), now: now), 'Harvested 4 days ago');
    expect(freshnessFactText(p(caught: DateTime(2026, 12, 9, 8)), now: now), 'Caught 4 hours ago');
    expect(freshnessFactText(p(harvest: DateTime(2026, 12, 20)), now: now), isNull);
    expect(freshnessFactText(p(fact: 'LIVE_ANIMAL', harvest: DateTime(2026, 12, 9)), now: now), isNull);
    expect(freshnessFactText(p(), now: now), isNull);
  });
}

// A 1x1 transparent PNG.
final _png = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);
