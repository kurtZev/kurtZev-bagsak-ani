import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bagsak_ani/screens/seller/seller_add_product_screen.dart';
import 'package:bagsak_ani/services/subscription_service.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'subscription_service_test.dart' show activeState, backendState;

/// Real (1x1 PNG) photos from the "camera" and "gallery". The test proves these
/// exact bytes are what reach the backend.
final List<int> kCameraBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==');
final List<int> kGalleryBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=');

/// Stands in for the device camera / gallery. `null` = the seller cancelled.
class FakeImagePicker extends ImagePickerPlatform {
  XFile? nextCameraResult;
  List<XFile> nextGalleryResult = const [];

  @override
  Future<XFile?> getImageFromSource({required ImageSource source, ImagePickerOptions options = const ImagePickerOptions()}) async =>
      source == ImageSource.camera ? nextCameraResult : null;

  @override
  Future<List<XFile>> getMultiImageWithOptions({MultiImagePickerOptions options = const MultiImagePickerOptions()}) async =>
      nextGalleryResult;
}

/// A tiny fake BagSakAni backend.
class FakeBackend {
  Map<String, dynamic> subscription = backendState();
  final List<http.Request> scanRequests = [];
  final List<http.Request> createRequests = [];

  /// Status code and body for the next freshness scan.
  (int, Map<String, dynamic>) scanResponse = (200, scanJson());

  /// When set, the scan never answers until completed (to observe loading).
  Completer<void>? holdScan;

  /// When set, the scan request fails at the transport level (no connection).
  Object? scanThrows;

  late final MockClient client = MockClient((request) async {
    final path = request.url.path;
    if (path == '/api/categories/') {
      return _json(200, [
        {'id': 1, 'name': 'Vegetables'},
      ]);
    }
    if (path == '/api/subscriptions/current/') return _json(200, subscription);
    if (path == '/api/products/freshness-scan/') {
      scanRequests.add(request);
      if (holdScan != null) await holdScan!.future;
      if (scanThrows != null) throw scanThrows!;
      return _json(scanResponse.$1, scanResponse.$2);
    }
    if (path == '/api/products/' && request.method == 'POST') {
      createRequests.add(request);
      return _json(201, {
        'id': 99,
        'name': 'Native Tomatoes',
        'price': '55.00',
        'quantity': '10.00',
        'freshness_status': 'FRESH',
        'ai_verified': true,
        'ai_verification_active': true,
        'ai_verification_expires_at': DateTime.now().add(const Duration(hours: 23)).toUtc().toIso8601String(),
      });
    }
    if (path == '/api/products/mine/') return _json(200, []);
    return _json(404, {'detail': 'Not found.'});
  });

  static http.Response _json(int code, Object body) =>
      http.Response(jsonEncode(body), code, headers: {'content-type': 'application/json'});
}

Map<String, dynamic> scanJson({
  String status = 'FRESH',
  int? score = 94,
  double? confidence = 0.93,
  String? token = 'signed-scan-token-abc',
  bool success = true,
}) =>
    {
      'success': success,
      'freshness_status': status,
      'ai_verified': false,
      'ai_verification_active': false,
      'freshness_score': score,
      'ai_confidence': confidence,
      'detected_product': 'tomato',
      'visible_indicators': ['Uniform red color', 'Firm, unwrinkled skin'],
      'image_quality': 'GOOD',
      'message': 'Product passed the AI visual freshness assessment.',
      'scan_token': status == 'FRESH' ? token : null,
    };

final Finder scanButton = find.byKey(const Key('scanFreshnessButton'));

void main() {
  late FakeImagePicker picker;
  late FakeBackend backend;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    picker = FakeImagePicker();
    ImagePickerPlatform.instance = picker;
    backend = FakeBackend();
    subscriptionService.applyBackendState(activeState('premium'));
    backend.subscription = activeState('premium');
  });

  /// Runs [body] with every HTTP call from the app answered by [backend].
  Future<void> withBackend(WidgetTester tester, Future<void> Function() body) =>
      http.runWithClient(body, () => backend.client);

  Future<void> openAddProduct(WidgetTester tester, {Size size = const Size(390, 844)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // Start from a fresh navigator every time (the size loop reopens the screen).
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) =>
          AppToastHost(child: child ?? const SizedBox.shrink()),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SellerAddProductScreen()),
              ),
              child: const Text('open add product'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open add product'));
    await tester.pumpAndSettle();
  }

  Future<void> expectScanButtonVisible(WidgetTester tester) async {
    expect(scanButton, findsOneWidget);
    await tester.ensureVisible(scanButton);
    await tester.pumpAndSettle();
    expect(tester.getRect(scanButton).width, greaterThan(100));
    final hasPhoto = find.byKey(const Key('emptyPhotoUploadBox')).evaluate().isEmpty;
    expect(find.descendant(of: scanButton, matching: find.text(hasPhoto ? 'Start Freshness Scan' : 'Scan Freshness')),
        findsOneWidget);
  }

  /// Opens the existing photo source sheet: the empty upload box before any
  /// photo, the add-photo tile once photos exist.
  Future<void> openPhotoSheet(WidgetTester tester) async {
    final emptyBox = find.byKey(const Key('emptyPhotoUploadBox'));
    final target = emptyBox.evaluate().isNotEmpty ? emptyBox : find.byIcon(Icons.add_a_photo_outlined).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> takePhoto(WidgetTester tester, List<int>? bytes) async {
    picker.nextCameraResult = bytes == null ? null : XFile.fromData(Uint8List.fromList(bytes), name: 'camera.jpg');
    await openPhotoSheet(tester);
    await tester.tap(find.text('Take Photo with Camera'));
    await tester.pumpAndSettle();
  }

  Future<void> chooseFromGallery(WidgetTester tester, List<int>? bytes) async {
    picker.nextGalleryResult =
        bytes == null ? const [] : [XFile.fromData(Uint8List.fromList(bytes), name: 'gallery.jpg')];
    await openPhotoSheet(tester);
    await tester.tap(find.text('Choose from Photo Gallery'));
    await tester.pumpAndSettle();
  }

  Future<void> tapScan(WidgetTester tester) async {
    await tester.ensureVisible(scanButton);
    await tester.tap(scanButton);
    await tester.pumpAndSettle();
  }

  group('Scan Product Freshness button visibility', () {
    testWidgets('visible immediately when Add Product opens', (tester) => withBackend(tester, () async {
          await openAddProduct(tester);
          await expectScanButtonVisible(tester);
        }));

    testWidgets('stays visible after cancelling the camera, and no photo is invented',
        (tester) => withBackend(tester, () async {
              await openAddProduct(tester);
              await takePhoto(tester, null);
              await expectScanButtonVisible(tester);
              // Still the empty upload box: nothing was substituted.
              expect(find.byKey(const Key('emptyPhotoUploadBox')), findsOneWidget);
              expect(find.byType(Image), findsNothing);
            }));

    testWidgets('stays visible after cancelling the gallery', (tester) => withBackend(tester, () async {
          await openAddProduct(tester);
          await chooseFromGallery(tester, null);
          await expectScanButtonVisible(tester);
          expect(find.byKey(const Key('emptyPhotoUploadBox')), findsOneWidget);
        }));

    testWidgets('stays visible after taking a photo and after choosing one',
        (tester) => withBackend(tester, () async {
              await openAddProduct(tester);
              await takePhoto(tester, kCameraBytes);
              await expectScanButtonVisible(tester);
              await chooseFromGallery(tester, kGalleryBytes);
              await expectScanButtonVisible(tester);
            }));

    testWidgets('visible and not overflowing on mobile, tablet and desktop',
        (tester) => withBackend(tester, () async {
              for (final size in const [Size(320, 640), Size(768, 1024), Size(1440, 900)]) {
                await openAddProduct(tester, size: size);
                await takePhoto(tester, kCameraBytes);
                await expectScanButtonVisible(tester);
                expect(tester.takeException(), isNull, reason: 'overflow at $size');
              }
            }));
  });

  group('Scanning', () {
    testWidgets('idle: Scan Freshness opens the camera/gallery; cancelling changes nothing',
        (tester) => withBackend(tester, () async {
              await openAddProduct(tester);
              expect(find.descendant(of: scanButton, matching: find.text('Scan Freshness')), findsOneWidget);

              // Cancel the camera: no error, no scan, no invented photo.
              picker.nextCameraResult = null;
              await tapScan(tester);
              expect(find.text('Take Photo with Camera'), findsOneWidget);
              await tester.tap(find.text('Take Photo with Camera'));
              await tester.pumpAndSettle();
              expect(backend.scanRequests, isEmpty);
              expect(find.byKey(const Key('emptyPhotoUploadBox')), findsOneWidget);
              expect(find.byKey(const Key('freshnessIssue')), findsNothing);
              await expectScanButtonVisible(tester);

              // Take a photo: it is shown, and nothing is scanned until the seller starts it.
              picker.nextCameraResult = XFile.fromData(Uint8List.fromList(kCameraBytes), name: 'camera.jpg');
              await tapScan(tester);
              await tester.tap(find.text('Take Photo with Camera'));
              await tester.pumpAndSettle();
              expect(find.byKey(const Key('freshnessSelectedPhoto')), findsOneWidget);
              expect(find.descendant(of: scanButton, matching: find.text('Start Freshness Scan')), findsOneWidget);
              expect(backend.scanRequests, isEmpty);

              await tapScan(tester);
              expect(backend.scanRequests, hasLength(1));
              expect(find.text('Status: Fresh'), findsOneWidget);
            }));

    testWidgets('rapid repeated taps send one scan request', (tester) => withBackend(tester, () async {
          await openAddProduct(tester);
          await takePhoto(tester, kCameraBytes);
          backend.holdScan = Completer<void>();
          await tester.ensureVisible(scanButton);
          await tester.pumpAndSettle();
          for (var i = 0; i < 5; i++) {
            await tester.tap(scanButton, warnIfMissed: false);
          }
          await tester.pump();
          for (var i = 0; i < 5; i++) {
            await tester.tap(scanButton, warnIfMissed: false);
            await tester.pump(const Duration(milliseconds: 20));
          }
          backend.holdScan!.complete();
          await tester.pumpAndSettle();
          expect(backend.scanRequests, hasLength(1));
          expect(find.text('Status: Fresh'), findsOneWidget);
        }));

    testWidgets('Premium: shows loading, sends the real photo, shows the result, can scan again',
        (tester) => withBackend(tester, () async {
              await openAddProduct(tester);
              await takePhoto(tester, kCameraBytes);

              backend.holdScan = Completer<void>();
              await tester.ensureVisible(scanButton);
              await tester.tap(scanButton);
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 50));
              // Scanning animation over the photo, with stepped status text.
              expect(find.byKey(const Key('freshnessScanAnimation')), findsOneWidget);
              expect(find.text('Scanning product...'), findsOneWidget);
              expect(tester.widget<ElevatedButton>(scanButton).onPressed, isNull);
              await tester.pump(const Duration(seconds: 3));
              await tester.pump(const Duration(milliseconds: 300));
              expect(find.text('Analyzing freshness...'), findsOneWidget);
              await tester.pump(const Duration(seconds: 3));
              await tester.pump(const Duration(milliseconds: 300));
              expect(find.text('Checking product condition...'), findsOneWidget);
              expect(find.text('Freshness Result'), findsNothing);

              backend.holdScan!.complete();
              await tester.pump();
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 300));
              // Only once the real result is in.
              expect(find.text('Assessment complete'), findsOneWidget);
              await tester.pumpAndSettle();
              expect(find.byKey(const Key('freshnessScanAnimation')), findsNothing);

              expect(backend.scanRequests, hasLength(1));
              final body = latin1.decode(backend.scanRequests.single.bodyBytes);
              expect(body, contains('name="image"'));
              expect(body, contains(latin1.decode(kCameraBytes)), reason: 'the picked photo bytes are uploaded');
              expect(backend.scanRequests.single.headers['content-type'], startsWith('multipart/form-data'));

              expect(find.text('Freshness Result'), findsOneWidget);
              expect(find.text('Status: Fresh'), findsOneWidget);
              expect(find.text('Confidence: 93%'), findsOneWidget);
              expect(find.textContaining('Analysis: The product appears fresh'), findsOneWidget);
              expect(find.textContaining('not a food-safety guarantee'), findsOneWidget);

              // Still there, still usable, and the seller can keep editing.
              await expectScanButtonVisible(tester);
              await tester.enterText(find.byType(TextField).first, 'Native Tomatoes');
              await tapScan(tester);
              expect(backend.scanRequests, hasLength(2));
            }));

    testWidgets('uncertain result tells the seller to inspect manually', (tester) => withBackend(tester, () async {
          backend.scanResponse = (200, scanJson(status: 'REVIEW', score: 71, confidence: 0.62));
          await openAddProduct(tester);
          await takePhoto(tester, kCameraBytes);
          await tapScan(tester);

          expect(find.text('Status: Unable to Verify'), findsOneWidget);
          expect(find.textContaining('Unable to confidently determine freshness. Please inspect the product manually'),
              findsOneWidget);
          expect(find.textContaining('Fresh & Verified'), findsNothing);
        }));

    testWidgets('invalid image and backend validation errors are shown without crashing',
        (tester) => withBackend(tester, () async {
              backend.scanResponse = (200, scanJson(status: 'INVALID_IMAGE', score: null, confidence: null, success: false));
              await openAddProduct(tester);
              await takePhoto(tester, kCameraBytes);
              await tapScan(tester);
              expect(find.text('Status: Image Not Suitable'), findsOneWidget);

              backend.scanResponse = (400, {
                'success': false,
                'error_code': 'INVALID_IMAGE_FILE',
                'message': 'The product photo is corrupted or unreadable. Please upload another photo.',
              });
              await tapScan(tester);
              expect(find.text('The product photo is corrupted or unreadable. Please upload another photo.'),
                  findsOneWidget);
              await expectScanButtonVisible(tester);
            }));

    testWidgets('AI outage is shown gracefully', (tester) => withBackend(tester, () async {
          backend.scanResponse = (503, {
            'success': false,
            'error_code': 'AI_UNAVAILABLE',
            'message': 'The freshness assessment is temporarily unavailable. Please try again later.',
          });
          await openAddProduct(tester);
          await takePhoto(tester, kCameraBytes);
          await tapScan(tester);

          expect(find.text('Unable to analyze the product'), findsOneWidget);
          expect(find.text('The freshness assessment is temporarily unavailable. Please try again later.'),
              findsOneWidget);
          expect(find.text('Freshness Result'), findsNothing);
          await expectScanButtonVisible(tester);

          // Try Again re-runs the same scan; this time the AI answers.
          backend.scanResponse = (200, scanJson());
          final retry = find.byKey(const Key('freshnessRetryButton'));
          expect(find.descendant(of: retry, matching: find.text('Try Again')), findsOneWidget);
          await tester.ensureVisible(retry);
          await tester.tap(retry);
          await tester.pumpAndSettle();
          expect(backend.scanRequests, hasLength(2));
          expect(find.text('Status: Fresh'), findsOneWidget);
          expect(find.text('Unable to analyze the product'), findsNothing);
        }));

    testWidgets('a malformed result is an error, and the previous result does not stay on screen',
        (tester) => withBackend(tester, () async {
              await openAddProduct(tester);
              await takePhoto(tester, kCameraBytes);
              await tapScan(tester);
              expect(find.text('Status: Fresh'), findsOneWidget);

              // HTTP 200, but the fields have the wrong types.
              backend.scanResponse = (200, {
                'success': 'yes',
                'ai_verified': 'no',
                'freshness_status': ['FRESH'],
                'product_detected': 1,
              });
              await tapScan(tester);

              expect(tester.takeException(), isNull);
              expect(find.text('Unable to analyze the product'), findsOneWidget);
              expect(find.text('Freshness Result'), findsNothing);
              expect(find.text('Status: Fresh'), findsNothing);
              await expectScanButtonVisible(tester);
            }));

    testWidgets('product undetected: no result, and a new photo replaces the rejected cover',
        (tester) => withBackend(tester, () async {
              backend.scanResponse = (422, {
                'success': false,
                'error_code': 'PRODUCT_UNDETECTED',
                'message': 'Product undetected. Please upload a clear photo of the product.',
                'product_detected': false,
                'product_name': null,
                'freshness_result': 'uncertain',
                'freshness_score': null,
                'confidence': null,
                'visible_indicators': [],
              });
              await openAddProduct(tester);
              await takePhoto(tester, kCameraBytes);
              await tapScan(tester);

              expect(find.text('Product undetected'), findsOneWidget);
              expect(find.text('Please upload a clear photo of the product.'), findsOneWidget);
              expect(
                  find.descendant(
                      of: find.byKey(const Key('freshnessNewPhotoButton')), matching: find.text('Try Again')),
                  findsOneWidget);
              expect(find.text('Freshness Result'), findsNothing);
              expect(find.textContaining('Confidence'), findsNothing);
              expect(find.textContaining('Freshness Score'), findsNothing);

              // Cancelling the camera changes nothing and invents no photo.
              final newPhoto = find.byKey(const Key('freshnessNewPhotoButton'));
              picker.nextCameraResult = null;
              await tester.ensureVisible(newPhoto);
              await tester.tap(newPhoto);
              await tester.pumpAndSettle();
              await tester.tap(find.text('Take Photo with Camera').last);
              await tester.pumpAndSettle();
              expect(find.text('Product undetected'), findsOneWidget);

              // A new photo replaces the rejected cover, and that is what is scanned next.
              picker.nextCameraResult = XFile.fromData(Uint8List.fromList(kGalleryBytes), name: 'retake.jpg');
              await tester.ensureVisible(newPhoto);
              await tester.tap(newPhoto);
              await tester.pumpAndSettle();
              await tester.tap(find.text('Take Photo with Camera').last);
              await tester.pumpAndSettle();
              expect(find.text('Product undetected'), findsNothing);

              backend.scanResponse = (200, scanJson());
              await tapScan(tester);
              expect(backend.scanRequests, hasLength(2));
              final body = latin1.decode(backend.scanRequests.last.bodyBytes);
              expect(body, contains(latin1.decode(kGalleryBytes)));
              expect(body, isNot(contains(latin1.decode(kCameraBytes))));
              expect(find.text('Status: Fresh'), findsOneWidget);
            }));

    testWidgets('shows the detected product, AI assessment and estimate from the backend',
        (tester) => withBackend(tester, () async {
              backend.scanResponse = (200, {
                ...scanJson(status: 'REVIEW', score: 78, confidence: 0.9),
                'product_detected': true,
                'product_name': 'Mango',
                'freshness_result': 'moderately_fresh',
                'confidence': 90,
                'estimated_harvest_age': '3-5 days',
                'assessment': 'Ripe mangoes with a few dark speckles.',
                'visible_indicators': ['Yellow skin', 'Minor speckles'],
              });
              await openAddProduct(tester);
              await takePhoto(tester, kCameraBytes);
              await tapScan(tester);

              expect(find.text('Status: Moderately Fresh'), findsOneWidget);
              expect(find.text('Detected product: Mango'), findsOneWidget);
              expect(find.text('Freshness Score: 78%'), findsOneWidget);
              expect(find.text('Confidence: 90%'), findsOneWidget);
              expect(find.text('Estimated harvest age (AI estimate): 3-5 days'), findsOneWidget);
              expect(find.text('Analysis: Ripe mangoes with a few dark speckles.'), findsOneWidget);
              expect(find.text('• Minor speckles'), findsOneWidget);
              expect(find.textContaining('not a laboratory test'), findsOneWidget);
            }));

    testWidgets('a confident scan pops in the backend percentage badge', (tester) => withBackend(tester, () async {
              backend.scanResponse = (200, {
                ...scanJson(status: 'REVIEW', score: 75, confidence: 0.9),
                'product_detected': true,
                'freshness_result': 'moderately_fresh',
                'freshness_percentage': 75,
                'freshness_label': 'Fresh',
                'freshness_level': 'fresh',
                'scan_token': 'signed-scan-token-75',
              });
              await openAddProduct(tester);
              await takePhoto(tester, kCameraBytes);
              await tapScan(tester);

              final badge = find.byKey(const Key('freshnessScanBadge'));
              expect(badge, findsOneWidget);
              expect(find.descendant(of: badge, matching: find.text('75%')), findsOneWidget);
              expect(find.descendant(of: badge, matching: find.text('Fresh')), findsOneWidget);
              // The badge's label leads; never "Moderately Fresh" beside "75% Fresh".
              expect(find.text('Status: Fresh'), findsOneWidget);
              expect(find.text('Status: Moderately Fresh'), findsNothing);
              expect(find.textContaining('to show "75% Fresh" to buyers'), findsOneWidget);
            }));

    testWidgets('an uncertain scan shows no percentage badge', (tester) => withBackend(tester, () async {
              backend.scanResponse = (200, {
                ...scanJson(status: 'REVIEW', score: 60, confidence: 0.4),
                'freshness_result': 'uncertain',
                'freshness_percentage': null,
                'freshness_label': null,
              });
              await openAddProduct(tester);
              await takePhoto(tester, kCameraBytes);
              await tapScan(tester);

              expect(find.byKey(const Key('freshnessScanBadge')), findsNothing);
              expect(find.text('60%'), findsNothing);
            }));

    testWidgets('AI uncertainty asks for a clearer photo', (tester) => withBackend(tester, () async {
          backend.scanResponse = (200, {
            ...scanJson(status: 'REVIEW', score: 55, confidence: 0.4),
            'freshness_result': 'uncertain',
            'confidence': 40,
            'assessment': 'The produce is partly hidden.',
          });
          await openAddProduct(tester);
          await takePhoto(tester, kCameraBytes);
          await tapScan(tester);

          expect(find.text('Status: Uncertain'), findsOneWidget);
          expect(
            find.text("Analysis: We couldn't confidently assess this product. Try taking a clearer photo."),
            findsOneWidget,
          );
          expect(find.text('The produce is partly hidden.'), findsOneWidget);
        }));

    testWidgets('no connection and server errors read differently', (tester) => withBackend(tester, () async {
          backend.scanThrows = http.ClientException('Connection refused');
          await openAddProduct(tester);
          await takePhoto(tester, kCameraBytes);
          await tapScan(tester);
          expect(find.text('Unable to connect to the freshness scanner. Check your internet connection.'),
              findsOneWidget);

          backend.scanThrows = null;
          backend.scanResponse = (500, {'detail': 'Traceback (most recent call last): ...'});
          await tapScan(tester);
          expect(find.text('The freshness scanner could not process the image. Please try again.'), findsOneWidget);
          expect(find.textContaining('Traceback'), findsNothing);

          backend.scanResponse = (503, {
            'success': false,
            'error_code': 'AI_NOT_CONFIGURED',
            'message': 'The freshness scanner is not available right now.',
            'details': 'The AI service is not configured on the server.',
          });
          await tapScan(tester);
          expect(find.text('The freshness scanner is not available right now.'), findsOneWidget);
          expect(find.text('The AI service is not configured on the server.'), findsOneWidget);

          backend.scanResponse = (422, {
            'success': false,
            'error_code': 'POOR_IMAGE_QUALITY',
            'message': 'The photo is too dark. Please take a clearer photo of the product in better light.',
          });
          await tapScan(tester);
          expect(find.text('Photo not clear enough'), findsOneWidget);
          expect(find.byKey(const Key('freshnessNewPhotoButton')), findsOneWidget);
        }));
  });

  group('Plan gating (button always visible; the server meters AI scans)', () {
    Future<void> expectBlocked(WidgetTester tester, String message, {bool lockBadge = true}) async {
      await openAddProduct(tester);
      await expectScanButtonVisible(tester);
      expect(find.text('Pro'), lockBadge ? findsOneWidget : findsNothing);
      await takePhoto(tester, kCameraBytes);
      await tapScan(tester);

      expect(find.textContaining(message), findsWidgets);
      expect(backend.scanRequests, isEmpty, reason: 'the AI scan must not run');
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await expectScanButtonVisible(tester);
    }

    testWidgets('free seller who used all 5 monthly scans sees the upgrade hint', (tester) => withBackend(tester, () async {
          final usedUp = backendState(trialStatus: 'EXPIRED', aiScansUsed: 5);
          subscriptionService.applyBackendState(usedUp);
          backend.subscription = usedUp;
          await expectBlocked(tester, 'Pro includes 30 scans per month', lockBadge: false);
          expect(find.text('View Plans'), findsNothing); // dialog closed
        }));

    testWidgets('pending request scans on the Free allowance until approved', (tester) => withBackend(tester, () async {
          final pending = backendState(status: 'PENDING', plan: 'premium', pendingPlan: 'premium', aiScansUsed: 5);
          subscriptionService.applyBackendState(pending);
          backend.subscription = pending;
          await expectBlocked(tester, 'You have used all 5 AI Freshness Scans', lockBadge: false);
        }));

    testWidgets('Pro seller who used all 30 monthly scans cannot scan', (tester) => withBackend(tester, () async {
          final usedUp = backendState(
            status: 'ACTIVE',
            plan: 'pro',
            isActive: true,
            activePlan: 'pro',
            expiresAt: DateTime.now().add(const Duration(days: 20)),
            aiScansUsed: 30,
          );
          subscriptionService.applyBackendState(usedUp);
          backend.subscription = usedUp;
          await expectBlocked(tester, 'You have used all 30 AI Freshness Scans', lockBadge: false);
        }));

    testWidgets('trial seller sees the remaining scan count', (tester) => withBackend(tester, () async {
          final trial = backendState(status: 'TRIAL', plan: 'trial', effectivePlan: 'trial', trialStatus: 'ACTIVE');
          subscriptionService.applyBackendState(trial);
          backend.subscription = trial;
          await openAddProduct(tester);
          expect(find.text('AI Freshness: 30 / 30 scans remaining'), findsOneWidget);
        }));

    testWidgets('an approval made since the app loaded is picked up before refusing',
        (tester) => withBackend(tester, () async {
              subscriptionService.applyBackendState(backendState());
              backend.subscription = activeState('premium'); // approved by admin meanwhile
              await openAddProduct(tester);
              await takePhoto(tester, kCameraBytes);
              await tapScan(tester);

              expect(backend.scanRequests, hasLength(1));
              expect(find.text('Status: Fresh'), findsOneWidget);
            }));

    testWidgets('a server-side scan limit refusal is respected even if the app thought scans remained',
        (tester) => withBackend(tester, () async {
              backend.scanResponse = (403, {
                'error_code': 'AI_SCAN_LIMIT_REACHED',
                'detail': 'You have used all AI freshness scans included in your plan.',
                'limit': 100,
                'used': 100,
              });
              await openAddProduct(tester);
              await takePhoto(tester, kCameraBytes);
              await tapScan(tester);

              expect(find.textContaining('AI Freshness Scan: 0 remaining'), findsOneWidget);
              expect(find.text('Freshness Result'), findsNothing);
            }));
  });
  group('Publishing after a scan', () {
    /// Sets where the produce is the way a seller does: no place is ever
    /// pre-filled, so the town is chosen by hand.
    Future<void> chooseTown(WidgetTester tester, String town) async {
      final manual = find.text('Select Manually');
      await tester.ensureVisible(manual);
      await tester.pumpAndSettle();
      await tester.tap(manual);
      await tester.pumpAndSettle();
      final picker = find.text('Choose town');
      await tester.ensureVisible(picker);
      await tester.pumpAndSettle();
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text(town).last);
      await tester.pumpAndSettle();
    }

    Future<void> fillAndPublish(WidgetTester tester, {bool setLocation = true}) async {
      await tester.enterText(find.byType(TextField).at(0), 'Native Tomatoes');
      await tester.enterText(find.byType(TextField).at(1), '55');
      await tester.enterText(find.byType(TextField).at(2), '10');
      // A focused field scrolls itself back on screen; release it first.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      if (setLocation) await chooseTown(tester, 'Dingle');
      final publish = find.text('Publish Product');
      await tester.ensureVisible(publish);
      await tester.pumpAndSettle();
      await tester.tap(publish);
      await tester.pumpAndSettle();
    }

    testWidgets('a FRESH scan of the cover photo sends its token with that same photo',
        (tester) => withBackend(tester, () async {
              await openAddProduct(tester);
              await takePhoto(tester, kCameraBytes);
              await tapScan(tester);
              expect(find.textContaining('Publish with this cover photo'), findsOneWidget);

              await fillAndPublish(tester);

              expect(backend.createRequests, hasLength(1));
              final body = latin1.decode(backend.createRequests.single.bodyBytes);
              expect(body, contains('name="freshness_scan_token"'));
              expect(body, contains('signed-scan-token-abc'));
              expect(body, contains(latin1.decode(kCameraBytes)));
              // The client never claims verification itself.
              expect(body, isNot(contains('name="ai_verified"')));
              expect(body, isNot(contains('name="freshness_status"')));
            }));

    testWidgets('changing the cover photo after scanning marks the result stale and sends no token',
        (tester) => withBackend(tester, () async {
              await openAddProduct(tester);
              await takePhoto(tester, kCameraBytes);
              await tapScan(tester);

              // Remove the scanned cover; add a different photo.
              await tester.ensureVisible(find.byIcon(Icons.close).first);
              await tester.tap(find.byIcon(Icons.close).first);
              await tester.pumpAndSettle();
              await chooseFromGallery(tester, kGalleryBytes);

              expect(find.textContaining('Your cover photo changed after this scan'), findsOneWidget);
              await expectScanButtonVisible(tester);

              await fillAndPublish(tester);
              final body = latin1.decode(backend.createRequests.single.bodyBytes);
              expect(body, isNot(contains('freshness_scan_token')));
              expect(body, contains(latin1.decode(kGalleryBytes)));
            }));

    testWidgets('the product is sent with the town the seller chose, never a pre-filled place',
        (tester) => withBackend(tester, () async {
              await openAddProduct(tester);
              await takePhoto(tester, kCameraBytes);
              await fillAndPublish(tester);

              final body = latin1.decode(backend.createRequests.single.bodyBytes);
              expect(body, contains('Dingle'));
              expect(body, isNot(contains('Tiwi')));
              expect(body, isNot(contains('Barotac Nuevo')));
              expect(body, isNot(contains('Poblacion')));
            }));

    testWidgets('publishing without a location is stopped before anything is sent',
        (tester) => withBackend(tester, () async {
              await openAddProduct(tester);
              await takePhoto(tester, kCameraBytes);
              await fillAndPublish(tester, setLocation: false);

              expect(backend.createRequests, isEmpty);
              expect(find.textContaining('Set where your produce is'), findsOneWidget);
            }));
  });
}

