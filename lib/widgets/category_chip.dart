import 'package:flutter/material.dart';

class CategoryChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// Optional leading icon, e.g. for the "More" chip that opens every category.
  final IconData? icon;

  const CategoryChip({
    super.key,
    required this.label,
    this.selected = false,
    required this.onTap,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    const primary = Color(0xFF175B2A);
    final foreground = selected ? Colors.white : const Color(0xFF26352B);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        margin: const EdgeInsets.only(right: 8),
        decoration: BoxDecoration(
          color: selected ? primary : const Color(0xFFF3F8F4),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: selected ? primary : const Color(0xFFD9E5DC),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 18, color: selected ? Colors.white : primary),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  color: foreground,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
