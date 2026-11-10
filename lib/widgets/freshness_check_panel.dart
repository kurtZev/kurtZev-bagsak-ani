import 'package:flutter/material.dart';

import '../models/freshness_check_result.dart';
import '../models/product.dart';
import '../screens/seller/subscription_screen.dart';
import '../services/api_service.dart';
import '../services/product_service.dart';
import '../services/subscription_service.dart';
import '../utils/freshness_errors.dart';
import '../theme/app_colors.dart';
import 'ai_disclaimer.dart';
import 'skeleton/skeleton_layouts.dart';
import 'freshness_badge.dart';
import 'motion.dart';


import 'package:bagsak_ani/theme/app_tokens.dart';
const String kFreshnessDisclaimer =
    'AI-assisted check of visible appearance only — not a laboratory test, and not a food-safety guarantee.';

const String _uncertainAnalysis = "We couldn't confidently assess this product. Try taking a clearer photo.";

/// Why a scan produced no result (product undetected, invalid photo, no
/// connection, scanner error), with a "Try Again" action: a new photo when
/// the photo is the problem ([onNewPhoto]), otherwise the same scan again
/// ([onRetry]).
class FreshnessIssueView extends StatelessWidget {
  final FreshnessScanIssue issue;
  final VoidCallback? onNewPhoto;
  final VoidCallback? onRetry;

  const FreshnessIssueView({super.key, required this.issue, this.onNewPhoto, this.onRetry});

  @override
  Widget build(BuildContext context) {
    final title = issue.title;
    if (title == null) {
      return Text(issue.message, style: TextStyle(fontSize: AppTextSize.small, color: AppColors.error));
    }
    return Column(
      key: const Key('freshnessIssue'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.warning_amber_rounded, color: AppColors.warning, size: 20),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(color: AppColors.warning, fontWeight: FontWeight.w700, fontSize: AppTextSize.small),
                  ),
                  const SizedBox(height: AppSpace.xxs),
                  Text(issue.message, style: TextStyle(fontSize: AppTextSize.small, color: AppColors.primaryText)),
                  if (issue.details != null && issue.details!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpace.xxs),
                      child: Text(issue.details!, style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.secondaryText)),
                    ),
                ],
              ),
            ),
          ],
        ),
        if (issue.suggestNewPhoto && onNewPhoto != null)
          Align(
            alignment: Alignment.centerLeft,
            child: PressScale(child: TextButton.icon(
              key: const Key('freshnessNewPhotoButton'),
              onPressed: onNewPhoto,
              icon: const Icon(Icons.add_a_photo_outlined, size: 18),
              label: const Text('Try Again'),
              style: TextButton.styleFrom(foregroundColor: AppColors.primaryGreen),
            )),
          )
        else if (!issue.suggestNewPhoto && onRetry != null)
          Align(
            alignment: Alignment.centerLeft,
            child: PressScale(child: TextButton.icon(
              key: const Key('freshnessRetryButton'),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Try Again'),
              style: TextButton.styleFrom(foregroundColor: AppColors.primaryGreen),
            )),
          ),
      ],
    );
  }
}

/// Seller-side result block for the AI Visual Freshness Assessment.
///
/// Purely presentational; every value shown was decided by the backend.
class FreshnessResultView extends StatelessWidget {
  final String status;
  final bool verifiedNow;
  final int? score;
  final double? confidence;
  final DateTime? expiresAt;

  /// True right after a scan, when "Verified for 24 hours" reads better than
  /// an expiry time.
  final bool justChecked;

  /// The AI's result label (`moderately_fresh`, ...) and product, right after
  /// a check. Empty when showing the product's stored state.
  final String result;
  final String detectedProduct;

  /// The backend's percentage and label ("75%", "Fresh") when the result is
  /// confident enough to show buyers; shown as the freshness badge on top.
  final int? percentage;
  final String? label;
  final String? level;

  const FreshnessResultView({
    super.key,
    required this.status,
    required this.verifiedNow,
    this.score,
    this.confidence,
    this.expiresAt,
    this.justChecked = false,
    this.result = '',
    this.detectedProduct = '',
    this.percentage,
    this.label,
    this.level,
  });

  bool get _hasPercentage => percentage != null && (label ?? '').isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final details = _details(context);
    if (!_hasPercentage) return details;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FreshnessBadge(
          key: const Key('freshnessResultBadge'),
          percentage: percentage!,
          label: label!,
          level: level,
          verified: verifiedNow,
          size: FreshnessBadgeSize.large,
          // Pops in once right after a scan; the stored state shows static.
          animate: justChecked,
        ),
        const SizedBox(height: AppSpace.sm),
        details,
      ],
    );
  }

  Widget _details(BuildContext context) {
    final detected = [if (detectedProduct.isNotEmpty) 'Detected product: $detectedProduct'];
    // The badge above already shows the percentage.
    final scoreLine = [if (score != null && !_hasPercentage) 'Freshness Score: $score%'];
    if (verifiedNow) {
      return _block(
        color: AppColors.primaryGreen,
        icon: Icons.verified,
        title: 'Fresh & Verified',
        lines: [
          ...detected,
          ...scoreLine,
          if (confidence != null) 'Confidence: ${(confidence! * 100).round()}%',
          justChecked || expiresAt == null
              ? 'Verified for 24 hours'
              : 'Verified until ${_formatTime(expiresAt!)}',
        ],
      );
    }

    if (status == 'REVIEW' && result == 'moderately_fresh') {
      return _block(
        color: AppColors.warning,
        icon: Icons.eco_outlined,
        title: _hasPercentage ? label! : 'Moderately Fresh',
        lines: [
          ...detected,
          ...scoreLine,
          if (confidence != null) 'Confidence: ${(confidence! * 100).round()}%',
          _hasPercentage
              ? 'Shown to buyers as "$percentage% $label". Not enough for the "Fresh & Verified" badge.'
              : 'Some visible loss of freshness — not enough for the "Fresh & Verified" badge.',
        ],
      );
    }

    switch (status) {
      case 'REVIEW':
        return _block(
          color: AppColors.warning,
          icon: Icons.warning_amber_rounded,
          title: 'Unable to Verify',
          lines: [
            ...detected,
            'The image does not provide enough visual information.',
            'Please provide a clearer product photo.',
          ],
        );
      case 'NOT_FRESH':
        return _block(
          color: AppColors.warning,
          icon: Icons.warning_amber_rounded,
          title: _hasPercentage ? label! : 'Freshness Assessment',
          lines: [...detected, 'Visible signs of reduced freshness were detected.'],
        );
      case 'INVALID_IMAGE':
        return _block(
          color: AppColors.warning,
          icon: Icons.warning_amber_rounded,
          title: 'Image Not Suitable',
          lines: const ['Please take a clearer photo showing the product.'],
        );
      case 'FRESH':
      case 'EXPIRED':
        // FRESH but no longer verified by this device's clock is an expiry too.
        return _block(
          color: AppColors.secondaryText,
          icon: Icons.history,
          title: 'Verification Expired',
          lines: const ['Analyze the photo again to renew the badge for 24 hours.'],
        );
      default:
        return _block(
          color: AppColors.secondaryText,
          icon: Icons.eco_outlined,
          title: 'Not yet analyzed',
          lines: const [
            'Analyze your cover photo to show buyers its freshness percentage for 24 hours.',
          ],
        );
    }
  }

  Widget _block({
    required Color color,
    required IconData icon,
    required String title,
    required List<String> lines,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: AppSpace.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: AppTextSize.small)),
              const SizedBox(height: AppSpace.xs),
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(line, style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.primaryText)),
                ),
            ],
          ),
        ),
      ],
    );
  }

  static String _formatTime(DateTime dt) {
    final local = dt.toLocal();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final ampm = local.hour >= 12 ? 'PM' : 'AM';
    final min = local.minute.toString().padLeft(2, '0');
    return '${months[local.month - 1]} ${local.day}, $hour:$min $ampm';
  }
}

/// Result of scanning a photo that is not published yet (Add Product).
///
/// Shows what the backend decided about the selected photo. Nothing is
/// verified for buyers until the product is published with that same photo.
class FreshnessScanResultView extends StatelessWidget {
  final FreshnessCheckResult result;

  /// False once the seller changes the cover photo after scanning: the
  /// result then describes a different photo from the one being published.
  final bool matchesCoverPhoto;

  const FreshnessScanResultView({
    super.key,
    required this.result,
    this.matchesCoverPhoto = true,
  });

  /// The label to show: the backend's AI result, or the stored status from
  /// an older backend that did not send one.
  String get _resultKey {
    if (result.freshnessStatus == 'INVALID_IMAGE') return 'invalid_image';
    if (result.freshnessResult.isNotEmpty) return result.freshnessResult;
    return switch (result.freshnessStatus) {
      'FRESH' => 'fresh',
      'NOT_FRESH' => 'not_fresh',
      _ => 'legacy_review',
    };
  }

  @override
  Widget build(BuildContext context) {
    final aiText = result.assessment;
    final (label, color, icon, canned) = switch (_resultKey) {
      'fresh' => (
          'Fresh',
          AppColors.primaryGreen,
          Icons.check_circle_outline,
          'The product appears fresh based on its visible condition.',
        ),
      'moderately_fresh' => (
          'Moderately Fresh',
          AppColors.warning,
          Icons.eco_outlined,
          'The product looks moderately fresh, with some visible loss of freshness.',
        ),
      'not_fresh' => (
          'Not Fresh',
          AppColors.warning,
          Icons.warning_amber_rounded,
          'Visible signs of reduced freshness were detected.',
        ),
      'invalid_image' => (
          'Image Not Suitable',
          AppColors.warning,
          Icons.warning_amber_rounded,
          'The photo is not clear enough. Please take a clearer photo showing the product.',
        ),
      'uncertain' => ('Uncertain', AppColors.warning, Icons.help_outline, _uncertainAnalysis),
      _ => (
          'Unable to Verify',
          AppColors.warning,
          Icons.warning_amber_rounded,
          'Unable to confidently determine freshness. Please inspect the product manually '
              'or scan a clearer photo.',
        ),
    };
    // An uncertain result always leads with what to do next; the AI's own
    // words follow as a note.
    final bool leadWithCanned = _resultKey == 'uncertain' || _resultKey == 'invalid_image' || aiText.isEmpty;
    final analysis = leadWithCanned ? canned : aiText;

    final observations = result.visibleIndicators.take(3).toList();
    final confidence = result.displayConfidence;
    final harvest = result.estimatedHarvestAge;
    final percentage = result.freshnessPercentage;
    final percentLabel = result.freshnessLabel;
    final hasPercentage = percentage != null && percentLabel != null;
    // With a percentage, the badge's label and color lead, so the screen
    // never says "Moderately Fresh" next to "85% Fresh".
    final statusLabel = hasPercentage ? percentLabel : label;
    final statusColor = hasPercentage ? freshnessTone(result.freshnessLevel).background : color;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Freshness Result',
          style: TextStyle(fontSize: AppTextSize.caption, fontWeight: FontWeight.w700, color: AppColors.secondaryText),
        ),
        const SizedBox(height: AppSpace.sm),
        if (hasPercentage) ...[
          // "75%" then "Fresh" pop in once the scan animation has finished.
          FreshnessBadge(
            key: const Key('freshnessScanBadge'),
            percentage: percentage,
            label: percentLabel,
            level: result.freshnessLevel,
            verified: result.freshnessStatus == 'FRESH',
            size: FreshnessBadgeSize.large,
            animate: true,
          ),
          const SizedBox(height: AppSpace.sm),
        ],
        Row(
          children: [
            Icon(icon, color: statusColor, size: 20),
            const SizedBox(width: AppSpace.sm),
            Flexible(
              child: Text(
                'Status: $statusLabel',
                style: TextStyle(color: statusColor, fontWeight: FontWeight.w700, fontSize: AppTextSize.small),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.xs),
        if (result.detectedProduct.isNotEmpty) _line('Detected product: ${result.detectedProduct}'),
        if (result.freshnessScore != null && !hasPercentage) _line('Freshness Score: ${result.freshnessScore}%'),
        if (confidence != null) _line('Confidence: $confidence%'),
        if (harvest != null) _line('Estimated harvest age (AI estimate): $harvest'),
        _line('Analysis: $analysis'),
        if (leadWithCanned && aiText.isNotEmpty && aiText != canned) _line(aiText),
        for (final note in observations) _line('• $note'),
        if (!matchesCoverPhoto) ...[
          const SizedBox(height: AppSpace.sm),
          Text(
            'Your cover photo changed after this scan. Scan again to check the new cover photo.',
            style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.warning, fontWeight: FontWeight.w600),
          ),
        ] else if (result.scanToken != null) ...[
          const SizedBox(height: AppSpace.sm),
          Text(
            !hasPercentage
                // An older backend only issued tokens for FRESH.
                ? 'Publish with this cover photo to show "Fresh & Verified" to buyers for 24 hours.'
                : result.freshnessStatus == 'FRESH'
                    ? 'Publish with this cover photo to show "$percentage% $percentLabel" and '
                        '"Fresh & Verified" to buyers for 24 hours.'
                    : 'Publish with this cover photo to show "$percentage% $percentLabel" to buyers for 24 hours.',
            style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.primaryGreen, fontWeight: FontWeight.w600),
          ),
        ],
      ],
    );
  }

  Widget _line(String text) => Padding(
        padding: const EdgeInsets.only(top: AppSpace.xxs),
        child: Text(text, style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.primaryText)),
      );
}

/// "AI Freshness Check" card for an existing product (Edit Product).
///
/// The backend assesses the product's *saved* cover photo, so the button is
/// disabled while photo changes are still unsaved — otherwise the seller
/// would be verifying a different photo from the one they are looking at.
class FreshnessCheckPanel extends StatefulWidget {
  final Product product;
  final bool hasSavedCoverPhoto;
  final bool hasUnsavedPhotoChanges;
  final ValueChanged<Product>? onProductUpdated;

  /// Source of the Premium check used to lock the button. UI only — the
  /// backend refuses the assessment for anyone without approved Premium.
  final SubscriptionService? subscription;

  const FreshnessCheckPanel({
    super.key,
    required this.product,
    required this.hasSavedCoverPhoto,
    this.hasUnsavedPhotoChanges = false,
    this.onProductUpdated,
    this.subscription,
  });

  @override
  State<FreshnessCheckPanel> createState() => _FreshnessCheckPanelState();
}

class _FreshnessCheckPanelState extends State<FreshnessCheckPanel> {
  bool _analyzing = false;
  FreshnessCheckResult? _result;
  FreshnessScanIssue? _error;

  Future<void> _analyze() async {
    setState(() {
      _analyzing = true;
      _error = null;
    });
    try {
      final result = await productService.checkFreshness(widget.product.id);
      if (!mounted) return;
      setState(() {
        _result = result;
        _analyzing = false;
      });
      if (result.product != null) widget.onProductUpdated?.call(result.product!);
      _subscription.syncWithBackend();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        // A failed check leaves the last result out of date.
        _result = null;
        _error = FreshnessScanIssue.fromError(e);
        _analyzing = false;
      });
      _subscription.syncWithBackend();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = FreshnessScanIssue.fromError(e);
        _analyzing = false;
      });
    }
  }

  SubscriptionService get _subscription => widget.subscription ?? subscriptionService;

  @override
  void initState() {
    super.initState();
    _subscription.addListener(_onSubscriptionChanged);
  }

  @override
  void dispose() {
    _subscription.removeListener(_onSubscriptionChanged);
    super.dispose();
  }

  void _onSubscriptionChanged() {
    if (mounted) setState(() {});
  }

  void _openPlans() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    // Included on every plan (Free 5 / month, Trial 30, Pro 30 / month,
    // Premium 150 per 3 months); the server counts every analysis and
    // refuses past the allowance.
    final hasFeature = _subscription.hasFeature(PlanFeature.aiFreshness);
    final remaining = _subscription.aiScansAvailable;
    final isPremium = hasFeature && remaining > 0;
    final canAnalyze =
        isPremium && widget.hasSavedCoverPhoto && !widget.hasUnsavedPhotoChanges && !_analyzing;

    String? hint;
    if (!hasFeature) {
      hint = _subscription.isPending
          ? 'Your subscription is awaiting admin approval. AI Freshness Check unlocks once it is approved.'
          : 'AI Freshness Scans are not available on this account.';
    } else if (remaining <= 0) {
      hint = _subscription.aiScansExhaustedMessage;
    } else if (!widget.hasSavedCoverPhoto) {
      hint = 'Add a cover photo and save the product to analyze freshness.';
    } else if (widget.hasUnsavedPhotoChanges) {
      hint = 'Save your photo changes first — the AI checks the saved cover photo.';
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome, color: AppColors.primaryGreen, size: 18),
              SizedBox(width: AppSpace.sm),
              Flexible(
                child: Text(
                  'AI Freshness Check',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: AppTextSize.small, color: AppColors.primaryGreen),
                ),
              ),
            ],
          ),
          if (hasFeature)
            Padding(
              padding: const EdgeInsets.only(top: AppSpace.xs),
              child: Text(
                _subscription.aiScanUsageLabel,
                style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.secondaryText),
              ),
            ),
          const SizedBox(height: AppSpace.md),
          if (_analyzing)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Analyzing freshness...', style: TextStyle(fontSize: AppTextSize.small, color: AppColors.primaryText)),
                const SizedBox(height: AppSpace.sm),
                const SkeletonFreshnessResult(),
              ],
            )
          else if (result != null)
            Entrance(key: ValueKey(result), child: FreshnessResultView(
              status: result.freshnessStatus,
              verifiedNow: result.isVerifiedNow,
              score: result.freshnessScore,
              confidence: result.aiConfidence,
              expiresAt: result.aiVerificationExpiresAt,
              justChecked: true,
              result: result.freshnessResult,
              detectedProduct: result.detectedProduct,
              percentage: result.freshnessPercentage,
              label: result.freshnessLabel,
              level: result.freshnessLevel,
            ))
          else
            Entrance(key: const ValueKey('stored-freshness'), child: FreshnessResultView(
              status: widget.product.freshnessStatus,
              verifiedNow: widget.product.hasActiveFreshVerification,
              score: widget.product.freshnessScore,
              confidence: widget.product.aiConfidence,
              expiresAt: widget.product.aiVerificationExpiresAt,
              percentage: widget.product.hasFreshnessBadge ? widget.product.freshnessPercentage : null,
              label: widget.product.hasFreshnessBadge ? widget.product.freshnessLabel : null,
              level: widget.product.freshnessLevel,
            )),
          if (_error != null) ...[
            const SizedBox(height: AppSpace.sm),
            // The cover photo is changed in the gallery above, then saved.
            Entrance(key: ValueKey(_error), child: FreshnessIssueView(issue: _error!, onRetry: canAnalyze ? _analyze : null)),
            if (_error!.suggestNewPhoto)
              Text(
                'Replace the cover photo above with a clear photo of the product, save, then analyze again.',
                style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.secondaryText),
              ),
          ],
          // Directly below the result, whatever the confidence.
          const SizedBox(height: AppSpace.sm),
          AiDisclaimer(
            showsPercentage: result != null
                ? result.freshnessPercentage != null
                : widget.product.hasFreshnessBadge && widget.product.freshnessPercentage != null,
            detail: kFreshnessDisclaimer,
          ),
          if (hint != null) ...[
            const SizedBox(height: AppSpace.sm),
            Text(hint, style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.secondaryText)),
          ],
          const SizedBox(height: AppSpace.md),
          SizedBox(
            width: double.infinity,
            child: PressScale(child: OutlinedButton.icon(
              onPressed: !hasFeature ? _openPlans : (canAnalyze ? _analyze : null),
              icon: Icon(isPremium ? Icons.eco_outlined : Icons.lock_outline, size: 18),
              label: Text(
                !hasFeature
                    ? 'Upgrade to Pro'
                    : (_analyzing ? 'Analyzing freshness...' : 'Analyze Freshness'),
              ),
              style: OutlinedButton.styleFrom(
                side: BorderSide(
                  color: canAnalyze || !hasFeature ? AppColors.primaryGreen : AppColors.border,
                ),
              ),
            )),
          ),
        ],
      ),
    );
  }
}

/// Runs the freshness check for a product that was just saved, showing
/// "Analyzing freshness..." and then the result in a dialog. Failures are
/// shown too; they never block the product itself, which is already saved.
///
/// Returns the refreshed product when the server sent one.
Future<Product?> runFreshnessCheckWithDialog(BuildContext context, int productId) async {
  final navigator = Navigator.of(context, rootNavigator: true);

  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: AppColors.surface,
        content: Row(
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: AppColors.primaryGreen),
            ),
            SizedBox(width: AppSpace.lg),
            Expanded(child: Text('Analyzing freshness...')),
          ],
        ),
      ),
    ),
  );

  FreshnessCheckResult? result;
  String? error;
  try {
    result = await productService.checkFreshness(productId);
  } catch (e) {
    error = FreshnessScanIssue.fromError(e).asText;
  }
  subscriptionService.syncWithBackend();

  navigator.pop();
  if (!context.mounted) return result?.product;

  await showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (dialogCtx) => AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      title: Text(
        'AI Freshness Check',
        style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (result != null)
            Entrance(key: ValueKey(result), child: FreshnessResultView(
              status: result.freshnessStatus,
              verifiedNow: result.isVerifiedNow,
              score: result.freshnessScore,
              confidence: result.aiConfidence,
              expiresAt: result.aiVerificationExpiresAt,
              justChecked: true,
              result: result.freshnessResult,
              detectedProduct: result.detectedProduct,
              percentage: result.freshnessPercentage,
              label: result.freshnessLabel,
              level: result.freshnessLevel,
            ))
          else
            Text(
              '${error ?? 'The freshness assessment failed.'}\n\nYour product was published. '
              'You can try again from Edit Product.',
              style: const TextStyle(fontSize: AppTextSize.small),
            ),
          const SizedBox(height: AppSpace.md),
          AiDisclaimer(showsPercentage: result?.freshnessPercentage != null, detail: kFreshnessDisclaimer),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogCtx),
          child: Text('OK', style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.w700)),
        ),
      ],
    ),
  );

  return result?.product;
}
