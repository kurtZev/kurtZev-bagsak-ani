import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'buyer_onboarding_screen.dart';
import 'login_screen.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../widgets/adult_terms_line.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/bagsakani_logo.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/error_text.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// First sign-in with Google when Google gave no name (rare): the BagsakAni
/// account is made here, once. Only the name is asked; everyone starts as a
/// buyer and the 18+ line is the age confirmation (owner 2026-12-10).
class FinishProfileScreen extends StatefulWidget {
  const FinishProfileScreen({super.key});

  @override
  State<FinishProfileScreen> createState() => _FinishProfileScreenState();
}

class _FinishProfileScreenState extends State<FinishProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final auth = context.read<AuthProvider>();
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      await auth.completeProfile(name: _nameController.text.trim());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(l10n.accountCreatedWelcomeToBagsakani),
          backgroundColor: AppColors.primaryGreen,
        ),
      );
      Navigator.of(context).pushAndRemoveUntil(
        FadeScalePageRoute(builder: (_) => const BuyerOnboardingScreen(fromSignup: true)),
        (route) => false,
      );
    } catch (e) {
      if (!mounted) return;
      final message = e is NetworkException
          ? l10n.networkErrorPleaseCheckYourConnection
          : friendlyError(e, l10n.couldNotCreateYourAccountPlease);
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(content: Text(message), backgroundColor: AppColors.error),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _useAnotherAccount() async {
    final navigator = Navigator.of(context);
    await context.read<AuthProvider>().cancelProfile();
    navigator.pushAndRemoveUntil(
      FadeScalePageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.xxl, AppSpace.xl, AppSpace.xl),
              child: _form(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _form() {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Center(child: BagsakAniLogo(height: 72, fallbackIcon: Icons.person_add)),
          const SizedBox(height: AppSpace.lg),
          Text(
            l10n.finishYourProfile,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: AppTextSize.headline,
              fontWeight: FontWeight.w800,
              color: AppColors.primaryGreen,
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          const AdultTermsLine(),
          const SizedBox(height: AppSpace.xl),
          TextFormField(
            key: const ValueKey('finish-profile-name'),
            controller: _nameController,
            enabled: !_saving,
            textCapitalization: TextCapitalization.words,
            style: TextStyle(color: AppColors.primaryText),
            decoration: InputDecoration(
              labelText: l10n.name,
              prefixIcon: Icon(Icons.person_outline, color: AppColors.primaryGreen),
            ),
            validator: (value) {
              final name = value?.trim() ?? '';
              if (name.isEmpty) return l10n.pleaseEnterYourName;
              if (name.length < 2) return l10n.nameMustBeAtLeast2;
              return null;
            },
          ),
          const SizedBox(height: AppSpace.xl),
          PressScale(
            child: ElevatedButton(
              key: const Key('finish_profile_save'),
              onPressed: _saving ? null : _save,
              style: ElevatedButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
              ),
              child: _saving
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(
                      l10n.saveAndContinue,
                      style: const TextStyle(fontSize: AppTextSize.title, fontWeight: FontWeight.w700),
                    ),
            ),
          ),
          const SizedBox(height: AppSpace.md),
          TextButton(
            onPressed: _saving ? null : _useAnotherAccount,
            child: Text(l10n.useAnotherAccount, style: const TextStyle(fontSize: AppTextSize.bodyLarge)),
          ),
        ],
      ),
    );
  }
}
