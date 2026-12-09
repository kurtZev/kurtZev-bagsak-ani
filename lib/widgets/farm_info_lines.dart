import 'package:flutter/material.dart';

import '../localization/l10n.dart';
import '../repositories/market_repository.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';

/// The farm's delivery days in one line ("Delivers: Tue, Fri · order by
/// 5 PM the day before"). Shows nothing when the farmer has not set them.
class DeliveryScheduleLine extends StatelessWidget {
  final String text;
  const DeliveryScheduleLine({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final line = text.trim();
    if (line.isEmpty) return const SizedBox.shrink();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.local_shipping_outlined, size: 22, color: AppColors.primaryGreen),
        const SizedBox(width: AppSpace.sm),
        Expanded(
          child: Text(
            line,
            style: TextStyle(
              fontSize: AppTextSize.body,
              fontWeight: FontWeight.w600,
              color: AppColors.primaryText,
            ),
          ),
        ),
      ],
    );
  }
}

/// "Suki" badge and one sentence, shown to a buyer who is this farm's suki.
/// Shows nothing for anyone else, or while it loads, or when offline.
class SukiLine extends StatefulWidget {
  final int sellerId;

  /// Space around the line, used only when it shows.
  final EdgeInsetsGeometry padding;

  /// For tests: replaces the server call.
  final Future<SukiStatus?> Function(int sellerId)? load;

  /// Store page: before the buyer is a suki, say how many orders they have
  /// finished here and how many more make them one.
  final bool showProgress;

  const SukiLine({
    super.key,
    required this.sellerId,
    this.padding = EdgeInsets.zero,
    this.load,
    this.showProgress = false,
  });

  @override
  State<SukiLine> createState() => _SukiLineState();
}

class _SukiLineState extends State<SukiLine> {
  bool _isSuki = false;
  SukiStatus? _status;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void didUpdateWidget(SukiLine old) {
    super.didUpdateWidget(old);
    if (old.sellerId != widget.sellerId) _fetch();
  }

  Future<void> _fetch() async {
    final status = await (widget.load ?? marketRepository.sukiStatus)(widget.sellerId);
    if (mounted) {
      setState(() {
        _isSuki = status?.isSuki ?? false;
        _status = status;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    if (!_isSuki && widget.showProgress && s != null && s.completedOrders > 0 && (s.ordersToGo ?? 0) > 0) {
      // Only what the code does: a suki buyer's orders cost the farm a lower fee.
      return Padding(
        padding: widget.padding,
        child: Row(
          key: const ValueKey('suki-progress'),
          children: [
            Icon(Icons.handshake_outlined, size: 20, color: AppColors.primaryGreen),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: Text(
                '${l10n.sukiOrderedTimes(s.completedOrders)} ${l10n.sukiOrdersToGo(s.ordersToGo!)}',
                style: TextStyle(fontSize: AppTextSize.body, color: AppColors.primaryText),
              ),
            ),
          ],
        ),
      );
    }
    if (!_isSuki) return const SizedBox.shrink();
    return Padding(padding: widget.padding, child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const SukiBadge(),
        const SizedBox(width: AppSpace.sm),
        Expanded(
          child: Text(
            l10n.sukiBuyerLine,
            style: TextStyle(fontSize: AppTextSize.body, color: AppColors.primaryText),
          ),
        ),
      ],
    ));
  }
}

/// The small green "Suki" pill.
class SukiBadge extends StatelessWidget {
  const SukiBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xxs),
      decoration: BoxDecoration(
        color: AppColors.primaryGreen,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.handshake_outlined, size: 16, color: AppColors.onPrimary),
          const SizedBox(width: AppSpace.xs),
          Text(
            l10n.sukiBadge,
            style: TextStyle(
              fontSize: AppTextSize.small,
              fontWeight: FontWeight.w700,
              color: AppColors.onPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
