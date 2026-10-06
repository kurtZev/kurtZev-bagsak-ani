import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../services/auth_provider.dart';
import '../../../services/seller_verification_service.dart';
import '../../auth/phone_verification_screen.dart';
import 'verification_result_screen.dart';
import 'verification_widgets.dart';

/// The seller's mobile number, confirmed with Firebase Phone Authentication
/// (Firebase texts and checks the code). Off for now: the backend only asks
/// for it when SELLER_VERIFICATION_MOBILE_STEP is on, so it has no step number.
///
/// Django saves the number it reads from the verified Firebase ID token;
/// this step then uses that saved number. A correct code shows the seller
/// can receive texts on the number. It does not prove who owns the SIM or
/// the ID, and the screen says so.
class MobileVerificationScreen extends StatelessWidget {
  final VerificationFlow flow;
  final SellerVerificationState state;

  const MobileVerificationScreen({super.key, required this.flow, required this.state});

  static AuthProvider? _auth(BuildContext context) {
    try {
      return Provider.of<AuthProvider>(context, listen: false);
    } on ProviderNotFoundException {
      return null;
    }
  }

  Future<String?> _useVerifiedNumber(BuildContext context) async {
    try {
      final next = await flow.service.confirmMobile();
      if (!context.mounted) return null;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => screenForCurrentStep(next, flow) ?? VerificationResultScreen(state: next),
        ),
      );
      return null;
    } catch (e) {
      final code = verificationErrorCode(e);
      if (context.mounted &&
          (code == 'UNDER_REVIEW' || code == 'ALREADY_VERIFIED' || code == 'NOT_STARTED' ||
              code == 'VERIFICATION_REJECTED' || code == 'WRONG_STEP')) {
        Navigator.pop(context);
        return null;
      }
      return verificationErrorMessage(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = _auth(context);
    return PhoneVerificationScreen(
      title: 'Mobile number',
      initialNumber: auth?.phone,
      verifiedNumber: auth != null && auth.phoneVerified ? auth.phone : null,
      createController: flow.phoneController,
      onVerified: (context, _) => _useVerifiedNumber(context),
      footer: const VerificationNotice(
        icon: Icons.info_outline_rounded,
        title: 'What this confirms',
        message: 'A correct code shows you can receive texts on this number. It does not prove who owns '
            'the SIM or your ID. Your identity is confirmed by the ID and selfie checks and an admin review.',
      ),
    );
  }
}
