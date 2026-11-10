import 'package:flutter/material.dart';

import '../screens/assistant/ai_assistant_screen.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';

/// "Ask AI" — opens BagsakAni AI. A floating button, so the header buttons
/// and bottom navigation stay exactly as they are.
class AiAssistantButton extends StatelessWidget {
  const AiAssistantButton({super.key, this.sellerMode = false});

  /// Seller dashboard: store-oriented suggestions.
  final bool sellerMode;

  static const Key buttonKey = ValueKey('ai-assistant-button');

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Ask BagsakAni AI',
      child: FloatingActionButton.extended(
        key: buttonKey,
        heroTag: 'ai-assistant-button',
        backgroundColor: AppColors.primaryGreen,
        foregroundColor: AppColors.onPrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.xl)),
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => AiAssistantScreen(sellerMode: sellerMode)),
        ),
        icon: const Icon(Icons.auto_awesome_rounded),
        label: const Text('Ask AI', style: TextStyle(fontWeight: FontWeight.w700)),
      ),
    );
  }
}
