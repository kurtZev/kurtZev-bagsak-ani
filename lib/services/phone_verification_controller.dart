import 'dart:async';
import 'dart:math' as math;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../utils/ph_mobile.dart';
import 'api_service.dart';
import 'firebase_auth_service.dart';

/// Sends the Firebase ID token to Django and returns the phone number Django
/// read from it (`+639...`). See [AuthProvider.confirmFirebasePhone].
typedef ConfirmPhoneWithServer = Future<String> Function(String idToken);

enum PhoneCodeRequest {
  /// Firebase texted a code; show the code screen.
  codeSent,

  /// Android confirmed the number by itself; nothing to type.
  verified,

  /// Nothing was sent; [PhoneVerificationController.error] says why.
  failed,
}

/// One phone-number verification with Firebase Phone Authentication:
/// request a code, check it, then let Django record the number.
///
/// The verification ID and resend token live only in this object, in memory,
/// for as long as the screens using it are open. They and the SMS code are
/// never stored, logged or sent to BagsakAni.
class PhoneVerificationController extends ChangeNotifier {
  PhoneVerificationController({
    required this.confirmWithServer,
    FirebaseAuthService? firebaseAuth,
  }) : _firebase = firebaseAuth ?? firebaseAuthService;

  final ConfirmPhoneWithServer confirmWithServer;
  final FirebaseAuthService _firebase;

  /// Seconds before each further code may be requested: the wait grows
  /// with every resend.
  static const List<int> resendDelays = [30, 60, 120];

  /// Codes per number while the screens are open (the first one plus
  /// resends). Firebase applies its own limits as well.
  static const int maxCodeRequests = 4;

  /// How long to hold the resend button after Firebase reports throttling.
  static const int throttledDelay = 120;

  static final RegExp _sixDigits = RegExp(r'^\d{6}$');

  String? _phoneNumber;
  String? _verificationId;
  int? _resendToken;
  int _codesSent = 0;
  int _resendIn = 0;
  Timer? _timer;
  bool _sending = false;
  bool _verifying = false;
  // Linked in Firebase, but Django has not recorded it yet (e.g. offline).
  bool _linkedNotConfirmed = false;
  String? _error;
  String? _verifiedNumber;
  bool _disposed = false;

  /// The number being verified, `+639XXXXXXXXX`.
  String? get phoneNumber => _phoneNumber;
  String get maskedNumber => maskPhMobile(_phoneNumber);
  bool get isSending => _sending;
  bool get isVerifying => _verifying;
  bool get isBusy => _sending || _verifying;
  String? get error => _error;
  int get resendIn => _resendIn;
  bool get hasCode => _verificationId != null;

  /// Set once Django recorded the number Firebase verified.
  String? get verifiedNumber => _verifiedNumber;
  bool get isVerified => _verifiedNumber != null;

  bool get resendLimitReached => _codesSent >= maxCodeRequests;
  bool get canResend => !isBusy && !isVerified && _resendIn == 0 && !resendLimitReached && _phoneNumber != null;

  void clearError() {
    if (_error == null) return;
    _error = null;
    _notify();
  }

  /// Requests a code for [input] (any accepted spelling of a Philippine
  /// mobile number).
  Future<PhoneCodeRequest> sendCode(String input) async {
    final number = normalizePhMobile(input);
    if (number == null) {
      _error = invalidPhMobileMessage;
      _notify();
      return PhoneCodeRequest.failed;
    }
    if (isBusy) return PhoneCodeRequest.failed;
    if (number != _phoneNumber) {
      // A different number starts over; the same one keeps its wait.
      _phoneNumber = number;
      _verificationId = null;
      _resendToken = null;
      _codesSent = 0;
      _linkedNotConfirmed = false;
      _stopCountdown();
    }
    if (_resendIn > 0) {
      // Same number, code just sent: reuse it instead of sending another.
      if (_verificationId != null) return PhoneCodeRequest.codeSent;
      _error = 'Please wait $_resendIn seconds before asking for another code.';
      _notify();
      return PhoneCodeRequest.failed;
    }
    return _request();
  }

  /// A new code for the same number, once the countdown has finished.
  Future<PhoneCodeRequest> resendCode() async {
    if (!canResend) {
      if (resendLimitReached) {
        _error = 'You have asked for several codes. Please wait a while and try again later.';
        _notify();
      }
      return PhoneCodeRequest.failed;
    }
    return _request();
  }

  Future<PhoneCodeRequest> _request() {
    if (resendLimitReached) {
      _error = 'You have asked for several codes. Please wait a while and try again later.';
      _notify();
      return Future.value(PhoneCodeRequest.failed);
    }
    _sending = true;
    _error = null;
    _notify();

    final result = Completer<PhoneCodeRequest>();
    void finish(PhoneCodeRequest value) {
      if (!result.isCompleted) result.complete(value);
    }

    _firebase.verifyPhoneNumber(
      phoneNumber: _phoneNumber!,
      forceResendingToken: _resendToken,
      onCodeSent: (verificationId, resendToken) {
        _verificationId = verificationId;
        _resendToken = resendToken;
        _codesSent++;
        _sending = false;
        _startCountdown(resendDelays[math.min(_codesSent - 1, resendDelays.length - 1)]);
        _notify();
        finish(PhoneCodeRequest.codeSent);
      },
      onAutoVerified: (credential) async {
        // Android read the SMS (or skipped it): finish without typing.
        _sending = false;
        final ok = await _complete(credential);
        finish(ok ? PhoneCodeRequest.verified : PhoneCodeRequest.failed);
      },
      onFailed: (e) {
        _sending = false;
        _error = e.message;
        if (e.code == 'too-many-requests' || e.code == 'quota-exceeded') {
          _startCountdown(math.max(_resendIn, throttledDelay));
        }
        _notify();
        finish(PhoneCodeRequest.failed);
      },
    );
    return result.future;
  }

  /// Checks the 6-digit [code] the user typed.
  Future<bool> verifyCode(String code) async {
    final trimmed = code.trim();
    if (_linkedNotConfirmed) return _confirmLinked();
    if (!_sixDigits.hasMatch(trimmed)) {
      _error = 'Please enter the 6-digit code.';
      _notify();
      return false;
    }
    final verificationId = _verificationId;
    if (verificationId == null) {
      _error = 'Please request a new code.';
      _notify();
      return false;
    }
    return _complete(PhoneAuthProvider.credential(verificationId: verificationId, smsCode: trimmed));
  }

  Future<bool> _complete(PhoneAuthCredential credential) async {
    if (isVerified) return true;
    if (_verifying) return false;
    _verifying = true;
    _error = null;
    _notify();
    try {
      final idToken = await _firebase.linkPhoneCredential(credential);
      _linkedNotConfirmed = true;
      return await _confirm(idToken);
    } on FirebaseAuthServiceException catch (e) {
      _error = e.message;
      if (e.code == 'session-expired' || e.code == 'code-expired' || e.code == 'invalid-verification-id') {
        // This code can no longer be used: allow a new one straight away.
        _verificationId = null;
        _stopCountdown();
      }
      return false;
    } finally {
      _verifying = false;
      _notify();
    }
  }

  /// Firebase already has the number; only Django still has to record it.
  Future<bool> _confirmLinked() async {
    if (_verifying) return false;
    _verifying = true;
    _error = null;
    _notify();
    try {
      return await _confirm(await _firebase.freshIdTokenForPhone());
    } on FirebaseAuthServiceException catch (e) {
      _error = e.message;
      return false;
    } finally {
      _verifying = false;
      _notify();
    }
  }

  Future<bool> _confirm(String idToken) async {
    try {
      _verifiedNumber = await confirmWithServer(idToken);
      _linkedNotConfirmed = false;
      _verificationId = null;
      _stopCountdown();
      return true;
    } on NetworkException {
      _error = 'Unable to connect. Please check your internet connection and tap Verify Code again.';
    } on ApiException catch (e) {
      _error = e.message.trim().isNotEmpty ? e.message : 'We could not verify your phone number. Please try again.';
    } catch (_) {
      _error = 'We could not verify your phone number. Please try again.';
    }
    return false;
  }

  void _startCountdown(int seconds) {
    _timer?.cancel();
    _resendIn = seconds;
    if (seconds <= 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _resendIn = math.max(0, _resendIn - 1);
      if (_resendIn == 0) timer.cancel();
      _notify();
    });
  }

  /// Ends the resend countdown at once, as if its time had passed.
  @visibleForTesting
  void debugSkipCountdown() {
    _stopCountdown();
    _notify();
  }

  void _stopCountdown() {
    _timer?.cancel();
    _timer = null;
    _resendIn = 0;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
