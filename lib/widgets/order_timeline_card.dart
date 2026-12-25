import 'package:flutter/material.dart';

import '../models/order.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';

/// Step-by-step transaction and accountable-person timeline from backend [OrderEvent]s.
class OrderTimelineCard extends StatelessWidget {
  const OrderTimelineCard({super.key, required this.events});

  final List<OrderEventItem> events;

  @override
  Widget build(BuildContext context) {
    if (events.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Activity & Accountability',
            style: TextStyle(
              color: AppColors.primaryText,
              fontSize: AppTextSize.bodyLarge,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: AppSpace.md),
          for (var i = 0; i < events.length; i++)
            _TimelineRow(
              event: events[i],
              isLast: i == events.length - 1,
            ),
        ],
      ),
    );
  }
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({required this.event, required this.isLast});

  final OrderEventItem event;
  final bool isLast;

  static String _formatAt(DateTime? dt) {
    if (dt == null) return '';
    final local = dt.toLocal();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final h = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final m = local.minute.toString().padLeft(2, '0');
    final ampm = local.hour >= 12 ? 'PM' : 'AM';
    return '${months[local.month - 1]} ${local.day}, $h:$m $ampm';
  }

  @override
  Widget build(BuildContext context) {
    final when = _formatAt(event.at);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 20,
            child: Column(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  margin: const EdgeInsets.only(top: 5),
                  decoration: BoxDecoration(
                    color: isLast ? AppColors.primaryGreen : AppColors.secondaryText,
                    shape: BoxShape.circle,
                  ),
                ),
                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 2),
                      color: AppColors.border,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : AppSpace.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    event.text.isNotEmpty ? event.text : event.kind,
                    style: TextStyle(
                      color: AppColors.primaryText,
                      fontSize: AppTextSize.body,
                      fontWeight: isLast ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (event.by.isNotEmpty) 'By: ${event.by}',
                      if (when.isNotEmpty) when,
                    ].join(' · '),
                    style: TextStyle(
                      color: AppColors.secondaryText,
                      fontSize: AppTextSize.caption,
                    ),
                  ),
                  if (event.reason.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      event.reason,
                      style: TextStyle(
                        color: AppColors.secondaryText,
                        fontSize: AppTextSize.caption,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
