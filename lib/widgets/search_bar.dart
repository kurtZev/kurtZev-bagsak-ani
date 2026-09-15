import 'package:flutter/material.dart';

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
      style: const TextStyle(fontSize: 16),
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search, size: 26, color: Color(0xFF175B2A)),
        hintText: 'Search products',
        filled: true,
        fillColor: const Color(0xFFF3F8F4),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: Color(0xFFD9E5DC)),
        ),
      ),
    );
  }
}
