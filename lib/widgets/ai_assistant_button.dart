import 'package:flutter/material.dart';

import '../screens/assistant/ai_assistant_screen.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import 'anita_avatar.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// "Ask Anita" — opens Anita AI. A floating button, so the header buttons
/// and bottom navigation stay exactly as they are.
class AiAssistantButton extends StatelessWidget {
  const AiAssistantButton({super.key, this.sellerMode = false});

  /// Seller dashboard: store-oriented suggestions.
  final bool sellerMode;

  static const Key buttonKey = ValueKey('ai-assistant-button');

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: l10n.ask(AnitaBrand.name),
      child: FloatingActionButton.extended(
        key: buttonKey,
        heroTag: 'ai-assistant-button',
        backgroundColor: AppColors.primaryGreen,
        foregroundColor: AppColors.onPrimary,
        elevation: 4,
        highlightElevation: 8,
        extendedPadding: const EdgeInsetsDirectional.only(start: 6, end: 18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.pill)),
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => AiAssistantScreen(sellerMode: sellerMode)),
        ),
        icon: AnitaAvatar(circular: true, size: 40, borderColor: AnitaBrand.leafYellow),
        label: Text(AnitaBrand.askLabel, style: TextStyle(fontWeight: FontWeight.w700)),
      ),
    );
  }
}
