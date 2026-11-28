import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_service.dart';
import '../theme/app_colors.dart';
import 'app_snackbar.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// The GCash account a subscription payment is sent to: name, number with a
/// large Copy button, the admin-uploaded QR code and the admin's own
/// instructions. Every value comes from the backend — none is built into
/// the app — so a changed account needs no app update.
class GCashAccountCard extends StatelessWidget {
  final String accountName;
  final String accountNumber;
  final String? qrUrl;
  final String? instructions;
  final String provider;

  const GCashAccountCard({
    super.key,
    required this.accountName,
    required this.accountNumber,
    this.qrUrl,
    this.instructions,
    this.provider = 'GCash',
  });

  /// A local-development backend answers with `/media/...`; production
  /// storage already gives a full URL.
  static String resolveUrl(String url) {
    if (url.startsWith('http://') || url.startsWith('https://')) return url;
    final base = ApiService.baseUrl.endsWith('/')
        ? ApiService.baseUrl.substring(0, ApiService.baseUrl.length - 1)
        : ApiService.baseUrl;
    return url.startsWith('/') ? '$base$url' : '$base/$url';
  }

  Future<void> _copyNumber(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: accountNumber));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(
        content: Text(l10n.numberCopied(provider)),
        backgroundColor: AppColors.primaryGreen,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final qr = qrUrl;
    return Container(
      width: double.infinity,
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
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: AppColors.elevatedSurface,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Icon(Icons.account_balance_wallet_outlined, color: AppColors.primaryGreen, size: 21),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.accountName(provider), style: context.text.bodySmall),
                    Text(
                      accountName,
                      style: context.text.titleMedium,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          Text(l10n.number(provider), style: context.text.bodySmall),
          SelectableText(
            accountNumber,
            style: TextStyle(
              fontSize: AppTextSize.headline,
              fontWeight: FontWeight.w800,
              letterSpacing: 1,
              color: AppColors.primaryGreen,
            ),
          ),
          const SizedBox(height: AppSpace.md),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _copyNumber(context),
              icon: Icon(Icons.copy_rounded, color: AppColors.primaryGreen),
              label: Text(
                l10n.copyNumber(provider),
                style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700, color: AppColors.primaryGreen),
              ),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: AppColors.primaryGreen, width: 1.2),
              ),
            ),
          ),
          if (qr != null) ...[
            const SizedBox(height: AppSpace.lg),
            Text(l10n.orScanThisQrCodeIn(provider),
                style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w600, color: AppColors.primaryText)),
            const SizedBox(height: AppSpace.sm),
            Center(
              child: Container(
                padding: const EdgeInsets.all(AppSpace.sm),
                decoration: BoxDecoration(
                  // White on purpose, in dark mode too: scanners need the contrast.
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  border: Border.all(color: AppColors.border),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 240, maxHeight: 240),
                  child: Image.network(
                    resolveUrl(qr),
                    fit: BoxFit.contain,
                    semanticLabel: l10n.qrCode(provider),
                    loadingBuilder: (context, child, progress) => progress == null
                        ? child
                        : const SizedBox(
                            width: 200,
                            height: 200,
                            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                          ),
                    errorBuilder: (context, error, stack) => SizedBox(
                      width: 200,
                      height: 80,
                      child: Center(
                        child: Text(
                          l10n.qrCodeCouldNotBeLoaded,
                          textAlign: TextAlign.center,
                          style: context.text.bodySmall,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
          if (instructions != null) ...[
            const SizedBox(height: AppSpace.md),
            Text(instructions!, style: TextStyle(fontSize: AppTextSize.body, color: AppColors.primaryText, height: 1.4)),
          ],
        ],
      ),
    );
  }
}
