import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_info.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_snackbar.dart';
import '../auth/login_screen.dart';
import 'policies_screen.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// Settings -> Delete account. Explains what is deleted and what is kept,
/// then deletes the account on the server (accounts.deletion) after the user
/// re-enters their password, ticks the confirmation and confirms once more.
/// The lists below describe exactly what the backend does.
class DeleteAccountScreen extends StatefulWidget {
  const DeleteAccountScreen({super.key});

  static List<String> get deleted => [
    l10n.yourNameEmailAddressPhoneNumber,
    l10n.yourPasswordAndSignInSo,
    l10n.savedAddressesCartLocationSavedPayment,
    l10n.sellersShopDetailsShopPhotosStore,
    l10n.anyPendingSubscriptionRequestIsCancelled,
  ];

  static List<String> get kept => [
    l10n.pastOrdersItemsAmountsDatesStatus,
    l10n.reviewsAndChatMessagesYouSent,
    l10n.subscriptionRequestsAndGcashPaymentRecords,
    l10n.aRecordThatYourEmailUsed,
    l10n.sellersTheResultOfIdentityChecks,
  ];

  @override
  State<DeleteAccountScreen> createState() => _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends State<DeleteAccountScreen> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();

  Map<String, dynamic>? _status;
  Object? _loadError;
  bool _understood = false;
  bool _obscure = true;
  bool _deleting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loadError = null;
      _status = null;
    });
    try {
      final status = await context.read<AuthProvider>().accountDeletionStatus();
      if (mounted) setState(() => _status = status);
    } catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  static String _messageFor(Object e) {
    if (e is NetworkException) return l10n.unableToConnectPleaseCheckYour2;
    if (e is ApiException) {
      if (e.statusCode == 429) return l10n.tooManyAttemptsPleaseWaitA2;
      return e.message;
    }
    return l10n.somethingWentWrongPleaseTryAgain;
  }

  Future<void> _submit() async {
    if (_deleting) return;
    setState(() => _error = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (!_understood) {
      setState(() => _error = l10n.pleaseTickTheBoxToConfirm);
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.deleteYourAccount),
        content: Text(l10n.yourAccountWillBeDeletedPermanently),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.keepAccount),
          ),
          TextButton(
            key: const ValueKey('delete-account-confirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _deleting = true);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await context.read<AuthProvider>().deleteAccount(password: _password.text);
      navigator.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (_) => false,
      );
      messenger.showAppSnackBar(
        SnackBar(
          content: Text(l10n.yourAccountHasBeenDeleted),
          backgroundColor: AppColors.primaryGreen,
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _error = _messageFor(e));
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Column(
              children: [
                Container(
                  color: AppColors.surface,
                  padding: const EdgeInsets.fromLTRB(AppSpace.xs, AppSpace.sm, AppSpace.lg, AppSpace.sm),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.maybePop(context),
                        icon: Icon(Icons.arrow_back_rounded, color: AppColors.primaryGreen, size: 26),
                        tooltip: l10n.back,
                      ),
                      const SizedBox(width: AppSpace.xxs),
                      Expanded(
                        child: Text(
                          l10n.deleteAccount,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
                    children: [
                      _warning(),
                      const SizedBox(height: AppSpace.lg),
                      _list(l10n.whatWillBeDeleted, DeleteAccountScreen.deleted, Icons.delete_outline),
                      const SizedBox(height: AppSpace.lg),
                      _list(l10n.whatWeKeep, DeleteAccountScreen.kept, Icons.inventory_2_outlined),
                      const SizedBox(height: AppSpace.sm),
                      _note(
                        l10n.theseRecordsAreKeptOnlyFor(AppInfo.privacyEmail),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const PoliciesScreen(initialSectionId: PolicySectionId.accountData),
                            ),
                          ),
                          child: Text(l10n.readAccountDataRights),
                        ),
                      ),
                      const SizedBox(height: AppSpace.md),
                      _action(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _warning() {
    return Container(
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.warningSoft,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, color: AppColors.warning, size: 22),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Text(
              l10n.deletingYourAccountIsPermanentIt,
              style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.body, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }

  Widget _list(String title, List<String> items, IconData icon) {
    return Container(
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: AppColors.primaryGreen, size: 22),
              const SizedBox(width: AppSpace.sm),
              Expanded(child: Text(title, style: context.text.titleMedium)),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpace.sm, right: AppSpace.md, left: AppSpace.xxs),
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(color: AppColors.primaryGreen, shape: BoxShape.circle),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      item,
                      style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.body, height: 1.45),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _note(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
      child: Text(text, style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body, height: 1.4)),
    );
  }

  /// Loading, error, blocked (e.g. orders in progress) or the form.
  Widget _action() {
    if (_loadError != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_messageFor(_loadError!), style: TextStyle(color: AppColors.error, fontSize: AppTextSize.body)),
          const SizedBox(height: AppSpace.sm),
          OutlinedButton(onPressed: _load, child: Text(l10n.tryAgain2)),
        ],
      );
    }
    final status = _status;
    if (status == null) {
      return const Center(
        child: Padding(padding: EdgeInsets.all(AppSpace.lg), child: CircularProgressIndicator()),
      );
    }
    if (status['can_delete'] != true) {
      return Container(
        key: const ValueKey('delete-account-blocked'),
        padding: const EdgeInsets.all(AppSpace.md),
        decoration: BoxDecoration(
          color: AppColors.elevatedSurface,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline, color: AppColors.primaryGreen, size: 20),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Text(
                status['reason']?.toString() ?? l10n.yourAccountCannotBeDeletedRight,
                style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.body, height: 1.45),
              ),
            ),
          ],
        ),
      );
    }

    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            key: const ValueKey('delete-account-password'),
            controller: _password,
            obscureText: _obscure,
            enabled: !_deleting,
            autofillHints: const [AutofillHints.password],
            decoration: InputDecoration(
              labelText: l10n.enterYourPasswordToConfirm,
              prefixIcon: Icon(Icons.lock_outline, color: AppColors.primaryGreen),
              suffixIcon: IconButton(
                tooltip: _obscure ? l10n.showPassword : l10n.hidePassword,
                icon: Icon(
                  _obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                  color: AppColors.primaryGreen,
                ),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
              filled: true,
              fillColor: AppColors.inputBackground,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
            ),
            validator: (v) => (v == null || v.isEmpty) ? l10n.pleaseEnterYourPassword2 : null,
          ),
          const SizedBox(height: AppSpace.sm),
          CheckboxListTile(
            key: const ValueKey('delete-account-understood'),
            value: _understood,
            onChanged: _deleting ? null : (v) => setState(() => _understood = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              l10n.iUnderstandThatMyAccountWill,
              style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.body),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpace.xs),
            Text(_error!, style: TextStyle(color: AppColors.error, fontSize: AppTextSize.body)),
          ],
          const SizedBox(height: AppSpace.md),
          ElevatedButton.icon(
            key: const ValueKey('delete-account-submit'),
            onPressed: _deleting ? null : _submit,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: AppColors.onPrimary,
              minimumSize: const Size.fromHeight(52),
            ),
            icon: _deleting
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onPrimary),
                  )
                : const Icon(Icons.delete_forever_outlined),
            label: Text(l10n.deleteMyAccount),
          ),
        ],
      ),
    );
  }
}
