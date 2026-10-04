import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
class AppSearchBar extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String>? onChanged;

  const AppSearchBar({super.key, required this.controller, this.onChanged});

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
    return TextField(
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      style: const TextStyle(fontSize: AppTextSize.bodyLarge),
      decoration: InputDecoration(
        prefixIcon: Icon(Icons.search, size: 26, color: AppColors.primaryGreen),
        hintText: 'Search products',
        filled: true,
        fillColor: AppColors.inputBackground,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          borderSide: BorderSide(color: AppColors.border),
        ),
      ),
    );
  }
}
