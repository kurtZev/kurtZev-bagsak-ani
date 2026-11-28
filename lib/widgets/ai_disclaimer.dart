import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// The general AI accuracy notice shown with every AI scanner result.
String get kAiAccuracyDisclaimer =>
    l10n.aiCanMakeMistakesResultsAre;

/// Explains what a freshness percentage is (and is not), shown whenever the
/// scanner displays one.
String get kAiFreshnessPercentageNote =>
    l10n.theFreshnessPercentageIsAnAi;

/// Subtle "AI can make mistakes" notice for the AI freshness scanner.
///
/// Purely presentational: it reads no scan state, so it never affects
/// scanning, confidence scores or results. It is shown regardless of the
/// AI's confidence. Place exactly one per scanner (directly below the result
/// area) so it is never duplicated when the scanner rebuilds.
class AiDisclaimer extends StatelessWidget {
  /// Adds [kAiFreshnessPercentageNote] when a freshness percentage is shown.
  final bool showsPercentage;

  /// An extra, scanner-specific line (for example the "not a laboratory
  /// test" notice), drawn in the secondary text color.
  final String? detail;

  const AiDisclaimer({super.key, this.showsPercentage = false, this.detail});

  @override
  Widget build(BuildContext context) {
    final lines = <String>[
      if (showsPercentage) kAiFreshnessPercentageNote,
      if (detail != null && detail!.isNotEmpty) detail!,
    ];
    return Semantics(
      container: true,
      label: l10n.aiDisclaimer,
      child: Container(
        key: const Key('aiDisclaimer'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
        decoration: BoxDecoration(
          color: AppColors.elevatedSurface,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(Icons.info_outline_rounded, size: 16, color: AppColors.secondaryText),
            ),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    kAiAccuracyDisclaimer,
                    style: TextStyle(
                      fontSize: AppTextSize.caption,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primaryText,
                    ),
                  ),
                  for (final line in lines)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpace.xxs),
                      child: Text(
                        line,
                        style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.secondaryText),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
