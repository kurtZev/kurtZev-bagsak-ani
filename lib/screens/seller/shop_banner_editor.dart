import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../services/auth_provider.dart';
import '../../services/subscription_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_tokens.dart';
import '../../utils/image_picking.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/shop_profile_header.dart';
import '../../widgets/subscription_widgets.dart';
import 'subscription_screen.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// The store banner is part of store customization (Pro and Premium). The
/// backend enforces this on every write; the app only explains it up front.
bool get canEditShopBanner =>
    subscriptionService.hasFeature(PlanFeature.storeCustomization);

/// Lets the signed-in seller add, replace or remove their store banner.
///
/// Every change goes through [AuthProvider] to PATCH /api/sellers/me/, so the
/// seller's cached profile — and every screen watching it — shows the
/// server's banner afterwards. [onBusy] brackets the upload or removal so the
/// caller can show progress on the banner itself.
Future<void> showShopBannerOptions(
  BuildContext context, {
  required ValueChanged<bool> onBusy,
}) async {
  final auth = context.read<AuthProvider>();
  final hasBanner = auth.shopBannerUrl.isNotEmpty;

  if (!canEditShopBanner) {
    await _showLockedBanner(context, hasBanner: hasBanner);
    return;
  }

  final choice = await showModalBottomSheet<_BannerChoice>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, AppSpace.sm),
            child: Text(l10n.storeBanner, style: sheetContext.text.titleLarge),
          ),
          _SheetTile(
            icon: Icons.photo_library_outlined,
            label: hasBanner ? l10n.chooseANewBanner : l10n.chooseABannerPhoto,
            onTap: () => Navigator.pop(sheetContext, _BannerChoice.gallery),
          ),
          _SheetTile(
            icon: Icons.photo_camera_outlined,
            label: l10n.takeAPhoto,
            onTap: () => Navigator.pop(sheetContext, _BannerChoice.camera),
          ),
          if (hasBanner)
            _SheetTile(
              icon: Icons.delete_outline,
              label: l10n.removeBanner,
              color: AppColors.error,
              onTap: () => Navigator.pop(sheetContext, _BannerChoice.remove),
            ),
          const SizedBox(height: AppSpace.sm),
        ],
      ),
    ),
  );

  if (choice == null || !context.mounted) return;

  if (choice == _BannerChoice.remove) {
    await _removeBanner(context, auth, onBusy);
  } else {
    await _pickAndSaveBanner(
      context,
      auth,
      onBusy,
      choice == _BannerChoice.camera ? ImageSource.camera : ImageSource.gallery,
    );
  }
}

enum _BannerChoice { gallery, camera, remove }

Future<void> _pickAndSaveBanner(
  BuildContext context,
  AuthProvider auth,
  ValueChanged<bool> onBusy,
  ImageSource source,
) async {
  void showError(String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(content: Text(message), backgroundColor: AppColors.error),
    );
  }

  final picked = await AppImagePicker.pick(
    source: source,
    maxWidth: 1600,
    maxHeight: 900,
    onError: showError,
  );
  // Cancelled, denied or unreadable: the current banner stays as it is.
  if (picked == null || !context.mounted) return;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (_) => _BannerPreviewDialog(picked: picked),
  );
  if (confirmed != true || !context.mounted) return;

  onBusy(true);
  try {
    await auth.updateShopBanner(bytes: picked.bytes, filename: picked.filename);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(content: Text(l10n.bannerSavedBuyersSeeItOn)),
    );
  } catch (e) {
    if (context.mounted) {
      await showSubscriptionErrorDialog(context, e, title: l10n.couldNotSaveBanner);
    }
  } finally {
    onBusy(false);
  }
}

Future<void> _removeBanner(
  BuildContext context,
  AuthProvider auth,
  ValueChanged<bool> onBusy,
) async {
  final confirmed = await confirmAction(
    context,
    title: l10n.removeBanner2,
    message: l10n.buyersWillSeeThePlainBagsakani,
    confirmLabel: l10n.remove,
    destructive: true,
  );
  if (!confirmed || !context.mounted) return;

  onBusy(true);
  try {
    await auth.removeShopBanner();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(content: Text(l10n.bannerRemoved)),
    );
  } catch (e) {
    if (context.mounted) {
      await showSubscriptionErrorDialog(context, e, title: l10n.couldNotRemoveBanner);
    }
  } finally {
    onBusy(false);
  }
}

Future<void> _showLockedBanner(BuildContext context, {required bool hasBanner}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      title: Text(
        l10n.storeBanner,
        style: dialogContext.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
      ),
      content: Text(
        hasBanner
            ? l10n.yourBannerIsSavedButBuyers
            : l10n.aStoreBannerIsPartOf,
        style: dialogContext.text.bodyMedium,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(l10n.close, style: TextStyle(color: AppColors.secondaryText)),
        ),
        ElevatedButton(
          onPressed: () {
            Navigator.pop(dialogContext);
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
            );
          },
          style: ElevatedButton.styleFrom(foregroundColor: AppColors.onPrimary),
          child: Text(l10n.viewPlans),
        ),
      ],
    ),
  );
}

/// Shows the picked photo cropped exactly as the banner will be, before
/// anything is uploaded.
class _BannerPreviewDialog extends StatelessWidget {
  final PickedImage picked;

  const _BannerPreviewDialog({required this.picked});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      insetPadding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.xl),
      title: Text(l10n.newBanner, style: context.text.titleLarge),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: AspectRatio(
                // The shape the shop page shows on a typical phone.
                aspectRatio: 2,
                child: Image.memory(
                  picked.bytes,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => ColoredBox(
                    color: AppColors.elevatedSurface,
                    child: Center(
                      child: Text(
                        l10n.thisPhotoCannotBeShownPlease,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.error),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpace.md),
            Text(
              l10n.buyersSeeThisAtTheTop,
              style: context.text.bodyMedium!.copyWith(color: AppColors.secondaryText),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.cancel, style: TextStyle(color: AppColors.secondaryText)),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, true),
          style: ElevatedButton.styleFrom(foregroundColor: AppColors.onPrimary),
          child: Text(l10n.saveBanner),
        ),
      ],
    );
  }
}

class _SheetTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  const _SheetTile({required this.icon, required this.label, required this.onTap, this.color});

  @override
  Widget build(BuildContext context) {
    final tint = color ?? AppColors.primaryGreen;
    return ListTile(
      minTileHeight: 56,
      leading: Icon(icon, size: 26, color: tint),
      title: Text(
        label,
        style: TextStyle(
          fontSize: AppTextSize.bodyLarge,
          fontWeight: FontWeight.w600,
          color: color ?? AppColors.primaryText,
        ),
      ),
      onTap: onTap,
    );
  }
}

/// The "Edit banner" pill on the seller's own banner.
class EditBannerButton extends StatelessWidget {
  final bool hasBanner;
  final VoidCallback? onPressed;

  const EditBannerButton({super.key, required this.hasBanner, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return BannerActionButton(
      icon: canEditShopBanner ? Icons.photo_camera_outlined : Icons.lock_outline,
      label: hasBanner ? l10n.editBanner : l10n.addBanner,
      onPressed: onPressed,
    );
  }
}
