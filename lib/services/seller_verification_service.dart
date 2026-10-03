import 'package:flutter/foundation.dart';

import '../models/seller_verification.dart';
import '../utils/image_picking.dart';
import 'api_service.dart';

export '../models/seller_verification.dart';

/// Talks to the BagsakAni backend for seller identity verification
/// (`/api/seller-verification/`).
///
/// The app never contacts ID Analyzer and holds no provider key: photos go
/// to Django, which runs the checks. Nothing is cached on the device, and
/// the verified state is only ever what the server reports.
class SellerVerificationService extends ChangeNotifier {
  static final SellerVerificationService instance = SellerVerificationService._(ApiService());

  SellerVerificationService._(this._api);

  /// A standalone instance talking to [api], for tests.
  @visibleForTesting
  SellerVerificationService.withApi(ApiService api) : _api = api;

  final ApiService _api;

  static const String _base = '/api/seller-verification';

  // ID and selfie checks can take a while on the provider's side, plus a
  // Render cold start.
  static const Duration _checkTimeout = Duration(seconds: 150);

  SellerVerificationState? _state;

  /// The last state the server reported, or null before the first load.
  SellerVerificationState? get state => _state;

  SellerVerificationState _apply(dynamic response) {
    final json = response is Map ? Map<String, dynamic>.from(response) : <String, dynamic>{};
    _state = SellerVerificationState.fromJson(json);
    notifyListeners();
    return _state!;
  }

  Future<SellerVerificationState> loadStatus() async => _apply(await _api.get('$_base/status/'));

  Future<SellerVerificationState> start({bool restart = false}) async =>
      _apply(await _api.post('$_base/start/', body: {'restart': restart}));

  Future<(SellerVerificationState, VerificationStepResult)> submitDocument({
    required String documentType,
    required PickedImage front,
    PickedImage? back,
    void Function(double progress)? onProgress,
  }) async {
    final response = await _api.multipartRequestMulti(
      method: 'POST',
      endpoint: '$_base/document/',
      fields: {'document_type': documentType},
      files: [
        MultipartFileData(field: 'document_front', bytes: front.bytes, fileName: front.filename),
        if (back != null) MultipartFileData(field: 'document_back', bytes: back.bytes, fileName: back.filename),
      ],
      onProgress: onProgress,
      timeout: _checkTimeout,
    );
    return (_apply(response), VerificationStepResult.fromJson(_result(response)));
  }

  Future<(SellerVerificationState, VerificationStepResult)> submitSelfie({
    required List<PickedImage> frames,
    void Function(double progress)? onProgress,
  }) async {
    final response = await _api.multipartRequestMulti(
      method: 'POST',
      endpoint: '$_base/selfie/',
      files: [
        for (final frame in frames) MultipartFileData(field: 'selfie', bytes: frame.bytes, fileName: frame.filename),
      ],
      onProgress: onProgress,
      timeout: _checkTimeout,
    );
    return (_apply(response), VerificationStepResult.fromJson(_result(response)));
  }

  /// Texts a code; returns the state and the seconds until a resend is allowed.
  Future<(SellerVerificationState, int)> sendCode(String mobileNumber) async {
    final response = await _api.post(
      '$_base/mobile/send/',
      body: {'mobile_number': mobileNumber},
      timeout: const Duration(seconds: 45),
    );
    final otp = response is Map && response['otp'] is Map ? response['otp'] as Map : const {};
    final resendIn = otp['resend_in'] is int ? otp['resend_in'] as int : 60;
    return (_apply(response), resendIn);
  }

  Future<SellerVerificationState> verifyCode(String code) async =>
      _apply(await _api.post('$_base/mobile/verify/', body: {'code': code}));

  static Map<String, dynamic>? _result(dynamic response) =>
      response is Map && response['result'] is Map ? Map<String, dynamic>.from(response['result']) : null;
}

/// A message safe to show for a failed verification request.
///
/// The backend's `detail` is already written for sellers. Validation errors
/// arrive per field (`{"document_front": ["..."]}`); only the sentence is
/// shown, never the field name, a provider error or a stack trace.
String verificationErrorMessage(Object error) {
  if (error is NetworkException) return error.message;
  if (error is ApiException) {
    final data = error.data;
    if (data is Map) {
      final detail = data['detail'];
      if (detail is String && detail.isNotEmpty) return detail;
      for (final value in data.values) {
        final text = value is List && value.isNotEmpty ? value.first : value;
        if (text is String && text.isNotEmpty) return text;
      }
    }
    if (error.statusCode == 429) return 'Too many tries. Please wait a while and try again.';
    if ((error.statusCode ?? 0) >= 500) {
      return 'The verification service is busy. Please try again in a few minutes.';
    }
  }
  return 'Something went wrong. Please try again.';
}

/// The backend's `error_code`, when there is one.
String? verificationErrorCode(Object error) => error is ApiException ? error.errorCode : null;

/// Seconds the backend asks to wait (`retry_after`, e.g. a resend cooldown).
int? verificationRetryAfter(Object error) {
  if (error is ApiException && error.data is Map) {
    final value = (error.data as Map)['retry_after'];
    if (value is int) return value;
  }
  return null;
}
