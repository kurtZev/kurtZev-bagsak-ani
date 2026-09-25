import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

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
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            const Text('📍 ', style: TextStyle(fontSize: 16)),
            Expanded(child: Text(location)),
            const Icon(Icons.keyboard_arrow_down),
          ],
        ),
      ),
    );
  }
}
