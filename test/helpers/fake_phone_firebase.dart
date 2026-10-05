import 'package:bagsak_ani/services/firebase_auth_service.dart';
import 'package:bagsak_ani/services/phone_verification_controller.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for Firebase Phone Authentication: no SMS, no network.
///
/// Every request "texts" [correctCode]; queue a Firebase error code in
/// [sendErrors] to fail the next request instead. [autoVerify] makes the
/// next request confirm the number by itself, like Android can.
class FakePhoneFirebase extends Fake implements FirebaseAuthService {
  String correctCode = '123456';
  final List<String> sendErrors = [];
  final List<String> linkErrors = [];
  bool autoVerify = false;

  final List<String> requestedNumbers = [];
  final List<int?> resendTokens = [];
  final List<String?> checkedCodes = [];
  int linked = 0;
  int freshTokens = 0;

  void Function(PhoneAuthCredential credential)? _lastAutoVerified;

  /// Android reading the SMS later, while the code screen is open.
  void deliverAutoVerification() =>
      _lastAutoVerified?.call(PhoneAuthProvider.credential(verificationId: 'vid-auto', smsCode: correctCode));

  @override
  Future<void> verifyPhoneNumber({
    required String phoneNumber,
    int? forceResendingToken,
    Duration timeout = const Duration(seconds: 60),
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(PhoneAuthCredential credential) onAutoVerified,
    required void Function(FirebaseAuthServiceException error) onFailed,
  }) async {
    requestedNumbers.add(phoneNumber);
    resendTokens.add(forceResendingToken);
    _lastAutoVerified = onAutoVerified;
    if (sendErrors.isNotEmpty) {
      final code = sendErrors.removeAt(0);
      onFailed(FirebaseAuthServiceException(
        FirebaseAuthService.phoneMessageForCode(code, sending: true),
        code: code,
      ));
      return;
    }
    if (autoVerify) {
      autoVerify = false;
      onAutoVerified(PhoneAuthProvider.credential(verificationId: 'vid-auto', smsCode: correctCode));
      return;
    }
    onCodeSent('vid-${requestedNumbers.length}', requestedNumbers.length);
  }

  @override
  Future<String> linkPhoneCredential(PhoneAuthCredential credential) async {
    checkedCodes.add(credential.smsCode);
    if (linkErrors.isNotEmpty) {
      final code = linkErrors.removeAt(0);
      throw FirebaseAuthServiceException(FirebaseAuthService.phoneMessageForCode(code), code: code);
    }
    if (credential.smsCode != correctCode) {
      throw FirebaseAuthServiceException(
        FirebaseAuthService.phoneMessageForCode('invalid-verification-code'),
        code: 'invalid-verification-code',
      );
    }
    linked++;
    return 'firebase-id-token';
  }

  @override
  Future<String> freshIdTokenForPhone() async {
    freshTokens++;
    return 'firebase-id-token-fresh';
  }
}

/// A controller using [firebase]; [server] stands in for Django and gets
/// the ID token (throw from it to simulate a backend refusal).
PhoneVerificationController fakePhoneController(
  FakePhoneFirebase firebase, {
  List<String>? tokensSentToServer,
  Future<String> Function(String idToken)? server,
}) =>
    PhoneVerificationController(
      firebaseAuth: firebase,
      confirmWithServer: server ??
          (idToken) async {
            tokensSentToServer?.add(idToken);
            return '+639171234567';
          },
    );
