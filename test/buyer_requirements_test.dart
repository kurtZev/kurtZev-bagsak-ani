import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/models/buyer_requirements.dart';
import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/product_service.dart';
import 'package:bagsak_ani/widgets/buyer_requirements_sheet.dart';
import 'package:bagsak_ani/widgets/product_card.dart';
import 'package:bagsak_ani/widgets/skeleton/skeleton_layouts.dart';

/// Records what the feed request carries and answers with [results].
class _FakeApi extends Fake implements ApiService {
  final List<Map<String, dynamic>> requests = [];
  List<Map<String, dynamic>> results = [];

  @override
  Future<dynamic> get(String endpoint, {Map<String, dynamic>? queryParams}) async {
    requests.add(Map<String, dynamic>.from(queryParams ?? const {}));
    return {'count': results.length, 'next': null, 'previous': null, 'results': results};
  }
}

Map<String, dynamic> _card(int id, String name, {String match = '', List<String> unmet = const []}) => {
      'id': id,
      'name': name,
      'price': '55.00',
      'quantity': '80.00',
      'unit': 'kg',
      'distance_km': 1.6,
      'distance_tier': '0–2 km',
      'requirement_match': match,
      'unmet_requirements': unmet,
    };

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

/// Opens the sheet from a button and exposes what it returned.
class _SheetHarness extends StatefulWidget {
  final BuyerRequirements? initial;
  const _SheetHarness({this.initial});

  @override
  State<_SheetHarness> createState() => _SheetHarnessState();
}

class _SheetHarnessState extends State<_SheetHarness> {
  BuyerRequirements? result;
  bool returned = false;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ElevatedButton(
        onPressed: () async {
          final value = await BuyerRequirementsSheet.show(context, initial: widget.initial);
          setState(() {
            result = value;
            returned = true;
          });
        },
        child: const Text('open'),
      ),
    );
  }
}

Future<_SheetHarnessState> _openSheet(WidgetTester tester, {BuyerRequirements? initial, Size? size}) async {
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  await tester.pumpWidget(_host(_SheetHarness(initial: initial)));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return tester.state<_SheetHarnessState>(find.byType(_SheetHarness));
}

Future<void> _tapApply(WidgetTester tester) async {
  final apply = find.byKey(const Key('needApplyButton'));
  await tester.ensureVisible(apply);
  await tester.pumpAndSettle();
  await tester.tap(apply);
  await tester.pumpAndSettle();
}

void main() {
  group('BuyerRequirements query parameters', () {
    test('nothing entered sends nothing', () {
      expect(const BuyerRequirements().isEmpty, isTrue);
      expect(const BuyerRequirements().toQueryParams(), isEmpty);
      // A unit or the "only matches" switch alone is not a requirement.
      expect(const BuyerRequirements(unit: 'kg', confirmedOnly: true).toQueryParams(), isEmpty);
    });

    test('the restaurant example maps to the need_* parameters', () {
      final params = BuyerRequirements(
        item: ' Tomato ',
        quantity: 50,
        unit: 'kg',
        maxPrice: 60.5,
        neededBy: DateTime(2027, 1, 5),
        minFreshness: 70,
        confirmedOnly: true,
      ).toQueryParams();
      expect(params, {
        'need': 'Tomato',
        'need_quantity': '50',
        'need_unit': 'kg',
        'need_max_price': '60.5',
        'need_by': '2027-01-05',
        'need_min_freshness': 70,
        'need_only': 'true',
      });
    });

    test('a quantity is never sent without its unit', () {
      final params = const BuyerRequirements(item: 'tomato', quantity: 50).toQueryParams();
      expect(params.containsKey('need_quantity'), isFalse);
      expect(params.containsKey('need_unit'), isFalse);
    });

    test('no quality grade parameter exists', () {
      final params = BuyerRequirements(
        item: 'tomato', quantity: 1, unit: 'kg', maxPrice: 1, neededBy: DateTime(2027), minFreshness: 1,
      ).toQueryParams();
      expect(params.keys.where((k) => k.contains('quality') || k.contains('grade')), isEmpty);
    });
  });

  group('ProductService feed request', () {
    test('requirements ride on the existing ranked feed request', () async {
      final api = _FakeApi()..results = [_card(1, 'Tomato', match: 'CONFIRMED')];
      final service = ProductService.withApi(api);

      final page = await service.getProducts(
        feed: true,
        lat: 10.8933,
        lon: 122.7058,
        requirements: const BuyerRequirements(item: 'tomato', quantity: 50, unit: 'kg', maxPrice: 60),
      );

      final sent = api.requests.single;
      expect(sent['feed'], 'true');
      // Location still goes with the request; requirements never replace it.
      expect(sent['lat'], '10.8933');
      expect(sent['lon'], '122.7058');
      expect(sent['need'], 'tomato');
      expect(sent['need_quantity'], '50');
      expect(sent['need_unit'], 'kg');
      expect(sent['need_max_price'], '60');
      expect(page.items.single.requirementMatch, 'CONFIRMED');
    });

    test('without requirements the request is unchanged', () async {
      final api = _FakeApi();
      final service = ProductService.withApi(api);
      await service.getProducts(feed: true, lat: 10.9, lon: 122.7);
      await service.getProducts(feed: true, lat: 10.9, lon: 122.7, requirements: const BuyerRequirements());
      for (final sent in api.requests) {
        expect(sent.keys.where((k) => k.startsWith('need')), isEmpty);
        expect(sent.keys.toSet(), {'feed', 'lat', 'lon'});
      }
    });

    test('requirements are not sent outside the ranked feed', () async {
      final api = _FakeApi();
      await ProductService.withApi(api).getProducts(
        requirements: const BuyerRequirements(item: 'tomato'),
      );
      expect(api.requests.single.keys.where((k) => k.startsWith('need')), isEmpty);
    });

    test('match state and unmet requirements are read from the feed', () async {
      final api = _FakeApi()
        ..results = [
          _card(1, 'Tomato', match: 'CONFIRMED'),
          _card(2, 'Tomato small lot', match: 'PARTIAL', unmet: ['QUANTITY', 'PRICE']),
          _card(3, 'Eggplant'),
        ];
      final page = await ProductService.withApi(api).getProducts(feed: true);
      expect(page.items.map((p) => p.requirementMatch), ['CONFIRMED', 'PARTIAL', '']);
      expect(page.items[1].unmetRequirements, ['QUANTITY', 'PRICE']);
      expect(page.items[2].unmetRequirements, isEmpty);
      // The server's order (distance tier first) is kept as received.
      expect(page.items.map((p) => p.id), [1, 2, 3]);
    });
  });

  group('BuyerRequirementsSheet', () {
    testWidgets('shows every supported field and says quality is unsupported', (tester) async {
      await _openSheet(tester);
      for (final key in [
        'needItemField', 'needQuantityField', 'needUnitField', 'needMaxPriceField',
        'needDateField', 'needFreshnessField', 'needOnlySwitch', 'needClearButton', 'needApplyButton',
      ]) {
        expect(find.byKey(Key(key)), findsOneWidget, reason: key);
      }
      final note = tester.widget<Text>(find.byKey(const Key('needQualityNote')));
      expect(note.data, contains('Quality grade cannot be matched'));
      expect(note.data, contains('AI freshness is not a quality grade'));
    });

    testWidgets('returns what the buyer entered', (tester) async {
      final harness = await _openSheet(tester);
      await tester.enterText(find.byKey(const Key('needItemField')), 'Tomato');
      await tester.enterText(find.byKey(const Key('needQuantityField')), '50');
      await tester.enterText(find.byKey(const Key('needUnitField')), 'kg');
      await tester.enterText(find.byKey(const Key('needMaxPriceField')), '60');
      await tester.enterText(find.byKey(const Key('needFreshnessField')), '70');
      await _tapApply(tester);

      final needs = harness.result!;
      expect(needs.item, 'Tomato');
      expect(needs.quantity, 50);
      expect(needs.unit, 'kg');
      expect(needs.maxPrice, 60);
      expect(needs.minFreshness, 70);
      expect(needs.neededBy, isNull);
      expect(needs.confirmedOnly, isFalse);
    });

    testWidgets('a quantity needs a unit, and bad numbers are refused', (tester) async {
      final harness = await _openSheet(tester);
      await tester.enterText(find.byKey(const Key('needQuantityField')), '50');
      await tester.enterText(find.byKey(const Key('needFreshnessField')), '150');
      await _tapApply(tester);

      expect(harness.returned, isFalse, reason: 'the sheet stays open');
      expect(find.text('Enter a unit'), findsOneWidget);
      expect(find.text('Enter 1 to 100'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('needUnitField')), 'kg');
      await tester.enterText(find.byKey(const Key('needFreshnessField')), '');
      await tester.enterText(find.byKey(const Key('needMaxPriceField')), '0');
      await _tapApply(tester);
      expect(harness.returned, isFalse);
      expect(find.text('Enter a number above zero'), findsOneWidget);
    });

    testWidgets('picking a date sets the deadline', (tester) async {
      final harness = await _openSheet(tester);
      await tester.enterText(find.byKey(const Key('needItemField')), 'Tomato');
      await tester.ensureVisible(find.byKey(const Key('needDateField')));
      await tester.tap(find.byKey(const Key('needDateField')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await _tapApply(tester);

      final today = DateUtils.dateOnly(DateTime.now());
      expect(harness.result!.neededBy, today);
    });

    testWidgets('opens with the current requirements and Clear empties them', (tester) async {
      final harness = await _openSheet(
        tester,
        initial: const BuyerRequirements(item: 'Tomato', quantity: 50, unit: 'kg', confirmedOnly: true),
      );
      expect(find.widgetWithText(TextFormField, 'Tomato'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, '50'), findsOneWidget);
      expect(tester.widget<SwitchListTile>(find.byKey(const Key('needOnlySwitch'))).value, isTrue);

      final clear = find.byKey(const Key('needClearButton'));
      await tester.ensureVisible(clear);
      await tester.pumpAndSettle();
      await tester.tap(clear);
      await tester.pumpAndSettle();
      expect(harness.returned, isTrue);
      expect(harness.result!.isEmpty, isTrue);
    });

    testWidgets('fits small phones, large text and wide screens', (tester) async {
      for (final size in const [Size(320, 568), Size(360, 740), Size(1280, 800)]) {
        await _openSheet(tester, size: size);
        expect(tester.takeException(), isNull, reason: 'sheet at $size');
        // Never wider than a comfortable form on a wide screen.
        expect(tester.getSize(find.byType(Form)).width, lessThanOrEqualTo(560));
        await tester.pumpWidget(const SizedBox());
      }

      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _openSheet(tester, size: const Size(320, 568));
      expect(tester.takeException(), isNull, reason: 'sheet at 320 wide with large text');
    });
  });

  group('Filipino and Hiligaynon', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));
    tearDown(() => localeController.setLanguage(LocaleController.english));

    testWidgets('sheet and indicators are translated and still fit a small phone', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const expected = {
        'fil': ['Ano ang kailangan mo?', 'Tugma sa kailangan mo', 'Bahagya: kulang ang stock, lampas sa badyet'],
        'hil': ['Ano ang kinahanglan mo?', 'Nagasanto sa kinahanglan mo', 'Bahin lang: kulang ang stock, sobra sa badyet'],
      };
      for (final language in [LocaleController.filipino, LocaleController.hiligaynon]) {
        await localeController.setLanguage(language);
        final words = expected[language.locale.languageCode]!;

        await _openSheet(tester, size: const Size(320, 568));
        expect(tester.takeException(), isNull, reason: 'sheet in ${language.locale}');
        expect(find.text(words[0]), findsOneWidget);
        expect(find.text('What do you need?'), findsNothing);
        await tester.pumpWidget(const SizedBox());

        for (final card in [
          _card(1, 'Kamatis', match: 'CONFIRMED'),
          _card(2, 'Kamatis', match: 'PARTIAL', unmet: ['QUANTITY', 'PRICE']),
        ]) {
          tester.view.physicalSize = const Size(320, 800);
          await tester.pumpWidget(_host(Builder(
            builder: (context) => GridView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: 1,
              gridDelegate: productGridDelegate(context),
              itemBuilder: (_, _) => ProductCard(product: Product.fromJson(card)),
            ),
          )));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'card in ${language.locale}');
          expect(find.text(words[card['requirement_match'] == 'CONFIRMED' ? 1 : 2]), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
        }
      }
    });
  });

  group('ProductCard match indicator', () {
    Future<void> pumpCard(WidgetTester tester, Map<String, dynamic> json, {double width = 360}) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_host(Builder(
        builder: (context) => GridView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: 1,
          gridDelegate: productGridDelegate(context),
          itemBuilder: (_, _) => ProductCard(product: Product.fromJson(json)),
        ),
      )));
      await tester.pumpAndSettle();
    }

    testWidgets('confirmed match is labelled', (tester) async {
      await pumpCard(tester, _card(1, 'Tomato', match: 'CONFIRMED'));
      expect(find.byKey(const Key('matchConfirmed')), findsOneWidget);
      expect(find.text('Meets your needs'), findsOneWidget);
      expect(find.byKey(const Key('matchPartial')), findsNothing);
    });

    testWidgets('partial match names what is unmet and is not shown as confirmed', (tester) async {
      await pumpCard(tester, _card(2, 'Tomato', match: 'PARTIAL', unmet: ['QUANTITY', 'PRICE']));
      expect(find.byKey(const Key('matchPartial')), findsOneWidget);
      expect(find.text('Partial: not enough stock, over budget'), findsOneWidget);
      expect(find.byKey(const Key('matchConfirmed')), findsNothing);
      expect(find.text('Meets your needs'), findsNothing);
    });

    testWidgets('no indicator without requirements or for other products', (tester) async {
      await pumpCard(tester, _card(3, 'Eggplant'));
      expect(find.byKey(const Key('matchConfirmed')), findsNothing);
      expect(find.byKey(const Key('matchPartial')), findsNothing);

      // An unknown state from the server is never shown as a match.
      await pumpCard(tester, _card(4, 'Okra', match: 'MAYBE'));
      expect(find.byKey(const Key('matchConfirmed')), findsNothing);
      expect(find.byKey(const Key('matchPartial')), findsNothing);
    });

    testWidgets('the indicator fits a narrow card with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpCard(
        tester,
        _card(5, 'Tomato', match: 'PARTIAL', unmet: ['AVAILABILITY', 'QUANTITY', 'UNIT', 'PRICE', 'DATE', 'FRESHNESS']),
        width: 320,
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('matchPartial')), findsOneWidget);
    });
  });
}
