import 'package:flutter/rendering.dart';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bagsak_ani/config/feature_flags.dart';
import 'package:bagsak_ani/generated/app_localizations.dart';
import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/repositories/payment_repository.dart';
import 'package:bagsak_ani/repositories/price_repository.dart';
import 'package:bagsak_ani/screens/payments/pay_to_account_screen.dart';
import 'package:bagsak_ani/widgets/farmer_owes_card.dart';

class _FakePayments extends PaymentRepository {
  _FakePayments(this.status, {this.seatStatus});
  final Map<String, dynamic>? status;
  final Map<String, dynamic>? seatStatus;
  final started = <String>[];
  @override
  Future<Map<String, dynamic>?> owed() async => status;
  @override
  Future<Map<String, dynamic>?> seat() async => seatStatus;
  @override
  Future<void> startFreeSeat(String vehicle) async => started.add(vehicle);
  @override
  Future<Map<String, dynamic>> sendProof(int paymentId, String reference, Uint8List receipt) async =>
      {'payment': {'id': paymentId, 'amount': '200.00', 'transfer_step': 'checking'}};
}

Widget _app(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );

const _payment = {
  'id': 7,
  'amount': '200.00',
  'reference': 'BA-1234',
  'transfer_step': 'send_receipt',
  'pay_to': {
    'account_name': 'SmartPath Tech',
    'account_number': '09171112222',
    'qr_url': '',
    'instructions': '',
    'collected_by': 'SmartPath Tech receives this payment for BagsakAni.',
  },
};

void main() {
  testWidgets('pay to account shows where to send the money and who receives it', (tester) async {
    await tester.pumpWidget(_app(const PayToAccountScreen(payment: _payment)));
    await tester.pumpAndSettle();
    expect(find.textContaining('SmartPath Tech, 09171112222'), findsOneWidget);
    expect(find.textContaining('for BagsakAni'), findsOneWidget);
    expect(find.byKey(const ValueKey('pay-reference')), findsOneWidget);
    // No receipt yet: it asks for one instead of sending.
    await tester.enterText(find.byKey(const ValueKey('pay-reference')), '1234567890');
    await tester.tap(find.byKey(const ValueKey('pay-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Add a photo of your GCash receipt first.'), findsOneWidget);
  });

  testWidgets('a long payment code stays on one line on a 360px phone', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(_app(PayToAccountScreen(payment: {..._payment, 'reference': 'BA-CA6682EC783A4A4D'})));
    await tester.pumpAndSettle();
    const c = 'BA-CA6682EC783A4A4D';
    final eds = tester.allRenderObjects.whereType<RenderEditable>().where((r) => r.text?.toPlainText() == c).toList();
    expect(eds, hasLength(1));
    final tops = eds.single.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: c.length)).map((b) => b.top).toSet();
    expect(tops, hasLength(1), reason: 'the code must not wrap');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a sent receipt shows that staff are checking', (tester) async {
    await tester.pumpWidget(_app(PayToAccountScreen(
        payment: Map<String, dynamic>.from(_payment)..['transfer_step'] = 'checking')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pay-checking')), findsOneWidget);
    expect(find.byKey(const ValueKey('pay-submit')), findsNothing);
  });

  testWidgets('a sent SmartPath Delivery subscription receipt says SmartPath checks it', (tester) async {
    await tester.pumpWidget(_app(PayToAccountScreen(
        payment: Map<String, dynamic>.from(_payment)
          ..['transfer_step'] = 'checking'
          ..['checked_by'] = 'smartpath')));
    await tester.pumpAndSettle();
    expect(find.text('Thank you. SmartPath is checking your payment.'), findsOneWidget);
    expect(find.textContaining('BagsakAni staff'), findsNothing);
  });

  testWidgets('the farmer card calls the seat the SmartPath Delivery subscription', (tester) async {
    await tester.pumpWidget(_app(FarmerOwesCard(
        repository: _FakePayments({'owed': '0.00', 'blocked': false, 'seat_fee': '300.00'}))));
    await tester.pumpAndSettle();
    expect(find.text('SmartPath Delivery subscription'), findsOneWidget);
    expect(find.text('BagsakAni Delivery'), findsNothing);
  });

  testWidgets('farmer sees what he owes and that cash orders are paused', (tester) async {
    await tester.pumpWidget(_app(FarmerOwesCard(
        repository: _FakePayments({'owed': '1100.00', 'blocked': true, 'seat_fee': '300.00'}))));
    await tester.pumpAndSettle();
    expect(find.textContaining('You owe BagsakAni'), findsOneWidget);
    expect(find.text('Cash orders are paused until you pay.'), findsOneWidget);
    expect(find.byKey(const ValueKey('farmer-pay-owed')), findsOneWidget);
    expect(find.byKey(const ValueKey('farmer-pay-seat')), findsOneWidget);
  });

  testWidgets('a farmer who owes nothing sees only the delivery seat', (tester) async {
    await tester.pumpWidget(_app(FarmerOwesCard(
        repository: _FakePayments({'owed': '0.00', 'blocked': false, 'seat_fee': '300.00'}))));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('farmer-pay-owed')), findsNothing);
    expect(find.byKey(const ValueKey('farmer-pay-seat')), findsOneWidget);
  });

  testWidgets('a new farmer starts his free delivery month; the perk is said plainly', (tester) async {
    final fake = _FakePayments({'owed': '0.00', 'blocked': false, 'seat_fee': '300.00'},
        seatStatus: {'trial_used': false, 'active': false, 'seats': []});
    await tester.pumpWidget(_app(FarmerOwesCard(repository: fake)));
    await tester.pumpAndSettle();
    expect(find.textContaining('show first in the market'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('farmer-free-seat')));
    await tester.pumpAndSettle();
    expect(fake.started, ['motorcycle']);
  });

  testWidgets('an active seat shows until when, and no buy buttons', (tester) async {
    final end = DateTime.now().add(const Duration(days: 20));
    await tester.pumpWidget(_app(FarmerOwesCard(
        repository: _FakePayments({'owed': '0.00', 'blocked': false, 'seat_fee': '300.00'}, seatStatus: {
      'trial_used': true,
      'active': true,
      'seats': [
        {'starts_at': DateTime.now().subtract(const Duration(days: 10)).toIso8601String(), 'ends_at': end.toIso8601String()}
      ],
    }))));
    await tester.pumpAndSettle();
    expect(find.textContaining('On until'), findsOneWidget);
    expect(find.byKey(const ValueKey('farmer-pay-seat')), findsNothing);
    expect(find.byKey(const ValueKey('farmer-free-seat')), findsNothing);
  });

  test('price hint reads the server shape: retail, SRP max and the guide', () {
    final h = PriceHint.fromJson({
      'retail': {'low': '60.00', 'high': '120.00', 'unit': 'kg', 'date': '2026-12-08'},
      'suggested_farm_price': {'low': '66.42', 'high': '66.42', 'price': '66.42', 'farmgate': '44.03',
                               'you_keep': '59.78', 'unit': 'kg'},
      'ceiling': {'max': '90.00', 'unit': 'kg'},
      'stale': false,
    });
    expect(h.daHigh, 120);
    expect(h.ceiling, 90);
    expect(h.farmgate, 44.03);
    expect(h.suggested, 66.42);
    expect(h.youKeep, 59.78);
  });

  test('AI freshness off: no percentage badge even with a scan', () {
    FeatureFlags.aiFreshness = false;
    final p = Product.fromJson({
      'id': 1, 'name': 'Tomato', 'price': '66.00', 'unit': 'kg', 'quantity': '10',
      'freshness_scanned': true, 'freshness_percentage': 92, 'freshness_label': 'Very fresh',
    });
    expect(p.hasFreshnessBadge, isFalse);
  });

  test('product reads market compare and the condition note', () {
    final p = Product.fromJson({
      'id': 1, 'name': 'Tomato', 'price': '66.00', 'unit': 'kg', 'quantity': '10',
      'condition_note': 'Small, some marks',
      'market_compare': {'market_price': '100.00', 'unit': 'kg', 'you_save': '34.00'},
    });
    expect(p.conditionNote, 'Small, some marks');
    expect(p.marketPrice, 100);
    expect(p.marketSave, 34);
  });
}
