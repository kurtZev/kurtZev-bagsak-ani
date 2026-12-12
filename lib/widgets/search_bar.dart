import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import 'mic_button.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
class AppSearchBar extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String>? onChanged;

  /// Placeholder text; product search unless a screen says otherwise.
  final String? hintText;

  const AppSearchBar({
    super.key,
    required this.controller,
    this.onChanged,
    this.hintText,
  });

  @override
  Widget build(BuildContext context) {
    // Its own transparent Material, so the field also works on screens that
    // are not inside a Scaffold (e.g. Categories shown on its own).
    return Material(
      type: MaterialType.transparency,
      child: _field(),
    );
  }

  Widget _field() {
    final outline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.lg),
      borderSide: BorderSide(color: AppColors.border),
    );
    return TextField(
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      style: const TextStyle(fontSize: AppTextSize.bodyLarge),
      decoration: InputDecoration(
        prefixIcon: Icon(Icons.search_rounded, size: 26, color: AppColors.primaryGreen),
        suffixIcon: Padding(
          padding: const EdgeInsets.all(6),
          child: MicButton(
            size: 40,
            onText: (words) {
              controller.text = words;
              controller.selection = TextSelection.collapsed(offset: words.length);
              onChanged?.call(words);
            },
          ),
        ),
        hintText: hintText ?? l10n.searchProducts,
        filled: true,
        fillColor: AppColors.surface,
        border: outline,
        enabledBorder: outline,
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          borderSide: BorderSide(color: AppColors.primaryGreen, width: 2),
        ),
      ),
    );
  }
}
