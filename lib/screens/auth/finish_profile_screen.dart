import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'login_screen.dart';
import 'post_auth_navigation.dart';
import 'register_screen.dart' show AccountTypeSelector;
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../utils/age_gate.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/bagsakani_logo.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/error_text.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// First sign-in with Google (or an account whose sign-up details were
/// lost): the BagsakAni account is made here, once. Asks only what the
/// server said is missing -- name, birth date, Buyer or Seller.
class FinishProfileScreen extends StatefulWidget {
  const FinishProfileScreen({super.key});

  @override
  State<FinishProfileScreen> createState() => _FinishProfileScreenState();
}

class _FinishProfileScreenState extends State<FinishProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _birthDateController = TextEditingController();
  String _role = AccountRole.buyer;
  bool _saving = false;
  bool _ageBlocked = false;

  DateTime? get _birthDate => AgeGate.parseApiDate(_birthDateController.text);

  @override
  void initState() {
    super.initState();
    AgeGate.isBlocked().then((blocked) {
      if (blocked && mounted) setState(() => _ageBlocked = true);
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _birthDateController.dispose();
    super.dispose();
  }

  bool _asks(AuthProvider auth, String field) =>
      auth.missingProfile.isEmpty || auth.missingProfile.contains(field);

  Future<void> _pickBirthDate() async {
    final today = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _birthDate ?? DateTime(today.year - 25),
      firstDate: DateTime(1900),
      lastDate: today,
      initialDatePickerMode: DatePickerMode.year,
      helpText: l10n.dateOfBirth,
    );
    if (picked == null || !mounted) return;
    setState(() => _birthDateController.text = AgeGate.apiDate(picked));
  }

  Future<void> _save() async {
    if (_saving || _ageBlocked) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final auth = context.read<AuthProvider>();
    final birthDate = _birthDate;
    if (_asks(auth, 'birth_date') && birthDate != null && !AgeGate.isOldEnough(birthDate, DateTime.now())) {
      await AgeGate.block();
      await auth.cancelProfile();
      if (mounted) setState(() => _ageBlocked = true);
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      await auth.completeProfile(
        name: _nameController.text.trim(),
        birthDate: birthDate == null ? '' : AgeGate.apiDate(birthDate),
        role: _role,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(
            _role == AccountRole.seller ? l10n.accountCreatedNextSetUpYour : l10n.accountCreatedWelcomeToBagsakani,
          ),
          backgroundColor: AppColors.primaryGreen,
        ),
      );
      openAccountHome(Navigator.of(context), auth);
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
    final auth = context.watch<AuthProvider>();
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.xxl, AppSpace.xl, AppSpace.xl),
              child: _ageBlocked ? _ageBlockedView() : _form(auth),
            ),
          ),
        ),
      ),
    );
  }

  Widget _form(AuthProvider auth) {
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
          Text(
            l10n.finishYourProfileHint,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppTextSize.bodyLarge, height: 1.4, color: AppColors.primaryText),
          ),
          const SizedBox(height: AppSpace.xl),
          if (_asks(auth, 'role')) ...[
            AccountTypeSelector(
              selected: _role,
              enabled: !_saving,
              onChanged: (role) => setState(() => _role = role),
            ),
            const SizedBox(height: AppSpace.xl),
          ],
          if (_asks(auth, 'name')) ...[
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
            const SizedBox(height: AppSpace.lg),
          ],
          if (_asks(auth, 'birth_date')) ...[
            TextFormField(
              key: const ValueKey('finish-profile-birth-date'),
              controller: _birthDateController,
              enabled: !_saving,
              keyboardType: TextInputType.datetime,
              style: TextStyle(color: AppColors.primaryText),
              decoration: InputDecoration(
                labelText: l10n.dateOfBirth,
                hintText: 'YYYY-MM-DD',
                prefixIcon: Icon(Icons.cake_outlined, color: AppColors.primaryGreen),
                suffixIcon: IconButton(
                  tooltip: l10n.pickDateOfBirth,
                  onPressed: _saving ? null : _pickBirthDate,
                  icon: Icon(Icons.calendar_month_outlined, color: AppColors.primaryGreen),
                ),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) return l10n.pleaseEnterYourDateOfBirth;
                final date = _birthDate;
                if (date == null || date.isAfter(DateTime.now()) || date.year < 1900) {
                  return l10n.enterAValidDateAsYyyy;
                }
                return null;
              },
            ),
            const SizedBox(height: AppSpace.xl),
          ],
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

  Widget _ageBlockedView() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: AppSpace.xl),
        Icon(Icons.no_accounts_outlined, size: 56, color: AppColors.primaryGreen),
        const SizedBox(height: AppSpace.lg),
        Text(
          l10n.youCanTCreateAnAccount,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: AppTextSize.headline, fontWeight: FontWeight.w700, color: AppColors.primaryText),
        ),
        const SizedBox(height: AppSpace.md),
        Text(l10n.bagsakaniAccountsAreOnlyAvailableTo, textAlign: TextAlign.center),
        const SizedBox(height: AppSpace.xl),
        OutlinedButton(
          onPressed: _useAnotherAccount,
          child: Text(l10n.backToLogIn),
        ),
      ],
    );
  }
}
