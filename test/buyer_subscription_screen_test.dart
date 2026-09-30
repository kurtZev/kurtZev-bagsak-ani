import 'package:bagsak_ani/screens/profile/buyer_subscription_screen.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/buyer_subscription_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The buyer subscription page renders exactly what `/api/subscriptions/buyer/`
/// reports — plans, prices, benefits, status and dates all come from the server.
class _FakeApi extends Fake implements ApiService {
  Map<String, dynamic> state;
  final List<String> posts = [];

  _FakeApi(this.state);

  @override
  Future<dynamic> get(String endpoint, {Map<String, dynamic>? queryParams}) async => state;

  @override
  Future<dynamic> post(String endpoint, {dynamic body, Duration timeout = const Duration(seconds: 15)}) async {
    posts.add(endpoint);
    return state;
  }
}

Map<String, dynamic> _plan(int id, String name, String price,
        {int? days, bool free = false, String action = 'SUBSCRIBE', List<String> benefits = const [], String? badge}) =>
    {
      'id': id,
      'code': name.toLowerCase().replaceAll(' ', '-'),
      'name': name,
      'description': '',
      'price': price,
      'duration_days': days,
      'is_free': free,
      'benefits': benefits,
      'badge': badge,
      'action': action,
    };

Map<String, dynamic> buyerState({
  String status = 'NONE',
  bool active = false,
  String freeAction = 'CURRENT',
  String premiumAction = 'SUBSCRIBE',
  Map<String, dynamic>? pending,
  Map<String, dynamic>? latest,
  String? reason,
  String? expiresAt,
  bool account = true,
}) {
  final free = _plan(1, 'Buyer Free', '0.00',
      free: true, action: freeAction, benefits: ['Browse products', 'Track orders']);
  final premium = _plan(2, 'Buyer Premium', '49.00',
      days: 30, action: premiumAction, benefits: ['Premium buyer badge'], badge: 'Premium Buyer');
  return {
    'status': status,
    'is_active': active,
    'current_plan': active ? premium : free,
    'subscription': status == 'EXPIRED'
        ? {'plan': premium, 'status': 'EXPIRED', 'end_date': '2026-09-01T00:00:00Z'}
        : null,
    'expires_at': expiresAt,
    'badge': active ? 'Premium Buyer' : null,
    'pending_request': pending,
    'latest_request': latest ?? pending,
    'rejection_reason': reason,
    'plans': [free, premium],
    'payment_account': account
        ? {'provider': 'GCash', 'account_name': 'BagSakAni', 'account_number': '09171234567'}
        : null,
  };
}

Map<String, dynamic> _request(String status, {String? reason}) => {
      'id': 7,
      'plan_id': 2,
      'plan_name': 'Buyer Premium',
      'price': '49.00',
      'status': status,
      'payment_reference': '1234567890123',
      'has_receipt': true,
      'submitted_at': '2026-09-29T10:00:00Z',
      'rejection_reason': reason,
    };

void main() {
  Future<_FakeApi> pump(WidgetTester tester, Map<String, dynamic> state, {Size size = const Size(400, 2400)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final api = _FakeApi(state);
    final service = BuyerSubscriptionService.withApi(api);
    await tester.pumpWidget(MaterialApp(home: BuyerSubscriptionScreen(service: service)));
    await tester.pump(); // post-frame refresh
    await tester.pump(const Duration(seconds: 1));
    return api;
  }

  testWidgets('no subscription: plans, prices and benefits from the server', (tester) async {
    await pump(tester, buyerState());

    expect(find.text('BUYER FREE'), findsOneWidget);
    expect(find.text('Buyer Premium'), findsOneWidget);
    expect(find.text('₱49'), findsOneWidget);
    expect(find.text(' / month'), findsOneWidget);
    expect(find.text('Premium buyer badge'), findsOneWidget);
    expect(find.text('Subscribe'), findsOneWidget);
    expect(find.text('Current Plan'), findsOneWidget);
    expect(find.text('Pending Approval'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pending: Pending Approval shown, no Subscribe, cancel offered', (tester) async {
    await pump(tester, buyerState(status: 'PENDING', premiumAction: 'PENDING', pending: _request('PENDING')));

    expect(find.text('Pending Approval'), findsNWidgets(2)); // banner + plan card
    expect(find.text('PENDING APPROVAL'), findsOneWidget);
    expect(find.text('Payment under review'), findsOneWidget);
    expect(find.text('1234567890123'), findsOneWidget);
    expect(find.text('Subscribe'), findsNothing);
    expect(find.text('Cancel request'), findsOneWidget);
  });

  testWidgets('active: Active instead of Subscribe, with expiry and badge', (tester) async {
    await pump(
      tester,
      buyerState(
        status: 'ACTIVE',
        active: true,
        freeAction: 'UNAVAILABLE',
        premiumAction: 'CURRENT',
        expiresAt: '2026-10-29T10:00:00Z',
      ),
    );

    expect(find.text('Buyer Premium Active'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Subscribe'), findsNothing);
    expect(find.textContaining('Active until Oct 29, 2026'), findsWidgets);
    expect(find.text('Premium Buyer'), findsWidgets);
  });

  testWidgets('rejected: reason shown and a new request allowed', (tester) async {
    await pump(
      tester,
      buyerState(status: 'REJECTED', latest: _request('REJECTED', reason: 'Receipt unreadable'), reason: 'Receipt unreadable'),
    );

    expect(find.text('Request Not Approved'), findsOneWidget);
    expect(find.text('Reason: Receipt unreadable'), findsOneWidget);
    expect(find.text('Subscribe'), findsOneWidget);
  });

  testWidgets('expired: expired banner and plan can be renewed', (tester) async {
    await pump(tester, buyerState(status: 'EXPIRED'));

    expect(find.text('Subscription Expired'), findsOneWidget);
    expect(find.text('EXPIRED'), findsOneWidget);
    expect(find.textContaining('expired on'), findsOneWidget);
    expect(find.text('Subscribe'), findsOneWidget);
  });

  testWidgets('cancelled state is shown', (tester) async {
    await pump(tester, buyerState(status: 'CANCELLED'));
    expect(find.text('Subscription Cancelled'), findsOneWidget);
  });

  testWidgets('client never trusts is_active without an expiry', (tester) async {
    final state = buyerState(status: 'ACTIVE', active: true, premiumAction: 'CURRENT');
    final parsed = BuyerSubscriptionState.fromJson(state);
    expect(parsed.isActive, isFalse);
    expect(parsed.badge, isNull);
  });

  testWidgets('subscribe opens GCash payment details from the backend', (tester) async {
    await pump(tester, buyerState());

    await tester.tap(find.text('Subscribe'));
    await tester.pumpAndSettle();

    expect(find.text('Pay for plan'), findsOneWidget);
    expect(find.text('09171234567'), findsOneWidget);
    expect(find.text('BagSakAni'), findsOneWidget);
    expect(find.text('Tap to upload receipt'), findsOneWidget);
    // Submitting needs a receipt first.
    final submit = tester.widget<ElevatedButton>(
      find.ancestor(of: find.text('Submit subscription request'), matching: find.byType(ElevatedButton)),
    );
    expect(submit.onPressed, isNull);
  });

  testWidgets('no payment account configured: subscribe does not open payment', (tester) async {
    await pump(tester, buyerState(account: false));

    expect(find.textContaining('not being accepted right now'), findsOneWidget);
    await tester.tap(find.text('Subscribe'));
    await tester.pump();
    expect(find.text('Pay for plan'), findsNothing);
  });

  testWidgets('cancel pending request asks for confirmation first', (tester) async {
    final api = await pump(
      tester,
      buyerState(status: 'PENDING', premiumAction: 'PENDING', pending: _request('PENDING')),
    );

    await tester.tap(find.text('Cancel request'));
    await tester.pumpAndSettle();
    expect(find.text('Cancel request?'), findsOneWidget);
    await tester.tap(find.text('Keep request'));
    await tester.pumpAndSettle();
    expect(api.posts, isEmpty);

    api.state = buyerState(status: 'CANCELLED');
    await tester.tap(find.text('Cancel request'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Cancel request'));
    await tester.pumpAndSettle();
    expect(api.posts, ['/api/subscriptions/buyer/cancel-request/']);
    expect(find.text('Subscription Cancelled'), findsOneWidget);
  });

  testWidgets('narrow phone width does not overflow', (tester) async {
    await pump(
      tester,
      buyerState(status: 'PENDING', premiumAction: 'PENDING', pending: _request('PENDING')),
      size: const Size(320, 2400),
    );
    expect(tester.takeException(), isNull);
  });
}
