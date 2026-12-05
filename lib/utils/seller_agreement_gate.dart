import 'package:flutter/material.dart';

import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/theme/app_colors.dart';
import 'package:bagsak_ani/theme/app_tokens.dart';

import '../screens/seller/seller_agreement_screen.dart';
import '../services/api_service.dart';
import '../services/seller_finance_service.dart';

/// Sends a seller to the Seller Agreement before a selling action.
///
/// The server is the real gate: every selling endpoint refuses with
/// `SELLER_AGREEMENT_REQUIRED` until the current version is accepted. This
/// only saves the seller a refused request and explains what to do.
class SellerAgreementGate {
  const SellerAgreementGate._();

  static bool isRequiredError(Object? error) =>
      error is ApiException && error.errorCode == SellerFinanceService.agreementRequiredCode;

  /// Opens the agreement screen; true when the seller accepted it there.
  static Future<bool> open(BuildContext context) async {
    final accepted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const SellerAgreementScreen()),
    );
    return accepted == true;
  }

  /// Explains why the agreement is needed and offers to open it.
  static Future<bool> prompt(BuildContext context) async {
    final read = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
        title: Text(l10n.agreementRequiredTitle,
            style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.primaryGreen)),
        content: Text(l10n.agreementRequiredMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.notNow, style: TextStyle(color: AppColors.secondaryText)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.agreementReadNow),
          ),
        ],
      ),
    );
    if (read != true || !context.mounted) return false;
    return open(context);
  }

  /// True when the seller may go ahead. Asks first when the current
  /// agreement is not accepted; a failed status check lets the action
  /// continue and the server decides.
  static Future<bool> ensureAccepted(BuildContext context, {SellerFinanceService? service}) async {
    try {
      final status = await (service ?? sellerFinanceService).agreementStatus();
      if (!status.acceptanceRequired) return true;
    } catch (_) {
      return true;
    }
    if (!context.mounted) return false;
    return prompt(context);
  }

  /// For a catch block: when [error] is the agreement refusal, explain it
  /// and offer the agreement. Returns whether it was handled.
  static Future<bool> handleError(BuildContext context, Object error) async {
    if (!isRequiredError(error)) return false;
    await prompt(context);
    return true;
  }
}
