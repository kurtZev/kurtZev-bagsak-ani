import 'package:bagsak_ani/screens/seller/seller_agreement_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_statements_screen.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/seller_finance_service.dart';
import 'package:bagsak_ani/utils/seller_agreement_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Seller Agreement and Statement of Account screens show exactly what the
/// server sends, and the agreement can only be accepted after reading to the
/// end and ticking the (initially unticked) box.
class _FakeApi extends Fake implements ApiService {
  _FakeApi(this.responses);

  final Map<String, dynamic> responses;
  final List<String> posts = [];
  final List<dynamic> bodies = [];

  @override
  Future<dynamic> get(String endpoint, {Map<String, dynamic>? queryParams}) async {
    final value = responses[endpoint];
    if (value is Exception) throw value;
    return value;
  }

  @override
  Future<dynamic> post(String endpoint, {dynamic body, Duration timeout = const Duration(seconds: 15)}) async {
    posts.add(endpoint);
    bodies.add(body);
    return responses['POST $endpoint'];
  }
}

Map<String, dynamic> _agreement({int sections = 10}) => {
      'id': 1,
      'version': '1.0',
      'title': 'BagsakAni Seller Agreement',
      'effective_date': '2026-11-28',
      'summary_of_changes': 'First version.',
      'requires_reacceptance': true,
      'content': '',
      'sections': [
        for (var i = 1; i <= sections; i++)
          {
            'heading': '$i. Section heading $i',
            'body': List.generate(6, (j) => '- Rule $j of section $i, written in plain words for sellers.').join('\n'),
          },
      ],
    };

Map<String, dynamic> _status({bool required = true, String? accepted}) => {
      'current_version': '1.0',
      'required_version': '1.0',
      'has_accepted_current': !required,
      'acceptance_required': required,
      'accepted_version': accepted,
      'accepted_at': accepted == null ? null : '2026-11-29T09:00:00+08:00',
    };

Map<String, dynamic> _statement({int? id, String status = 'FINALIZED'}) => {
      'id': id,
      'statement_number': id == null ? '' : 'SOA-2026W47-000012',
      'seller_id': 12,
      'seller_account_id': 40,
      'seller_name': 'Test Farm',
      'period_start': '2026-11-16',
      'period_end': '2026-11-22',
      'generated_at': '2026-11-23T00:05:00+08:00',
      'status': status,
      'status_label': status,
      'status_hint': '',
      'completed_sales_count': 3,
      'transaction_count': 2,
      'gross_sales': '1250.50',
      'commission_rate_percent': '5.00',
      'commission_rate_label': '5% (3% on suki orders)',
      'platform_fees': '62.53',
      'refunds_adjustments': '-100.00',
      'other_deductions': '0.00',
      'net_earnings': '1087.97',
      'paid_at': null,
      'payout_reference': '',
      'deductions_breakdown': [
        {'code': 'PLATFORM_COMMISSION', 'label': 'BagsakAni fee on sales (5% (3% on suki orders))', 'amount': '62.53'},
      ],
      'items': [
        {
          'item_type': 'SALE', 'order_number': 'BSA-AAAA1111', 'description': 'Tomatoes', 'variant_label': '',
          'quantity': '5.00', 'unit': 'kg', 'unit_price': '250.10', 'payment_method': 'COD',
          'order_status': 'COMPLETED', 'transaction_at': '2026-11-18T10:00:00+08:00', 'is_late': false,
          'gross_amount': '1250.50', 'fee_amount': '62.53', 'net_amount': '1187.97', 'fee_rate_percent': '5.00',
          'is_suki': false,
        },
        {
          'item_type': 'ADJUSTMENT', 'order_number': 'BSA-BBBB2222', 'description': 'Refund: bruised',
          'variant_label': '', 'quantity': null, 'unit': '', 'unit_price': null, 'payment_method': 'COD',
          'order_status': 'COMPLETED', 'transaction_at': '2026-11-19T10:00:00+08:00', 'is_late': false,
          'gross_amount': '-100.00', 'fee_amount': '0.00', 'net_amount': '-100.00',
        },
      ],
    };

Future<void> _pump(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(420, 820);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: screen));
  await tester.pumpAndSettle();
}

ElevatedButton _acceptButton(WidgetTester tester) =>
    tester.widget<ElevatedButton>(find.byKey(const Key('agreementAcceptButton')));

void main() {
  group('Seller Agreement screen', () {
    testWidgets('accept stays disabled until scrolled to the end and ticked', (tester) async {
      final api = _FakeApi({
        '/api/seller-agreement/current/': {'agreement': _agreement(), 'status': _status()},
        'POST /api/seller-agreement/accept/': {'status': _status(required: false, accepted: '1.0')},
      });
      await _pump(tester, SellerAgreementScreen(service: SellerFinanceService(api)));

      expect(find.text('BagsakAni Seller Agreement'), findsOneWidget);
      expect(find.textContaining('Version 1.0'), findsOneWidget);
      final checkbox = tester.widget<CheckboxListTile>(find.byKey(const Key('agreementCheckbox')));
      expect(checkbox.value, isFalse, reason: 'never pre-checked');
      expect(_acceptButton(tester).onPressed, isNull);

      // Ticking alone is not enough.
      await tester.tap(find.byKey(const Key('agreementCheckbox')));
      await tester.pump();
      expect(_acceptButton(tester).onPressed, isNull);

      // Reaching the end enables it.
      await tester.scrollUntilVisible(find.text('10. Section heading 10'), 400,
          scrollable: find.byType(Scrollable).first);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(find.text('10. Section heading 10'), findsOneWidget);
      expect(_acceptButton(tester).onPressed, isNotNull);

      await tester.tap(find.byKey(const Key('agreementAcceptButton')));
      await tester.pump();
      expect(api.posts, ['/api/seller-agreement/accept/']);
      expect(api.bodies.single, {'version': '1.0', 'agreed': true});
    });

    testWidgets('scrolling without ticking keeps it disabled', (tester) async {
      final api = _FakeApi({
        '/api/seller-agreement/current/': {'agreement': _agreement(), 'status': _status()},
      });
      await _pump(tester, SellerAgreementScreen(service: SellerFinanceService(api)));
      await tester.scrollUntilVisible(find.text('10. Section heading 10'), 400,
          scrollable: find.byType(Scrollable).first);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(_acceptButton(tester).onPressed, isNull);
    });

    testWidgets('already accepted: shows the record, no accept controls', (tester) async {
      final api = _FakeApi({
        '/api/seller-agreement/current/': {
          'agreement': _agreement(sections: 2),
          'status': _status(required: false, accepted: '1.0'),
        },
      });
      await _pump(tester, SellerAgreementScreen(service: SellerFinanceService(api)));
      expect(find.textContaining('You accepted version 1.0'), findsOneWidget);
      expect(find.byKey(const Key('agreementAcceptButton')), findsNothing);
    });

    testWidgets('load failure shows a retry', (tester) async {
      final api = _FakeApi({'/api/seller-agreement/current/': ApiException('offline', statusCode: 503)});
      await _pump(tester, SellerAgreementScreen(service: SellerFinanceService(api)));
      expect(find.text('Could not load the Seller Agreement'), findsOneWidget);
    });

    test('the server refusal code is recognised', () {
      final refusal = ApiException('x', statusCode: 403, data: {'error_code': 'SELLER_AGREEMENT_REQUIRED'});
      expect(SellerAgreementGate.isRequiredError(refusal), isTrue);
      expect(SellerAgreementGate.isRequiredError(ApiException('x', statusCode: 403)), isFalse);
    });
  });

  group('Statement of Account screens', () {
    testWidgets('list shows the running week and past statements', (tester) async {
      final api = _FakeApi({
        '/api/statements/': {
          'current_week': _statement(status: 'PENDING'),
          'results': [_statement(id: 5, status: 'PAID')],
        },
      });
      await _pump(tester, SellerStatementsScreen(service: SellerFinanceService(api)));
      expect(find.text('This week so far'), findsOneWidget);
      expect(find.text('Pending'), findsOneWidget);
      expect(find.text('Paid'), findsOneWidget);
      expect(find.text('SOA-2026W47-000012'), findsOneWidget);
      expect(find.text('₱1,087.97'), findsNWidgets(2));
    });

    testWidgets('empty history explains when statements appear', (tester) async {
      final api = _FakeApi({
        '/api/statements/': {'current_week': _statement(status: 'PENDING'), 'results': []},
      });
      await _pump(tester, SellerStatementsScreen(service: SellerFinanceService(api)));
      expect(find.text('No statements yet'), findsOneWidget);
    });

    testWidgets('detail shows server totals, deductions and transactions', (tester) async {
      final api = _FakeApi({'/api/statements/5/': _statement(id: 5)});
      await _pump(tester, SellerStatementDetailScreen(statementId: 5, service: SellerFinanceService(api)));
      expect(find.text('Finalized'), findsOneWidget);
      expect(find.text('₱1,087.97'), findsOneWidget);
      expect(find.text('-₱100'), findsWidgets);
      expect(find.textContaining('BagsakAni fee on sales'), findsOneWidget);
      expect(find.text('Platform fees (5% (3% on suki orders))'), findsOneWidget);
      expect(find.text('Download PDF'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Tomatoes'), 200);
      expect(find.text('Tomatoes'), findsOneWidget);
      expect(find.textContaining('Platform fees 5%: -₱62.53'), findsOneWidget);
    });
  });
}
