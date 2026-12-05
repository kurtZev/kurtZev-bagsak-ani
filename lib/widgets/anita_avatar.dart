import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// Names and copy for Anita AI, BagsakAni's assistant. The backend and the
/// Dart classes keep their "AI assistant" names; only what users see says
/// "Anita".
class AnitaBrand {
  const AnitaBrand._();

  static const String name = 'Anita AI';
  static const String shortName = 'Anita';
  static String get tagline => l10n.yourBagsakaniAssistant;
  static String get askLabel => l10n.askAnita;

  /// The yellow leaf of the BagsakAni logo: a small accent only, never for
  /// text (it does not have enough contrast on white).
  static const Color leafYellow = Color(0xFFF2B630);
}

/// Anita's poses, cut from the official BagsakAni sticker sheet.
enum AnitaExpression {
  /// Smiling, holding the BagsakAni phone. The everyday assistant pose.
  normal('anita_default.png'),

  /// Wink and thumbs-up: a successful, confirmed answer.
  happy('anita_happy.png'),

  /// Hand on chin: working on an answer.
  thinking('anita_thinking.png'),

  /// "May Tanong Ka?": asking the user to clarify, or help.
  question('anita_question.png'),

  /// Arms up, "Let's Go!": welcome / greeting.
  wave('anita_wave.png'),

  /// Puzzled with a question mark: something went wrong, try again.
  error('anita_error.png'),

  /// Head-and-shoulders crop for round avatars and the floating button.
  icon('anita_icon.png');

  const AnitaExpression(this.fileName);

  final String fileName;

  String get assetPath => 'assets/images/anita_ai/$fileName';
}

/// Anita, the BagsakAni farmer mascot.
///
/// By default shows the whole sticker for [expression] at [size]. With
/// [circular] it shows Anita's face in a round badge (always the head crop,
/// which stays recognizable at small sizes).
class AnitaAvatar extends StatelessWidget {
  const AnitaAvatar({
    super.key,
    this.expression = AnitaExpression.normal,
    this.size = 48,
    this.circular = false,
    this.borderColor,
    this.semanticLabel,
  });

  final AnitaExpression expression;
  final double size;
  final bool circular;

  /// Ring around a [circular] avatar; defaults to the brand green.
  final Color? borderColor;

  /// Read by screen readers. Null keeps the image decorative.
  final String? semanticLabel;

  /// Decodes every pose ahead of time, so a pose that appears later (such as
  /// "thinking" while an answer loads) shows at once instead of popping in.
  static void precacheAll(BuildContext context) {
    for (final expression in AnitaExpression.values) {
      precacheImage(AssetImage(expression.assetPath), context, onError: (error, stackTrace) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final image = Image.asset(
      (circular ? AnitaExpression.icon : expression).assetPath,
      width: size,
      height: size,
      fit: circular ? BoxFit.cover : BoxFit.contain,
      alignment: circular ? Alignment.topCenter : Alignment.center,
      filterQuality: FilterQuality.medium,
      semanticLabel: semanticLabel,
      excludeFromSemantics: semanticLabel == null,
      errorBuilder: (context, error, stackTrace) => Icon(
        Icons.eco_rounded,
        size: size * 0.6,
        color: AppColors.primaryGreen,
      ),
    );
    if (!circular) return SizedBox(width: size, height: size, child: image);

    final ring = size >= 40 ? 2.0 : 1.5;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        // The sticker art is drawn for a light background in both themes.
        color: Colors.white,
        border: Border.all(color: borderColor ?? AppColors.primaryGreen, width: ring),
      ),
      child: ClipOval(child: image),
    );
  }
}
