import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/seller_finance_service.dart';
import 'package:bagsak_ani/widgets/sales_record_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeApi extends Fake implements ApiService {
  final List<dynamic> bodies = [];

  @override
  Future<dynamic> post(String endpoint, {dynamic body, Duration timeout = const Duration(seconds: 15)}) async {
    expect(endpoint, '/api/statements/sales-record/');
    bodies.add(body);
    return {
      'code': 'BA-7KQ2-MX4P-HT9C',
      'period': 'November 2026',
      'total_sales': '12500.00',
      'completed_orders': 18,
      'pdf_url': 'https://api.test/api/statements/sales-record/pdf/?t=abc',
      'verify_url': 'https://api.test/verify/',
    };
  }
}

Widget _app(Widget child) => MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalization.supportedLocales,
      localizationsDelegates: AppLocalization.delegates,
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  testWidgets('last month makes the record, opens the PDF and shows the check code', (tester) async {
    final api = _FakeApi();
    final opened = <Uri>[];
    await tester.pumpWidget(_app(SalesRecordCard(
      service: SellerFinanceService(api),
      today: DateTime(2026, 1, 15),
      open: (uri) async {
        opened.add(uri);
        return true;
      },
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('Landbank'), findsOneWidget);
    await tester.tap(find.text('Last month'));
    await tester.pumpAndSettle();
    // January -> December of the year before.
    expect(api.bodies.single, {'period': 'MONTH', 'value': '2025-12'});
    expect(opened.single.toString(), contains('/sales-record/pdf/'));
    expect(find.text('Check code: BA-7KQ2-MX4P-HT9C'), findsOneWidget);
    expect(find.textContaining('18 completed orders'), findsOneWidget);
    expect(find.textContaining('https://api.test/verify/'), findsOneWidget);
  });

  testWidgets('this year and last year send the year', (tester) async {
    final api = _FakeApi();
    await tester.pumpWidget(_app(SalesRecordCard(
      service: SellerFinanceService(api),
      today: DateTime(2026, 6, 1),
      open: (_) async => true,
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Last year'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('This year'));
    await tester.pumpAndSettle();
    expect(api.bodies, [
      {'period': 'YEAR', 'value': '2025'},
      {'period': 'YEAR', 'value': '2026'},
    ]);
  });
}
