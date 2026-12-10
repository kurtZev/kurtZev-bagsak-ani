import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../localization/l10n.dart';
import '../screens/seller/seller_shop_map_screen.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';

/// One-time notice on My harvest (owner 2026-12-10): the map pin is now the
/// PICKUP POINT buyers and riders see, so a farmer who pinned his house can
/// move it. Shown until he opens the map or closes the notice.
class PickupPointNotice extends StatefulWidget {
  const PickupPointNotice({super.key});

  /// Saved once the farmer has seen it through.
  static const String seenKey = 'pickup_point_notice_seen_v1';

  @override
  State<PickupPointNotice> createState() => _PickupPointNoticeState();
}

class _PickupPointNoticeState extends State<PickupPointNotice> {
  bool _show = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted && prefs.getBool(PickupPointNotice.seenKey) != true) {
        setState(() => _show = true);
      }
    });
  }

  Future<void> _done() async {
    setState(() => _show = false);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(PickupPointNotice.seenKey, true);
  }

  Future<void> _openMap() async {
    await _done();
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SellerShopMapScreen()));
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('pickup-point-notice'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: AppSpace.md),
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.xs, AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.elevatedSurface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.primaryGreen.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.xs),
            child: Icon(Icons.place_rounded, color: AppColors.primaryGreen, size: 28),
          ),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.pickupNoticeTitle,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: AppTextSize.bodyLarge,
                    color: AppColors.primaryText,
                  ),
                ),
                const SizedBox(height: AppSpace.xs),
                Text(l10n.pickupNoticeBody, style: TextStyle(color: AppColors.secondaryText)),
                const SizedBox(height: AppSpace.sm),
                ElevatedButton(
                  key: const ValueKey('pickup-point-notice-open'),
                  onPressed: _openMap,
                  child: Text(l10n.pickupNoticeButton),
                ),
              ],
            ),
          ),
          IconButton(
            key: const ValueKey('pickup-point-notice-close'),
            tooltip: l10n.close,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            icon: Icon(Icons.close_rounded, color: AppColors.secondaryText),
            onPressed: _done,
          ),
        ],
      ),
    );
  }
}
