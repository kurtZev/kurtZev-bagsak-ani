import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bagsak_ani/screens/auth/phone_otp_screen.dart';
import 'package:bagsak_ani/screens/seller/verification/id_capture_screen.dart';
import 'package:bagsak_ani/screens/seller/verification/id_type_selection_screen.dart';
import 'package:bagsak_ani/screens/seller/verification/mobile_verification_screen.dart';
import 'package:bagsak_ani/screens/seller/verification/seller_verification_card.dart';
import 'package:bagsak_ani/screens/seller/verification/seller_verification_status_screen.dart';
import 'package:bagsak_ani/screens/seller/verification/selfie_capture_screen.dart';
import 'package:bagsak_ani/screens/seller/verification/verification_intro_screen.dart';
import 'package:bagsak_ani/screens/seller/verification/verification_result_screen.dart';
import 'package:bagsak_ani/screens/seller/verification/verification_widgets.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/seller_verification_service.dart';
import 'package:bagsak_ani/utils/image_picking.dart';
import 'package:bagsak_ani/utils/image_quality.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

import 'helpers/fake_phone_firebase.dart';

/// Seller identity verification screens against a fake backend. The app
/// only ever talks to BagsakAni (never to ID Analyzer), and every state it
/// shows is the one the backend reports.

const _documents = [
  {'code': 'PH_NATIONAL_ID', 'label': 'Philippine National ID (PhilSys card)', 'has_back': true},
  {'code': 'PH_PASSPORT', 'label': 'Philippine Passport', 'has_back': false},
];

Map<String, dynamic> stateJson({
  String status = 'NOT_STARTED',
  String step = 'DOCUMENT',
  bool identityVerified = false,
  bool serviceAvailable = true,
  bool isSeller = true,
  String? documentType,
  String? documentOutcome,
  bool face = false,
  bool mobile = false,
  String masked = '',
  String? reason,
}) =>
    {
      'status': status,
      'is_seller': isSeller,
      'identity_verified': identityVerified,
      'service_available': serviceAvailable,
      'supported_documents': _documents,
      'verification': status == 'NOT_STARTED'
          ? null
          : {
              'id': 7,
              'status': status,
              'current_step': step,
              'document_type': documentType,
              'document_type_label': documentType == null ? '' : 'Philippine National ID (PhilSys card)',
              'document_verified': documentOutcome == 'PASSED',
              'face_match_verified': face,
              'liveness_verified': face,
              'mobile_verified': mobile,
              'document': {'outcome': documentOutcome, 'verified': documentOutcome == 'PASSED'},
              'selfie': {'outcome': face ? 'PASSED' : null},
              'mobile': {'verified': mobile, 'number_masked': masked},
              'rejection_reason': reason,
            },
    };

Map<String, dynamic> withResult(Map<String, dynamic> state, String outcome, String message, bool ok) =>
    {...state, 'result': {'outcome': outcome, 'message': message, 'can_continue': ok}};

ApiException apiError(int status, String code, String detail, {Map<String, dynamic>? extra}) =>
    ApiException(detail, statusCode: status, data: {'detail': detail, 'error_code': code, ...?extra});

class _FakeApi extends Fake implements ApiService {
  Map<String, dynamic> status;
  final Map<String, List<Object>> responses = {};
  final List<String> calls = [];
  final List<Map<String, dynamic>?> bodies = [];
  List<MultipartFileData> lastFiles = const [];
  Map<String, String>? lastFields;
  Completer<void>? hold;
  Object? statusError;

  _FakeApi(this.status);

  void queue(String endpoint, Object response) => responses.putIfAbsent(endpoint, () => []).add(response);

  Future<dynamic> _answer(String endpoint) async {
    calls.add(endpoint);
    if (hold != null) await hold!.future;
    final queued = responses[endpoint];
    final item = queued != null && queued.isNotEmpty ? queued.removeAt(0) : status;
    if (item is Exception) throw item;
    if (item is Map<String, dynamic>) {
      final copy = Map<String, dynamic>.from(item)..remove('result')..remove('otp');
      status = copy;
    }
    return item;
  }

  @override
  Future<dynamic> get(String endpoint, {Map<String, dynamic>? queryParams}) async {
    calls.add(endpoint);
    if (statusError != null) throw statusError!;
    return status;
  }

  @override
  Future<dynamic> post(String endpoint, {dynamic body, Duration timeout = const Duration(seconds: 15)}) {
    bodies.add(body is Map ? Map<String, dynamic>.from(body) : null);
    return _answer(endpoint);
  }

  @override
  Future<dynamic> multipartRequestMulti({
    required String method,
    required String endpoint,
    Map<String, String>? fields,
    List<MultipartFileData> files = const [],
    void Function(double progress)? onProgress,
    Duration timeout = const Duration(seconds: 60),
  }) {
    lastFields = fields;
    lastFiles = files;
    onProgress?.call(0.5);
    return _answer(endpoint);
  }
}

// A valid 1x1 PNG, so previews decode.
final PickedImage _photo = PickedImage(
  bytes: base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  ),
  filename: 'photo.png',
);

class _Camera {
  final List<(ImageSource, bool)> requests = [];
  PickedImage? next = _photo;

  Future<PickedImage?> pick(ImageSource source, {required bool selfie, void Function(String message)? onError}) async {
    requests.add((source, selfie));
    return next;
  }
}

VerificationFlow _flowFor(
  _FakeApi api,
  _Camera camera, {
  ImageQualityReport report = const ImageQualityReport(),
  FakePhoneFirebase? firebase,
  List<String>? tokensSentToServer,
}) =>
    VerificationFlow(
      service: SellerVerificationService.withApi(api),
      pickPhoto: camera.pick,
      checkQuality: (Uint8List bytes, {required int minShortSide}) async => report,
      phoneController: () =>
          fakePhoneController(firebase ?? FakePhoneFirebase(), tokensSentToServer: tokensSentToServer),
    );

Future<void> pumpScreen(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(420, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => screen)),
            child: const Text('Seller profile'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('Seller profile'));
  await tester.pumpAndSettle();
}

Future<void> tapKey(WidgetTester tester, String key, {bool settle = true}) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

bool enabled(WidgetTester tester, String key) {
  final finder = find.descendant(of: find.byKey(ValueKey(key)), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
  final button = tester.widget<ButtonStyleButton>(finder.first);
  return button.onPressed != null;
}

SellerVerificationState stateFrom(Map<String, dynamic> json) => SellerVerificationState.fromJson(json);

void main() {
  group('status screen', () {
    testWidgets('not verified: explains and offers to start', (tester) async {
      final api = _FakeApi(stateJson());
      await pumpScreen(tester, SellerVerificationStatusScreen(flow: _flowFor(api, _Camera())));

      expect(find.text('Not verified'), findsOneWidget);
      expect(find.text('Start verification'), findsOneWidget);
      expect(enabled(tester, 'start_verification'), isTrue);
      expect(api.calls, ['/api/seller-verification/status/']);
    });

    testWidgets('pending review shows the checklist and waits', (tester) async {
      final api = _FakeApi(stateJson(
        status: 'PENDING_ADMIN_REVIEW', step: 'REVIEW', documentOutcome: 'PASSED', face: true, mobile: true,
        masked: '+63 9•• ••• 4567',
      ));
      await pumpScreen(tester, SellerVerificationStatusScreen(flow: _flowFor(api, _Camera())));

      expect(find.text('Pending admin review'), findsOneWidget);
      expect(find.text('Waiting for admin review'), findsOneWidget);
      expect(find.text('Mobile number verified'), findsOneWidget);
      // A verified number is not the same as a confirmed ID owner.
      expect(find.text('Government ID owner confirmed'), findsOneWidget);
      expect(find.textContaining('does not prove who owns the ID'), findsOneWidget);
      final ownerRow = find.ancestor(of: find.text('Government ID owner confirmed'), matching: find.byType(Row)).first;
      expect(find.descendant(of: ownerRow, matching: find.byIcon(Icons.radio_button_unchecked_rounded)), findsOneWidget);
      expect(find.text('Start verification'), findsNothing);
    });

    testWidgets('approved shows the Verified Seller badge', (tester) async {
      final api = _FakeApi(stateJson(
        status: 'APPROVED', step: 'REVIEW', identityVerified: true, documentOutcome: 'PASSED', face: true,
        mobile: true,
      ));
      await pumpScreen(tester, SellerVerificationStatusScreen(flow: _flowFor(api, _Camera())));

      expect(find.text('Verified Seller'), findsOneWidget);
      expect(find.text('You are a Verified Seller'), findsOneWidget);
      final ownerRow = find.ancestor(of: find.text('Government ID owner confirmed'), matching: find.byType(Row)).first;
      expect(find.descendant(of: ownerRow, matching: find.byIcon(Icons.check_circle_rounded)), findsOneWidget);
    });

    testWidgets('rejected shows the reason the admin gave and support', (tester) async {
      final api = _FakeApi(stateJson(status: 'REJECTED', reason: 'The ID provided could not be accepted.'));
      await pumpScreen(tester, SellerVerificationStatusScreen(flow: _flowFor(api, _Camera())));

      expect(find.text('Seller verification was not approved.'), findsOneWidget);
      expect(find.text('The ID provided could not be accepted.'), findsOneWidget);
      expect(find.text('Contact support'), findsOneWidget);
      expect(find.text('Start verification'), findsNothing);
    });

    testWidgets('resubmission required lets the seller verify again', (tester) async {
      final api = _FakeApi(stateJson(status: 'RESUBMISSION_REQUIRED', reason: 'Please take a clearer ID photo.'));
      await pumpScreen(tester, SellerVerificationStatusScreen(flow: _flowFor(api, _Camera())));

      expect(find.text('Resubmission required'), findsOneWidget);
      expect(find.text('Please take a clearer ID photo.'), findsOneWidget);
      await tapKey(tester, 'start_verification');
      expect(find.byType(VerificationIntroScreen), findsOneWidget);
    });

    testWidgets('service unavailable disables starting', (tester) async {
      final api = _FakeApi(stateJson(serviceAvailable: false));
      await pumpScreen(tester, SellerVerificationStatusScreen(flow: _flowFor(api, _Camera())));

      expect(find.text('ID verification is not available right now'), findsOneWidget);
      expect(enabled(tester, 'start_verification'), isFalse);
    });

    testWidgets('a load failure shows a friendly message and retries', (tester) async {
      final api = _FakeApi(stateJson())..statusError = NetworkException('Cannot connect to BagsakAni.');
      await pumpScreen(tester, SellerVerificationStatusScreen(flow: _flowFor(api, _Camera())));

      expect(find.text('Could not load your verification'), findsOneWidget);
      expect(find.text('Cannot connect to BagsakAni.'), findsOneWidget);
      api.statusError = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Not verified'), findsOneWidget);
    });

    testWidgets('in progress continues at the current step', (tester) async {
      final api = _FakeApi(stateJson(status: 'IN_PROGRESS', step: 'SELFIE', documentOutcome: 'PASSED',
          documentType: 'PH_NATIONAL_ID'));
      await pumpScreen(tester, SellerVerificationStatusScreen(flow: _flowFor(api, _Camera())));

      expect(find.text('Verification in progress'), findsOneWidget);
      await tapKey(tester, 'continue_verification');
      expect(find.byType(SelfieCaptureScreen), findsOneWidget);
    });
  });

  group('navigation', () {
    testWidgets('start -> intro -> mobile number -> ID type -> ID photo', (tester) async {
      final api = _FakeApi(stateJson());
      api.queue('/api/seller-verification/start/', stateJson(status: 'IN_PROGRESS', step: 'MOBILE'));
      api.queue('/api/seller-verification/mobile/confirm/',
          stateJson(status: 'IN_PROGRESS', step: 'DOCUMENT', mobile: true, masked: '+63 9•• ••• 4567'));
      final firebase = FakePhoneFirebase();
      final tokens = <String>[];
      await pumpScreen(tester, SellerVerificationStatusScreen(
        flow: _flowFor(api, _Camera(), firebase: firebase, tokensSentToServer: tokens),
      ));

      await tapKey(tester, 'start_verification');
      expect(find.text('Become a Verified Seller'), findsOneWidget);
      expect(find.textContaining('does not keep your selfie'), findsOneWidget);

      await tapKey(tester, 'begin_verification');
      expect(api.calls, contains('/api/seller-verification/start/'));
      // Step 1: the phone, through Firebase.
      expect(find.byType(MobileVerificationScreen), findsOneWidget);
      // An older backend with the mobile step on: it has no step number.
      await tester.enterText(find.byKey(const ValueKey('mobile_number_field')), '0917 123 4567');
      await tapKey(tester, 'send_code');
      expect(firebase.requestedNumbers, ['+639171234567']);
      expect(find.byType(PhoneOtpScreen), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('otp_field')), '123456');
      await tester.pumpAndSettle();
      expect(tokens, ['firebase-id-token']);
      // No number or code goes to the seller verification API.
      expect(api.calls.last, '/api/seller-verification/mobile/confirm/');
      expect(api.bodies.last, isNull);

      expect(find.byType(IdTypeSelectionScreen), findsOneWidget);
      expect(find.text('Step 1 of 3'), findsOneWidget);
      expect(enabled(tester, 'id_type_next'), isFalse);

      await tapKey(tester, 'id_type_PH_NATIONAL_ID');
      await tapKey(tester, 'id_type_next');
      expect(find.byType(IdCaptureScreen), findsOneWidget);
      expect(find.text('Philippine National ID (PhilSys card)'), findsOneWidget);
      expect(find.text('Back of your ID (optional)'), findsOneWidget);
    });

    testWidgets('a server refusal on start is shown, not a crash', (tester) async {
      final api = _FakeApi(stateJson());
      api.queue('/api/seller-verification/start/',
          apiError(403, 'NOT_A_SELLER', 'Seller verification is for seller accounts. Please apply as a seller first.'));
      await pumpScreen(tester, VerificationIntroScreen(flow: _flowFor(api, _Camera()), state: stateFrom(stateJson())));

      await tapKey(tester, 'begin_verification');
      expect(find.textContaining('Please apply as a seller first.'), findsOneWidget);
      expect(find.byType(VerificationIntroScreen), findsOneWidget);
    });
  });

  group('ID upload', () {
    final inProgress = stateJson(status: 'IN_PROGRESS');
    SupportedIdDocument nationalId() => stateFrom(inProgress).supportedDocuments.first;

    testWidgets('capture, preview, retake and confirm before sending', (tester) async {
      final api = _FakeApi(inProgress);
      final camera = _Camera();
      await pumpScreen(tester, IdCaptureScreen(flow: _flowFor(api, camera), state: stateFrom(inProgress), document: nationalId()));

      expect(find.text('Take photo'), findsNWidgets(2));
      expect(find.text('Choose from gallery'), findsNWidgets(2));
      expect(enabled(tester, 'submit_id'), isFalse);

      await tapKey(tester, 'front_camera');
      expect(camera.requests.single, (ImageSource.camera, false));
      expect(find.byKey(const ValueKey('front_preview')), findsOneWidget);
      expect(find.byKey(const ValueKey('front_retake')), findsOneWidget);
      // The seller confirms the framing; only then can it be sent.
      expect(enabled(tester, 'submit_id'), isFalse);
      await tapKey(tester, 'corners_confirmed');
      expect(enabled(tester, 'submit_id'), isTrue);

      await tapKey(tester, 'back_gallery');
      expect(camera.requests.last, (ImageSource.gallery, false));
      expect(find.byKey(const ValueKey('back_preview')), findsOneWidget);
    });

    testWidgets('shows processing while checking, then continues to the selfie', (tester) async {
      final api = _FakeApi(inProgress);
      api.queue('/api/seller-verification/document/', withResult(
        stateJson(status: 'IN_PROGRESS', step: 'SELFIE', documentOutcome: 'PASSED', documentType: 'PH_NATIONAL_ID'),
        'PASSED', 'Your ID was checked. Next, take a selfie.', true,
      ));
      api.hold = Completer<void>();
      await pumpScreen(tester, IdCaptureScreen(flow: _flowFor(api, _Camera()), state: stateFrom(inProgress), document: nationalId()));

      await tapKey(tester, 'front_camera');
      await tapKey(tester, 'corners_confirmed');
      await tapKey(tester, 'submit_id', settle: false);
      await tester.pump();

      expect(find.byKey(const ValueKey('verification_processing')), findsOneWidget);
      expect(find.text('Checking your ID…'), findsOneWidget);
      expect(find.textContaining('Uploading your photo'), findsOneWidget);

      api.hold!.complete();
      await tester.pumpAndSettle();
      expect(api.lastFields, {'document_type': 'PH_NATIONAL_ID'});
      expect(api.lastFiles.map((f) => f.field), ['document_front']);
      expect(find.text('Your ID was checked. Next, take a selfie.'), findsOneWidget);

      await tapKey(tester, 'continue_to_selfie');
      expect(find.byType(SelfieCaptureScreen), findsOneWidget);
    });

    testWidgets('a rejected ID asks for a retake with the backend message', (tester) async {
      final api = _FakeApi(inProgress);
      api.queue('/api/seller-verification/document/', withResult(
        inProgress, 'EXPIRED', 'This ID has expired. Please use a valid, unexpired ID.', false,
      ));
      await pumpScreen(tester, IdCaptureScreen(flow: _flowFor(api, _Camera()), state: stateFrom(inProgress), document: nationalId()));

      await tapKey(tester, 'front_camera');
      await tapKey(tester, 'corners_confirmed');
      await tapKey(tester, 'submit_id');

      expect(find.text('Please try again'), findsOneWidget);
      expect(find.text('This ID has expired. Please use a valid, unexpired ID.'), findsOneWidget);
      expect(find.byKey(const ValueKey('front_preview')), findsNothing);
      expect(find.byKey(const ValueKey('continue_to_selfie')), findsNothing);
    });

    testWidgets('server errors and field errors read as plain sentences', (tester) async {
      final api = _FakeApi(inProgress);
      api.queue('/api/seller-verification/document/', apiError(503, 'PROVIDER_TIMEOUT',
          'The ID check is taking too long. Please check your connection and try again.'));
      api.queue('/api/seller-verification/document/', ApiException(
        'document_front: The photo of the front of your ID is too small.',
        statusCode: 400,
        data: {'document_front': ['The photo of the front of your ID is too small.']},
      ));
      await pumpScreen(tester, IdCaptureScreen(flow: _flowFor(api, _Camera()), state: stateFrom(inProgress), document: nationalId()));

      await tapKey(tester, 'front_camera');
      await tapKey(tester, 'corners_confirmed');
      await tapKey(tester, 'submit_id');
      expect(find.text('The ID check is taking too long. Please check your connection and try again.'), findsOneWidget);
      // The photo is kept so the seller can simply try again.
      expect(find.byKey(const ValueKey('front_preview')), findsOneWidget);

      await tapKey(tester, 'submit_id');
      expect(find.text('The photo of the front of your ID is too small.'), findsOneWidget);
      expect(find.textContaining('document_front'), findsNothing);
    });

    testWidgets('an unusable photo is refused before upload; a blurry one gets a warning', (tester) async {
      final api = _FakeApi(inProgress);
      await pumpScreen(
        tester,
        IdCaptureScreen(
          flow: _flowFor(api, _Camera(),
              report: const ImageQualityReport(blocking: ['The photo is too small. Move closer and take it again.'])),
          state: stateFrom(inProgress),
          document: nationalId(),
        ),
      );
      await tapKey(tester, 'front_camera');
      expect(find.text('The photo is too small. Move closer and take it again.'), findsOneWidget);
      expect(find.byKey(const ValueKey('front_preview')), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await pumpScreen(
        tester,
        IdCaptureScreen(
          flow: _flowFor(api, _Camera(),
              report: const ImageQualityReport(warnings: ['The photo looks blurry. Hold the phone steady and tap to focus.'])),
          state: stateFrom(inProgress),
          document: nationalId(),
        ),
      );
      await tapKey(tester, 'front_camera');
      expect(find.text('The photo looks blurry. Hold the phone steady and tap to focus.'), findsOneWidget);
      expect(find.byKey(const ValueKey('front_preview')), findsOneWidget);
      expect(api.calls, isEmpty);
    });
  });

  group('selfie', () {
    final atSelfie = stateJson(status: 'IN_PROGRESS', step: 'SELFIE', documentOutcome: 'PASSED',
        documentType: 'PH_NATIONAL_ID');

    testWidgets('camera only, front camera, then submitted for review', (tester) async {
      final api = _FakeApi(atSelfie);
      api.queue('/api/seller-verification/selfie/', withResult(
        stateJson(status: 'PENDING_ADMIN_REVIEW', step: 'REVIEW', documentOutcome: 'PASSED', face: true,
            mobile: true, masked: '+63 9•• ••• 4567'),
        'PASSED', 'Your selfie matched your ID.', true,
      ));
      final camera = _Camera();
      await pumpScreen(tester, SelfieCaptureScreen(flow: _flowFor(api, camera), state: stateFrom(atSelfie)));

      expect(find.text('Step 2 of 3'), findsOneWidget);
      expect(find.textContaining('gallery'), findsNothing);
      await tapKey(tester, 'take_selfie');
      expect(camera.requests.single, (ImageSource.camera, true));
      expect(find.byKey(const ValueKey('selfie_preview')), findsOneWidget);

      await tapKey(tester, 'submit_selfie');
      expect(api.lastFiles.map((f) => f.field), ['selfie']);
      expect(find.text('Selfie matched'), findsOneWidget);
      await tapKey(tester, 'continue_after_selfie');
      expect(find.byType(VerificationResultScreen), findsOneWidget);
      expect(find.text('Thank you! Your verification is under review.'), findsOneWidget);
      expect(find.text('Step 3 of 3'), findsOneWidget);
    });

    testWidgets('an attempt started before the phone came first verifies it after the selfie', (tester) async {
      final api = _FakeApi(atSelfie);
      api.queue('/api/seller-verification/selfie/', withResult(
        stateJson(status: 'IN_PROGRESS', step: 'MOBILE', documentOutcome: 'PASSED', face: true),
        'PASSED', 'Your selfie matched your ID.', true,
      ));
      await pumpScreen(tester, SelfieCaptureScreen(flow: _flowFor(api, _Camera()), state: stateFrom(atSelfie)));
      await tapKey(tester, 'take_selfie');
      await tapKey(tester, 'submit_selfie');
      await tapKey(tester, 'continue_after_selfie');
      expect(find.byType(MobileVerificationScreen), findsOneWidget);
    });

    testWidgets('face mismatch and liveness failures ask for a new selfie', (tester) async {
      final api = _FakeApi(atSelfie);
      api.queue('/api/seller-verification/selfie/', withResult(atSelfie, 'LIVENESS_FAILED',
          'We could not confirm a live selfie. Take the selfie yourself, in person, not a photo of a photo or a screen.',
          false));
      await pumpScreen(tester, SelfieCaptureScreen(flow: _flowFor(api, _Camera()), state: stateFrom(atSelfie)));

      await tapKey(tester, 'take_selfie');
      await tapKey(tester, 'submit_selfie');
      expect(find.textContaining('We could not confirm a live selfie.'), findsOneWidget);
      expect(find.byKey(const ValueKey('take_selfie')), findsOneWidget);
      expect(find.byKey(const ValueKey('continue_after_selfie')), findsNothing);
    });

    testWidgets('an unreadable ID photo sends the seller back to the ID step', (tester) async {
      final api = _FakeApi(atSelfie);
      final back = stateJson(status: 'IN_PROGRESS', step: 'DOCUMENT', documentType: 'PH_NATIONAL_ID');
      api.queue('/api/seller-verification/selfie/', withResult(back, 'RETAKE_DOCUMENT',
          'We could not read the photo on your ID. Please take a new photo of your ID.', false));
      await pumpScreen(tester, SelfieCaptureScreen(flow: _flowFor(api, _Camera()), state: stateFrom(atSelfie)));

      await tapKey(tester, 'take_selfie');
      await tapKey(tester, 'submit_selfie');
      await tapKey(tester, 'retake_id_photo');
      expect(find.byType(IdCaptureScreen), findsOneWidget);
    });
  });

  group('mobile number (Firebase Phone Authentication)', () {
    final atMobile = stateJson(status: 'IN_PROGRESS', step: 'MOBILE');
    final atDocument = stateJson(status: 'IN_PROGRESS', step: 'DOCUMENT', mobile: true, masked: '+63 9•• ••• 4567');

    Future<FakePhoneFirebase> openMobileStep(WidgetTester tester, _FakeApi api, {List<String>? tokens}) async {
      final firebase = FakePhoneFirebase();
      await pumpScreen(tester, MobileVerificationScreen(
        flow: _flowFor(api, _Camera(), firebase: firebase, tokensSentToServer: tokens),
        state: stateFrom(atMobile),
      ));
      return firebase;
    }

    testWidgets('send, wrong code, right code, then on to the ID', (tester) async {
      final api = _FakeApi(atMobile);
      api.queue('/api/seller-verification/mobile/confirm/', atDocument);
      final tokens = <String>[];
      final firebase = await openMobileStep(tester, api, tokens: tokens);

      expect(find.textContaining('does not prove who owns'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('mobile_number_field')), '+63 917 123 4567');
      await tapKey(tester, 'send_code');
      expect(firebase.requestedNumbers, ['+639171234567']);
      expect(find.text('Verify your phone number'), findsOneWidget);
      expect(find.text('We sent a 6-digit verification code to'), findsOneWidget);
      expect(find.text('+63 9•• ••• 4567'), findsOneWidget);
      // Nothing reached BagsakAni yet.
      expect(api.calls, isEmpty);

      expect(enabled(tester, 'verify_code'), isFalse);
      await tester.enterText(find.byKey(const ValueKey('otp_field')), '111111');
      await tester.pumpAndSettle();
      expect(find.text('The verification code is incorrect.'), findsOneWidget);
      expect(tokens, isEmpty);
      expect(api.calls, isEmpty);

      await tester.enterText(find.byKey(const ValueKey('otp_field')), '123456');
      await tester.pumpAndSettle();
      expect(firebase.checkedCodes, ['111111', '123456']);
      expect(tokens, ['firebase-id-token']);
      expect(api.calls, ['/api/seller-verification/mobile/confirm/']);
      expect(find.byType(IdTypeSelectionScreen), findsOneWidget);
    });

    testWidgets('an invalid number never reaches Firebase', (tester) async {
      final api = _FakeApi(atMobile);
      final firebase = await openMobileStep(tester, api);
      for (final number in ['12345', '0817 123 4567', '+1 555 123 4567']) {
        await tester.enterText(find.byKey(const ValueKey('mobile_number_field')), number);
        await tapKey(tester, 'send_code');
        expect(find.text('Please enter a valid Philippine mobile number.'), findsOneWidget);
      }
      expect(firebase.requestedNumbers, isEmpty);
      expect(find.byType(PhoneOtpScreen), findsNothing);
    });

    testWidgets('Android verifying the number by itself skips the code', (tester) async {
      final api = _FakeApi(atMobile);
      api.queue('/api/seller-verification/mobile/confirm/', atDocument);
      final tokens = <String>[];
      final firebase = await openMobileStep(tester, api, tokens: tokens);
      firebase.autoVerify = true;

      await tester.enterText(find.byKey(const ValueKey('mobile_number_field')), '09171234567');
      await tapKey(tester, 'send_code');
      expect(find.byType(PhoneOtpScreen), findsNothing);
      expect(tokens, ['firebase-id-token']);
      expect(find.byType(IdTypeSelectionScreen), findsOneWidget);
    });

    testWidgets('Android verifying while the code screen is open closes it', (tester) async {
      final api = _FakeApi(atMobile);
      api.queue('/api/seller-verification/mobile/confirm/', atDocument);
      final firebase = await openMobileStep(tester, api);

      await tester.enterText(find.byKey(const ValueKey('mobile_number_field')), '09171234567');
      await tapKey(tester, 'send_code');
      expect(find.byType(PhoneOtpScreen), findsOneWidget);
      firebase.deliverAutoVerification();
      await tester.pumpAndSettle();
      expect(find.byType(PhoneOtpScreen), findsNothing);
      expect(find.byType(IdTypeSelectionScreen), findsOneWidget);
    });

    testWidgets('a backend refusal after Firebase verified is shown and can be retried', (tester) async {
      final api = _FakeApi(atMobile);
      api.queue('/api/seller-verification/mobile/confirm/', apiError(409, 'PHONE_NOT_VERIFIED',
          'Please verify your mobile number with the code we text you first.'));
      api.queue('/api/seller-verification/mobile/confirm/', atDocument);
      await openMobileStep(tester, api);

      await tester.enterText(find.byKey(const ValueKey('mobile_number_field')), '09171234567');
      await tapKey(tester, 'send_code');
      await tester.enterText(find.byKey(const ValueKey('otp_field')), '123456');
      await tester.pumpAndSettle();
      expect(find.text('Your phone number is verified'), findsOneWidget);
      expect(find.text('Please verify your mobile number with the code we text you first.'), findsOneWidget);

      await tapKey(tester, 'continue_with_number');
      expect(find.byType(IdTypeSelectionScreen), findsOneWidget);
    });

    testWidgets('Firebase throttling is explained', (tester) async {
      final api = _FakeApi(atMobile);
      final firebase = await openMobileStep(tester, api);
      firebase.sendErrors.add('too-many-requests');

      await tester.enterText(find.byKey(const ValueKey('mobile_number_field')), '09171234567');
      await tapKey(tester, 'send_code', settle: false);
      await tester.pump();
      expect(find.text('Too many attempts. Please wait before trying again.'), findsOneWidget);
      expect(find.byType(PhoneOtpScreen), findsNothing);
    });
  });

  group('profile section', () {
    testWidgets('shows the state and opens the status page', (tester) async {
      final api = _FakeApi(stateJson(status: 'APPROVED', step: 'REVIEW', identityVerified: true,
          documentOutcome: 'PASSED', face: true, mobile: true));
      await pumpScreen(tester, Scaffold(body: SellerVerificationCard(flow: _flowFor(api, _Camera()))));

      expect(find.text('Seller Verification'), findsOneWidget);
      expect(find.text('Verified Seller'), findsOneWidget);
      await tapKey(tester, 'seller_verification_card');
      expect(find.byType(SellerVerificationStatusScreen), findsOneWidget);
    });

    testWidgets('a failed load never guesses a status', (tester) async {
      final api = _FakeApi(stateJson())..statusError = NetworkException();
      await pumpScreen(tester, Scaffold(body: SellerVerificationCard(flow: _flowFor(api, _Camera()))));
      expect(find.text('Tap to check your verification'), findsOneWidget);
      expect(find.textContaining('Verified'), findsNothing);
    });
  });

  group('photo checks (hints only)', () {
    Uint8List fill(int w, int h, int Function(int x, int y) value) {
      final data = Uint8List(w * h);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          data[y * w + x] = value(x, y);
        }
      }
      return data;
    }

    ImageQualityReport evaluate(Uint8List lum, {int width = 1600, int height = 1000, int min = 600}) =>
        ImageQualityChecker.evaluate(
          width: width, height: height, luminance: lum, sampleWidth: 64, sampleHeight: 40, minShortSide: min,
        );

    final sharp = fill(64, 40, (x, y) => ((x ~/ 2 + y ~/ 2) % 2 == 0) ? 40 : 210);

    test('a sharp, well-lit photo is clean', () {
      expect(evaluate(sharp).isClean, isTrue);
    });

    test('too small is refused', () {
      final report = evaluate(sharp, width: 500, height: 400);
      expect(report.isUsable, isFalse);
    });

    test('a blank photo is refused', () {
      expect(evaluate(fill(64, 40, (x, y) => 120)).isUsable, isFalse);
    });

    test('a smooth gradient reads as blurry, a dark one as dark', () {
      final blurry = evaluate(fill(64, 40, (x, y) => 60 + x * 2));
      expect(blurry.isUsable, isTrue);
      expect(blurry.warnings.single, contains('blurry'));
      final dark = evaluate(fill(64, 40, (x, y) => ((x + y) % 2 == 0) ? 5 : 40));
      expect(dark.warnings.single, contains('too dark'));
    });
  });

  group('error messages', () {
    test('backend detail is shown as is; field names are dropped', () {
      expect(verificationErrorMessage(apiError(409, 'VERIFICATION_BUSY', 'We are still checking your last photo.')),
          'We are still checking your last photo.');
      expect(
        verificationErrorMessage(ApiException('selfie: Please take a selfie.', statusCode: 400,
            data: {'selfie': ['Please take a selfie.']})),
        'Please take a selfie.',
      );
      expect(verificationErrorMessage(ApiException('<html>Traceback', statusCode: 500, data: '<html>Traceback')),
          'The verification service is busy. Please try again in a few minutes.');
      expect(verificationErrorMessage(StateError('boom')), 'Something went wrong. Please try again.');
    });
  });
}
