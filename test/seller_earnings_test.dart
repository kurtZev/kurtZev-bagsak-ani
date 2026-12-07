import 'dart:async';

import 'package:bagsak_ani/screens/seller/seller_earnings_section.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/seller_finance_service.dart';
import 'package:bagsak_ani/widgets/skeleton/skeleton_layouts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The dashboard's earnings cards show the server's totals as sent, a
/// skeleton while they load and a dash when they cannot be loaded. The
/// calculator is an estimate and never calls the server.
class _FakeApi extends Fake implements ApiService {
  _FakeApi(this.respond);

  final Future<dynamic> Function() respond;
  final List<String> gets = [];
  int posts = 0;

  @override
  Future<dynamic> get(String endpoint, {Map<String, dynamic>? queryParams}) {
    gets.add(endpoint);
    return respond();
  }

  @override
  Future<dynamic> post(String endpoint, {dynamic body, Duration timeout = const Duration(seconds: 15)}) async {
    posts++;
    return null;
  }
}

Map<String, dynamic> _summary({String rate = '3.00'}) => {
      'commission_rate_percent': rate,
      'gross_sales': '6000.00',
      'platform_fees': '180.00',
      'refunds_adjustments': '0.00',
      'other_deductions': '0.00',
      'net_earnings': '5820.00',
      'completed_sales_count': 2,
    };

int _statementsOpened = 0;
int _ordersOpened = 0;

Future<void> _pump(WidgetTester tester, _FakeApi api, {Size size = const Size(420, 900), bool settle = true}) async {
  _statementsOpened = 0;
  _ordersOpened = 0;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: SellerEarningsSection(
          service: SellerFinanceService(api),
          onOpenStatements: () => _statementsOpened++,
          onOpenOrders: () => _ordersOpened++,
        ),
      ),
    ),
  ));
  if (settle) await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the server totals and the rate it charged', (tester) async {
    final api = _FakeApi(() async => _summary());
    await _pump(tester, api);

    expect(api.gets, ['/api/statements/summary/']);
    expect(find.text('₱6,000'), findsOneWidget);
    expect(find.text('₱180'), findsOneWidget);
    expect(find.text('₱5,820'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('3% of completed sales'), findsOneWidget);
  });

  testWidgets('a rate of zero is shown as zero, not hidden', (tester) async {
    final api = _FakeApi(() async => {
          ..._summary(rate: '0.00'),
          'platform_fees': '0.00',
          'net_earnings': '6000.00',
        });
    await _pump(tester, api);
    expect(find.text('0% of completed sales'), findsOneWidget);
    expect(find.text('₱0'), findsOneWidget);
  });

  testWidgets('skeletons while loading, then the figures', (tester) async {
    final gate = Completer<dynamic>();
    final api = _FakeApi(() => gate.future);
    await _pump(tester, api, settle: false);
    await tester.pump();

    expect(find.byType(SkeletonStatValue), findsNWidgets(4));
    expect(find.textContaining('₱'), findsNothing);

    gate.complete(_summary());
    await tester.pumpAndSettle();
    expect(find.byType(SkeletonStatValue), findsNothing);
    expect(find.text('₱180'), findsOneWidget);
  });

  testWidgets('a failed load shows dashes and a retry, never zeros', (tester) async {
    var fail = true;
    final api = _FakeApi(() async {
      if (fail) throw Exception('offline');
      return _summary();
    });
    await _pump(tester, api);

    expect(find.text('—'), findsNWidgets(4));
    expect(find.textContaining('₱'), findsNothing);
    expect(find.text('Earnings could not be loaded.'), findsOneWidget);

    fail = false;
    await tester.tap(find.byKey(const Key('earningsRetry')));
    await tester.pumpAndSettle();
    expect(find.text('₱5,820'), findsOneWidget);
    expect(find.text('Earnings could not be loaded.'), findsNothing);
  });

  testWidgets('cards open the statement of account and the orders', (tester) async {
    await _pump(tester, _FakeApi(() async => _summary()));

    await tester.tap(find.byKey(const Key('earningsSalesCard')));
    await tester.tap(find.byKey(const Key('earningsNetCard')));
    expect(_statementsOpened, 2);
    await tester.tap(find.byKey(const Key('earningsOrdersCard')));
    expect(_ordersOpened, 1);
    await tester.pumpAndSettle();
  });

  testWidgets('the commission card opens and closes the breakdown', (tester) async {
    await _pump(tester, _FakeApi(() async => _summary()));
    expect(find.byKey(const Key('earningsBreakdown')), findsNothing);

    await tester.tap(find.byKey(const Key('earningsCommissionCard')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('earningsBreakdown')), findsOneWidget);
    expect(find.text('3%'), findsOneWidget);
    expect(find.textContaining('separate from subscription plans'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('earningsOpenStatements')));
    await tester.tap(find.byKey(const Key('earningsOpenStatements')));
    expect(_statementsOpened, 1);

    await tester.ensureVisible(find.byKey(const Key('earningsCommissionCard')));
    await tester.tap(find.byKey(const Key('earningsCommissionCard')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('earningsBreakdown')), findsNothing);
  });

  testWidgets('the calculator estimates with the server rate and sends nothing', (tester) async {
    final api = _FakeApi(() async => _summary());
    await _pump(tester, api);
    await tester.tap(find.byKey(const Key('earningsCommissionCard')));
    await tester.pumpAndSettle();

    Text shown(String key) => tester.widget<Text>(find.byKey(Key(key)));
    expect(shown('earningsCalcCommission').data, '—');
    expect(find.textContaining('Estimate only'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('earningsCalcField')));
    await tester.enterText(find.byKey(const Key('earningsCalcField')), '1000');
    await tester.pump();
    expect(shown('earningsCalcCommission').data, '₱30');
    expect(shown('earningsCalcEarnings').data, '₱970');

    await tester.enterText(find.byKey(const Key('earningsCalcField')), '5000');
    await tester.pump();
    expect(shown('earningsCalcCommission').data, '₱150');
    expect(shown('earningsCalcEarnings').data, '₱4,850');

    // Letters and minus signs are not accepted.
    // Centavos are kept, rounded half up.
    await tester.enterText(find.byKey(const Key('earningsCalcField')), '333.50');
    await tester.pump();
    expect(shown('earningsCalcCommission').data, '₱10.01');
    expect(shown('earningsCalcEarnings').data, '₱323.49');

    await tester.enterText(find.byKey(const Key('earningsCalcField')), '-5abc');
    await tester.pump();
    expect(shown('earningsCalcCommission').data, '—');

    expect(api.gets.length, 1, reason: 'typing never calls the server');
    expect(api.posts, 0);
  });

  testWidgets('no overflow on phone, tablet and desktop widths', (tester) async {
    for (final size in const [Size(320, 900), Size(390, 900), Size(768, 900), Size(1366, 900)]) {
      await _pump(tester, _FakeApi(() async => _summary()), size: size);
      await tester.tap(find.byKey(const Key('earningsCommissionCard')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'width ${size.width}');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('with animations off the cards still work', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _pump(tester, _FakeApi(() async => _summary()));
    await tester.tap(find.byKey(const Key('earningsCommissionCard')));
    await tester.pump();
    expect(find.byKey(const Key('earningsBreakdown')), findsOneWidget);
  });
}
