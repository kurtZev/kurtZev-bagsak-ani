import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
class LocationSelector extends StatelessWidget {
  final String location;
  final VoidCallback onTap;

  const LocationSelector({
    super.key,
    required this.location,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.lg),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            Padding(
              padding: const EdgeInsets.only(right: AppSpace.sm),
              child: Icon(Icons.location_on_outlined, size: 22, color: AppColors.primaryGreen),
            ),
            Expanded(child: Text(location)),
            const Icon(Icons.keyboard_arrow_down),
          ],
        ),
      ),
    );
  }
}
