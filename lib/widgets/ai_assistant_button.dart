import 'package:flutter/material.dart';

import '../screens/assistant/ai_assistant_screen.dart';
import '../theme/app_colors.dart';
import 'anita_avatar.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// "Ask Anita" — opens Anita AI. A floating button, so the header buttons
/// and bottom navigation stay exactly as they are.
class AiAssistantButton extends StatelessWidget {
  const AiAssistantButton({super.key, this.sellerMode = false});

  /// Seller dashboard: store-oriented suggestions.
  final bool sellerMode;

  static const Key buttonKey = ValueKey('ai-assistant-button');

  /// Owner 2026-12-10: the "Ask Anita" pill covered too much of the screen.
  /// Now just her face in a small circle; the name stays for screen readers
  /// and appears on long-press.
  static const double size = 52;

  @override
  Widget build(BuildContext context) {
    final label = l10n.ask(AnitaBrand.name);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: Material(
          key: buttonKey,
          color: AppColors.primaryGreen,
          shape: const CircleBorder(),
          elevation: 3,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => AiAssistantScreen(sellerMode: sellerMode)),
            ),
            child: SizedBox.square(
              dimension: size,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: AnitaAvatar(circular: true, size: size - 8, borderColor: AnitaBrand.leafYellow),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
