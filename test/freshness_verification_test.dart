import 'package:bagsak_ani/models/freshness_check_result.dart';
import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/widgets/freshness_badge.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/subscription_service.dart';
import 'package:bagsak_ani/utils/freshness_errors.dart';
import 'package:bagsak_ani/widgets/freshness_check_panel.dart';
import 'package:bagsak_ani/theme/app_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'subscription_service_test.dart'
    show FakeSubscriptionApi, activeState, backendState;

Map<String, dynamic> _productJson({
  String status = 'FRESH',
  bool verified = true,
  DateTime? expires,
}) =>
    {
      'id': 7,
      'name': 'Native Tomatoes',
      'price': '55.00',
      'quantity': '10.00',
      'freshness_status': status,
      'ai_verified': verified,
      'ai_verification_active': verified,
      'freshness_score': 92,
      'ai_confidence': 0.94,
      'ai_verification_expires_at': expires?.toUtc().toIso8601String(),
    };

Future<void> _pumpBadge(WidgetTester tester, Product product) {
  return tester.pumpWidget(
    MaterialApp(home: Scaffold(body: Center(child: FreshnessBadge.forProduct(product)))),
  );
}

/// A product whose latest confident scan the backend reported as [percentage]%.
Map<String, dynamic> _scannedJson({
  int percentage = 75,
  String label = 'Fresh',
  String level = 'fresh',
  bool verified = false,
  DateTime? scanExpires,
}) {
  final now = DateTime.now();
  return {
    ..._productJson(status: verified ? 'FRESH' : 'REVIEW', verified: verified, expires: now.add(const Duration(hours: 20))),
    'freshness_score': percentage,
    'freshness_scanned': true,
    'freshness_percentage': percentage,
    'freshness_label': label,
    'freshness_level': level,
    'freshness_scanned_at': now.subtract(const Duration(hours: 4)).toUtc().toIso8601String(),
    'freshness_scan_expires_at': (scanExpires ?? now.add(const Duration(hours: 20))).toUtc().toIso8601String(),
  };
}

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  final future = DateTime.now().add(const Duration(hours: 5));
  final past = DateTime.now().subtract(const Duration(seconds: 1));

  group('Product.hasActiveFreshVerification', () {
    test('true only when verified, FRESH and not yet expired', () {
      final product = Product.fromJson(_productJson(expires: future));
      expect(product.hasActiveFreshVerification, isTrue);
      expect(product.freshnessScore, 92);
      expect(product.aiConfidence, 0.94);
    });

    test('false once the expiry instant has passed', () {
      expect(Product.fromJson(_productJson(expires: past)).hasActiveFreshVerification, isFalse);
    });

    test('FRESH status alone is not enough', () {
      expect(Product.fromJson(_productJson(verified: false, expires: future)).hasActiveFreshVerification, isFalse);
      expect(Product.fromJson(_productJson(expires: null)).hasActiveFreshVerification, isFalse);
    });

    test('never active for non-FRESH statuses', () {
      for (final status in ['PENDING', 'REVIEW', 'NOT_FRESH', 'INVALID_IMAGE', 'EXPIRED']) {
        expect(
          Product.fromJson(_productJson(status: status, expires: future)).hasActiveFreshVerification,
          isFalse,
          reason: status,
        );
      }
    });

    test('products from older API responses default to unverified', () {
      final product = Product.fromJson({'id': 1, 'name': 'Okra', 'price': '30'});
      expect(product.freshnessStatus, 'PENDING');
      expect(product.hasActiveFreshVerification, isFalse);
    });

    test('verification values are never sent back to the server', () {
      final json = Product.fromJson(_productJson(expires: future)).toJson();
      for (final key in [
        'freshness_status',
        'ai_verified',
        'ai_verification_active',
        'freshness_score',
        'ai_confidence',
        'ai_verified_at',
        'ai_verification_expires_at',
      ]) {
        expect(json.containsKey(key), isFalse, reason: key);
      }
    });
  });

  group('Product freshness percentage', () {
    test('reads the backend percentage and label as given', () {
      final product = Product.fromJson(_scannedJson(percentage: 75, label: 'Fresh'));
      expect(product.hasFreshnessBadge, isTrue);
      expect(product.freshnessPercentage, 75);
      expect(product.freshnessLabel, 'Fresh');
      expect(product.freshnessLevel, 'fresh');
      expect(product.freshnessScannedAt, isNotNull);
    });

    test('an unscanned or older product has no badge, never 0%', () {
      for (final json in [
        {'id': 1, 'name': 'Okra', 'price': '30'},
        {..._productJson(status: 'REVIEW', verified: false, expires: future), 'freshness_scanned': false,
          'freshness_percentage': null, 'freshness_label': null},
      ]) {
        final product = Product.fromJson(json);
        expect(product.hasFreshnessBadge, isFalse);
        expect(product.freshnessPercentage, isNull);
        expect(product.freshnessLabel, isNull);
      }
    });

    test('a scan past its window stops showing without a refresh', () {
      expect(Product.fromJson(_scannedJson(scanExpires: past)).hasFreshnessBadge, isFalse);
    });

    test('freshness values are never sent back to the server', () {
      final json = Product.fromJson(_scannedJson()).toJson();
      for (final key in ['freshness_scanned', 'freshness_percentage', 'freshness_label', 'freshness_scanned_at']) {
        expect(json.containsKey(key), isFalse, reason: key);
      }
    });
  });

  group('FreshnessBadge', () {
    testWidgets('shows the scan percentage and label', (tester) async {
      await _pumpBadge(tester, Product.fromJson(_scannedJson(percentage: 75, label: 'Fresh')));
      expect(find.text('75%'), findsOneWidget);
      expect(find.text('Fresh'), findsOneWidget);
      expect(find.byIcon(Icons.document_scanner_outlined), findsOneWidget);
    });

    testWidgets('a verified scan shows the verified check', (tester) async {
      await _pumpBadge(tester, Product.fromJson(
          _scannedJson(percentage: 91, label: 'Very Fresh', level: 'very_fresh', verified: true)));
      expect(find.text('91%'), findsOneWidget);
      expect(find.text('Very Fresh'), findsOneWidget);
      expect(find.byIcon(Icons.verified), findsOneWidget);
    });

    testWidgets('renders nothing for an unscanned product', (tester) async {
      await _pumpBadge(tester, Product.fromJson(_productJson(status: 'PENDING', verified: false)));
      expect(find.textContaining('%'), findsNothing);
      expect(find.text('Not Fresh'), findsNothing);
    });

    testWidgets('hidden after the scan window', (tester) async {
      await _pumpBadge(tester, Product.fromJson(_scannedJson(scanExpires: past)));
      expect(find.text('75%'), findsNothing);
    });

    testWidgets('animated badge settles on the same text', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Center(
        child: FreshnessBadge(percentage: 65, label: 'Moderately Fresh', level: 'moderately_fresh', animate: true),
      ))));
      await tester.pumpAndSettle();
      expect(find.text('65%'), findsOneWidget);
      expect(find.text('Moderately Fresh'), findsOneWidget);
    });

    test('every level stays readable in light and dark mode', () {
      for (final palette in [AppPalette.light, AppPalette.dark]) {
        AppColors.usePalette(palette);
        for (final level in ['very_fresh', 'fresh', 'moderately_fresh', 'less_fresh', 'not_fresh']) {
          final tone = freshnessTone(level);
          expect(_contrast(tone.background, tone.foreground), greaterThanOrEqualTo(4.5),
              reason: '$level in ${palette.brightness}');
        }
      }
      AppColors.usePalette(AppPalette.light);
    });
  });

  group('FreshnessAssessmentCard', () {
    testWidgets('shows the percentage, plain sentence and scan time', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: FreshnessAssessmentCard(
        product: Product.fromJson(_scannedJson(percentage: 75, label: 'Fresh')),
      ))));
      expect(find.text('Freshness Assessment'), findsOneWidget);
      expect(find.text('75%'), findsOneWidget);
      expect(find.textContaining('assessed as Fresh'), findsOneWidget);
      expect(find.textContaining('Scanned on: '), findsOneWidget);
      expect(find.textContaining('guarantee'), findsOneWidget);
      // No AI internals for buyers.
      expect(find.textContaining('Confidence'), findsNothing);
    });

    testWidgets('renders nothing without a scan', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: FreshnessAssessmentCard(
        product: Product.fromJson({'id': 1, 'name': 'Okra', 'price': '30'}),
      ))));
      expect(find.text('Freshness Assessment'), findsNothing);
    });
  });

  group('FreshnessResultView', () {
    Future<void> pump(WidgetTester tester, Widget child) =>
        tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));

    testWidgets('verified result', (tester) async {
      final result = FreshnessCheckResult.fromJson({
        'success': true,
        'freshness_status': 'FRESH',
        'ai_verified': true,
        'ai_verification_active': true,
        'freshness_score': 92,
        'ai_confidence': 0.94,
        'ai_verification_expires_at': future.toUtc().toIso8601String(),
        'message': 'Product passed the AI visual freshness assessment.',
      });
      await pump(
        tester,
        FreshnessResultView(
          status: result.freshnessStatus,
          verifiedNow: result.isVerifiedNow,
          score: result.freshnessScore,
          confidence: result.aiConfidence,
          expiresAt: result.aiVerificationExpiresAt,
          justChecked: true,
        ),
      );
      expect(find.text('Fresh & Verified'), findsOneWidget);
      expect(find.text('Freshness Score: 92%'), findsOneWidget);
      expect(find.text('Confidence: 94%'), findsOneWidget);
      expect(find.text('Verified for 24 hours'), findsOneWidget);
    });

    testWidgets('review, not fresh and invalid image messages', (tester) async {
      await pump(tester, const FreshnessResultView(status: 'REVIEW', verifiedNow: false));
      expect(find.text('Unable to Verify'), findsOneWidget);
      expect(find.text('Please provide a clearer product photo.'), findsOneWidget);

      await pump(tester, const FreshnessResultView(status: 'NOT_FRESH', verifiedNow: false));
      expect(find.text('Freshness Assessment'), findsOneWidget);
      expect(find.text('Visible signs of reduced freshness were detected.'), findsOneWidget);

      await pump(tester, const FreshnessResultView(status: 'INVALID_IMAGE', verifiedNow: false));
      expect(find.text('Image Not Suitable'), findsOneWidget);
      expect(find.text('Please take a clearer photo showing the product.'), findsOneWidget);
    });

    testWidgets('FRESH status past expiry reads as expired, not verified', (tester) async {
      await pump(tester, const FreshnessResultView(status: 'FRESH', verifiedNow: false));
      expect(find.text('Fresh & Verified'), findsNothing);
      expect(find.text('Verification Expired'), findsOneWidget);
    });

    testWidgets('moderately fresh result names the product and is not verified', (tester) async {
      await pump(
        tester,
        const FreshnessResultView(
          status: 'REVIEW',
          verifiedNow: false,
          score: 78,
          confidence: 0.9,
          result: 'moderately_fresh',
          detectedProduct: 'Mango',
        ),
      );
      expect(find.text('Moderately Fresh'), findsOneWidget);
      expect(find.text('Detected product: Mango'), findsOneWidget);
      expect(find.text('Confidence: 90%'), findsOneWidget);
      expect(find.textContaining('Fresh & Verified'), findsOneWidget); // only in the "not enough for" note
      expect(find.text('Fresh & Verified'), findsNothing);
    });
  });

  group('FreshnessScanIssue', () {
    ApiException apiError(int code, Map<String, dynamic> body) =>
        ApiException(body['message']?.toString() ?? body['detail']?.toString() ?? '', statusCode: code, data: body);

    test('each failure reads differently', () {
      final undetected = FreshnessScanIssue.fromError(apiError(422, {
        'error_code': 'PRODUCT_UNDETECTED',
        'message': 'Product undetected. Please upload a clear photo of the product.',
      }));
      expect(undetected.title, 'Product undetected');
      expect(undetected.message, 'Please upload a clear photo of the product.');
      expect(undetected.suggestNewPhoto, isTrue);

      final invalid = FreshnessScanIssue.fromError(apiError(400, {
        'error_code': 'INVALID_IMAGE_FILE',
        'message': 'The photo is corrupted or unreadable. Please choose a valid photo.',
      }));
      expect(invalid.title, 'Invalid image');
      expect(invalid.suggestNewPhoto, isTrue);

      final offline = FreshnessScanIssue.fromError(NetworkException('Cannot connect to BagsakAni.'));
      expect(offline.message, 'Unable to connect to the freshness scanner. Check your internet connection.');

      final crash = FreshnessScanIssue.fromError(apiError(500, {'detail': 'Traceback ...'}));
      expect(crash.message, 'The freshness scanner could not process the image. Please try again.');

      final auth = FreshnessScanIssue.fromError(apiError(503, {
        'error_code': 'AI_AUTH_ERROR',
        'message': 'The freshness scanner could not process the image. Please try again.',
        'details': 'The AI service rejected the server credentials.',
      }));
      expect(auth.details, 'The AI service rejected the server credentials.');
      expect(auth.suggestNewPhoto, isFalse);

      final limit = FreshnessScanIssue.fromError(apiError(403, {
        'error_code': 'AI_SCAN_LIMIT_REACHED',
        'message': 'raw',
      }));
      expect(limit.message, contains('0 remaining'));
    });
  });

  group('FreshnessCheckPanel plan lock', () {
    Future<void> pumpPanel(WidgetTester tester, SubscriptionService subscription) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: FreshnessCheckPanel(
                product: Product.fromJson(_productJson(status: 'PENDING', verified: false)),
                hasSavedCoverPhoto: true,
                subscription: subscription,
              ),
            ),
          ),
        ),
      );
    }

    for (final entry in {
      'free (trial over)': backendState(trialStatus: 'EXPIRED'),
      'pending premium': backendState(status: 'PENDING', plan: 'premium', pendingPlan: 'premium'),
      'rejected premium': backendState(status: 'REJECTED', plan: 'premium'),
    }.entries) {
      testWidgets('${entry.key} analyzes on the Free allowance', (tester) async {
        final subscription = SubscriptionService.withApi(FakeSubscriptionApi())
          ..applyBackendState(entry.value);
        await pumpPanel(tester, subscription);

        expect(find.text('Analyze Freshness'), findsOneWidget);
        expect(find.text('AI Freshness: 5 / 5 scans remaining'), findsOneWidget);
      });
    }

    testWidgets('active Pro can analyze and sees the remaining scans', (tester) async {
      final subscription = SubscriptionService.withApi(FakeSubscriptionApi())
        ..applyBackendState(activeState('pro'));
      await pumpPanel(tester, subscription);

      expect(find.text('Analyze Freshness'), findsOneWidget);
      expect(find.text('AI Freshness: 30 / 30 scans remaining'), findsOneWidget);
    });

    testWidgets('a plan with no scans left cannot analyze', (tester) async {
      final subscription = SubscriptionService.withApi(FakeSubscriptionApi())
        ..applyBackendState(backendState(
          status: 'TRIAL',
          plan: 'trial',
          effectivePlan: 'trial',
          trialStatus: 'ACTIVE',
          aiScansUsed: 30,
        ));
      await pumpPanel(tester, subscription);

      expect(find.text('AI Freshness: 0 / 30 scans remaining'), findsOneWidget);
      final button = tester.widget<OutlinedButton>(find.byType(OutlinedButton));
      expect(button.onPressed, isNull);
    });

    testWidgets('approval raises the allowance live', (tester) async {
      final subscription = SubscriptionService.withApi(FakeSubscriptionApi())
        ..applyBackendState(backendState(status: 'PENDING', plan: 'premium', pendingPlan: 'premium'));
      await pumpPanel(tester, subscription);
      expect(find.text('AI Freshness: 5 / 5 scans remaining'), findsOneWidget);

      subscription.applyBackendState(activeState('premium'));
      await tester.pump();

      expect(find.text('Analyze Freshness'), findsOneWidget);
      expect(find.text('AI Freshness: 150 / 150 scans remaining'), findsOneWidget);
    });  });
}
