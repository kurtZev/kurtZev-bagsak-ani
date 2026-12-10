import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../localization/l10n.dart';
import '../screens/profile/policies_screen.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';

/// "By continuing, you confirm you are 18 or older and agree to the Terms and
/// the Privacy Policy." Shown once under the title of every screen that can
/// create an account (sign-up and log in, which both offer Google). It is the
/// age confirmation the app sends as `adult_confirmed` (owner 2026-12-10: no
/// date of birth at sign-up).
class AdultTermsLine extends StatefulWidget {
  const AdultTermsLine({super.key});

  @override
  State<AdultTermsLine> createState() => _AdultTermsLineState();
}

class _AdultTermsLineState extends State<AdultTermsLine> {
  late final TapGestureRecognizer _terms = TapGestureRecognizer()..onTap = () => _open(PolicySectionId.terms);
  late final TapGestureRecognizer _privacy = TapGestureRecognizer()..onTap = () => _open(PolicySectionId.privacy);

  void _open(String section) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => PoliciesScreen(initialSectionId: section)));
  }

  @override
  void dispose() {
    _terms.dispose();
    _privacy.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = TextStyle(fontSize: AppTextSize.small, color: AppColors.secondaryText, height: 1.4);
    final link = base.copyWith(color: AppColors.primaryGreen, fontWeight: FontWeight.w700, decoration: TextDecoration.underline);
    return Text.rich(
      key: const ValueKey('adult-terms-line'),
      TextSpan(style: base, children: [
        TextSpan(text: l10n.adultTermsLead),
        TextSpan(text: l10n.adultTermsTerms, style: link, recognizer: _terms),
        TextSpan(text: l10n.adultTermsAnd),
        TextSpan(text: l10n.adultTermsPrivacy, style: link, recognizer: _privacy),
        TextSpan(text: l10n.adultTermsEnd),
      ]),
      textAlign: TextAlign.center,
    );
  }
}
