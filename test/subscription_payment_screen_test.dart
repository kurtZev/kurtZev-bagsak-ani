import 'dart:convert';

import 'package:bagsak_ani/screens/seller/subscription_payment_screen.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/subscription_service.dart';
import 'package:bagsak_ani/utils/image_picking.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The Pro / Premium GCash payment screen shows the account the backend
/// reports (never one built into the app) and sends the payment with its
/// receipt, leaving price and status to the server.
class _FakeApi extends Fake implements ApiService {
  Map<String, dynamic>? settings;
  Object? settingsError;
  Object? submitError;
  Map<String, String>? sentFields;
  List<MultipartFileData> sentFiles = const [];
  int settingsCalls = 0;

  _FakeApi({this.settings, this.settingsError});

  @override
  Future<dynamic> get(String endpoint, {Map<String, dynamic>? queryParams}) async {
    if (endpoint == '/api/subscriptions/payment-settings/') {
      settingsCalls++;
      if (settingsError != null) throw settingsError!;
      return settings;
    }
    if (endpoint == '/api/subscriptions/requests/') return <dynamic>[];
    return <String, dynamic>{'status': 'PENDING', 'plan': 'pro', 'pending_request': {'plan': 'pro'}};
  }

  @override
  Future<dynamic> multipartRequestMulti({
    required String method,
    required String endpoint,
    Map<String, String>? fields,
    List<MultipartFileData> files = const [],
    void Function(double progress)? onProgress,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    sentFields = fields;
    sentFiles = files;
    if (submitError != null) throw submitError!;
    return <String, dynamic>{
      'message': 'Payment submitted. Waiting for admin verification.',
      'status': 'PENDING',
      'plan': 'pro',
      'pending_request': {'plan': 'pro'},
    };
  }
}

Map<String, dynamic> settingsJson({
  bool enabled = true,
  String number = '09171234567',
  String name = 'BagSakAni',
  String? instructions = 'Send the exact subscription amount to this GCash account.',
}) =>
    {
      'gcash_enabled': enabled,
      'payment_method': 'GCASH',
      'gcash_account_name': enabled ? name : null,
      'gcash_number': enabled ? number : null,
      'gcash_qr_url': null,
      'payment_instructions': enabled ? instructions : null,
      'pro_price': '99.00',
      'premium_price': '199.00',
    };

// A valid 1x1 PNG, so the receipt preview decodes.
final PickedImage _receipt = PickedImage(
  bytes: base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  ),
  filename: 'receipt.png',
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<_FakeApi> pump(
    WidgetTester tester,
    _FakeApi api, {
    SubscriptionPlan plan = SubscriptionPlan.pro,
    PickedImage? receipt,
  }) async {
    tester.view.physicalSize = const Size(420, 3200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final service = SubscriptionService.withApi(api);
    // Opened over the plans page, with the app's toast host, as in the app.
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => AppToastHost(child: child!),
      home: const Scaffold(body: Text('Plans page')),
    ));
    tester.state<NavigatorState>(find.byType(Navigator)).push(MaterialPageRoute(
      builder: (_) => SubscriptionPaymentScreen(plan: plan, service: service, initialReceipt: receipt),
    ));
    await tester.pumpAndSettle();
    return api;
  }

  Future<void> fillForm(WidgetTester tester, {String reference = '1234 567 890123', String amount = '99'}) async {
    await tester.enterText(find.byKey(const ValueKey('payment_reference')), reference);
    await tester.enterText(find.byKey(const ValueKey('amount_paid')), amount);
    await tester.pump();
  }

  ElevatedButton submitButton(WidgetTester tester) =>
      tester.widget<ElevatedButton>(find.byKey(const ValueKey('submit_payment')));

  testWidgets('shows the GCash account, price and steps from the backend', (tester) async {
    await pump(tester, _FakeApi(settings: settingsJson()));

    expect(find.text('BagSakAni Pro'), findsOneWidget);
    expect(find.text('₱99 / 1 month'), findsOneWidget);
    expect(find.text('BagSakAni'), findsOneWidget);
    expect(find.text('09171234567'), findsOneWidget);
    expect(find.text('Copy GCash Number'), findsOneWidget);
    expect(find.text('Send the exact subscription amount to this GCash account.'), findsOneWidget);
    expect(find.text('Open GCash.'), findsOneWidget);
    expect(find.text('Copy your GCash reference number.'), findsOneWidget);
    expect(find.text('You may optionally upload your GCash receipt.'), findsOneWidget);
    expect(find.text('Wait for admin approval.'), findsOneWidget);
    expect(find.text('GCash reference number (required)'), findsOneWidget);
    expect(find.text('Upload GCash Receipt (Optional)'), findsOneWidget);
    expect(find.text('Upload Receipt (Optional)'), findsOneWidget);
    expect(find.textContaining('The receipt comes from GCash.'), findsOneWidget);
    expect(find.text('Submit Payment'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a changed account number shows without an app change', (tester) async {
    await pump(tester, _FakeApi(settings: settingsJson(number: '09987654321', name: 'BagSakAni Payments')));

    expect(find.text('09987654321'), findsOneWidget);
    expect(find.text('BagSakAni Payments'), findsOneWidget);
    expect(find.text('09171234567'), findsNothing);
  });

  testWidgets('premium uses the server premium price', (tester) async {
    await pump(tester, _FakeApi(settings: settingsJson()), plan: SubscriptionPlan.premium);

    expect(find.text('₱199 / 3 months'), findsOneWidget);
  });

  testWidgets('disabled GCash payments: no form, a clear message', (tester) async {
    await pump(tester, _FakeApi(settings: settingsJson(enabled: false)));

    expect(find.text('GCash payments are paused'), findsOneWidget);
    expect(find.text('Submit Payment'), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('settings that fail to load show an error and retry', (tester) async {
    final api = _FakeApi(settingsError: NetworkException());
    await pump(tester, api);

    expect(find.text('Payment details unavailable'), findsOneWidget);
    expect(find.text('Network error. Please check your connection.'), findsOneWidget);

    api
      ..settingsError = null
      ..settings = settingsJson();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(api.settingsCalls, 2);
    expect(find.text('09171234567'), findsOneWidget);
  });

  testWidgets('submit needs the reference and amount, never the receipt', (tester) async {
    await pump(tester, _FakeApi(settings: settingsJson()));

    expect(submitButton(tester).onPressed, isNull);
    expect(find.text('Please enter the GCash reference number.'), findsOneWidget);

    await fillForm(tester, reference: '123456789');
    expect(submitButton(tester).onPressed, isNotNull);
    expect(find.text('Please upload your GCash receipt.'), findsNothing);
  });

  testWidgets('submits a GCash reference without a receipt', (tester) async {
    final api = await pump(tester, _FakeApi(settings: settingsJson()));
    await fillForm(tester, reference: '123456789');

    await tester.tap(find.byKey(const ValueKey('submit_payment')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Receipt: Not uploaded'), findsOneWidget);
    await tester.tap(find.widgetWithText(ElevatedButton, 'Submit'));
    await tester.pumpAndSettle();

    expect(api.sentFields!['payment_reference'], '123456789');
    expect(api.sentFiles, isEmpty);
    expect(find.text('Plans page'), findsOneWidget);
  });

  testWidgets('submits the GCash payment with its receipt; no price or status from the app', (tester) async {
    final api = await pump(tester, _FakeApi(settings: settingsJson()), receipt: _receipt);
    await fillForm(tester);

    expect(submitButton(tester).onPressed, isNotNull);
    await tester.tap(find.byKey(const ValueKey('submit_payment')));
    await tester.pumpAndSettle();
    expect(find.text('Submit payment?'), findsOneWidget);
    expect(find.textContaining('GCash reference: 1234567890123'), findsOneWidget);
    expect(find.textContaining('Receipt: Attached'), findsOneWidget);

    await tester.tap(find.widgetWithText(ElevatedButton, 'Submit'));
    await tester.pumpAndSettle();

    final fields = api.sentFields!;
    expect(fields['plan_id'], 'pro');
    expect(fields['payment_method'], 'GCASH');
    expect(fields['payment_reference'], '1234567890123');
    expect(fields['amount_paid'], '99.00');
    expect(fields['payment_date'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    for (final forbidden in ['price', 'status', 'payment_status', 'approved_by', 'approved_at', 'is_active']) {
      expect(fields.containsKey(forbidden), isFalse, reason: forbidden);
    }
    expect(api.sentFiles.single.field, 'receipt');
    expect(find.text('Payment submitted. Waiting for admin verification.'), findsOneWidget);
    // Back on the plans page.
    expect(find.text('Plans page'), findsOneWidget);
    expect(find.byType(SubscriptionPaymentScreen), findsNothing);
  });

  testWidgets('a wrong amount is called out before submitting', (tester) async {
    await pump(tester, _FakeApi(settings: settingsJson()), receipt: _receipt);
    await fillForm(tester, amount: '90');

    await tester.tap(find.byKey(const ValueKey('submit_payment')));
    await tester.pumpAndSettle();

    expect(find.textContaining('The Pro price is ₱99'), findsOneWidget);
  });

  testWidgets('a refused payment shows the server reason, not a raw error', (tester) async {
    final api = _FakeApi(settings: settingsJson());
    api.submitError = ApiException(
      'You already have a subscription payment waiting for admin verification.',
      statusCode: 409,
      data: {
        'error_code': 'SUBSCRIPTION_PENDING_APPROVAL',
        'detail': 'You already have a subscription payment waiting for admin verification.',
      },
    );
    await pump(tester, api, receipt: _receipt);
    await fillForm(tester);

    await tester.tap(find.byKey(const ValueKey('submit_payment')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Submit'));
    await tester.pumpAndSettle();

    expect(find.text('You already have a subscription payment waiting for admin verification.'), findsOneWidget);
    // Still on the form, ready to try again.
    expect(find.text('Submit Payment'), findsOneWidget);
    expect(submitButton(tester).onPressed, isNotNull);
  });

  testWidgets('a field error never shows the field name', (tester) async {
    final api = _FakeApi(settings: settingsJson());
    api.submitError = ApiException(
      'receipt: Payment receipt is not a valid or readable image.',
      statusCode: 400,
      data: {
        'receipt': ['Payment receipt is not a valid or readable image.'],
      },
    );
    await pump(tester, api, receipt: _receipt);
    await fillForm(tester);

    await tester.tap(find.byKey(const ValueKey('submit_payment')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Submit'));
    await tester.pumpAndSettle();

    expect(find.text('Payment receipt is not a valid or readable image.'), findsOneWidget);
    expect(find.textContaining('receipt:'), findsNothing);
  });
}
