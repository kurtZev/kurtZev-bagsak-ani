import 'package:flutter/material.dart';

import '../models/freshness_check_result.dart';
import '../models/product.dart';
import '../screens/seller/subscription_screen.dart';
import '../services/api_service.dart';
import '../services/product_service.dart';
import '../services/subscription_service.dart';
import '../utils/subscription_errors.dart';

const Color _freshGreen = Color(0xFF1D5128);
const Color _warnAmber = Color(0xFFB26A00);
const Color _mutedText = Color(0xFF6B756E);

const String kFreshnessDisclaimer =
    'AI check of visible appearance only — not a food-safety guarantee.';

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

  const FreshnessResultView({
    super.key,
    required this.status,
    required this.verifiedNow,
    this.score,
    this.confidence,
    this.expiresAt,
    this.justChecked = false,
  });

  @override
  Widget build(BuildContext context) {
    if (verifiedNow) {
      return _block(
        color: _freshGreen,
        icon: Icons.verified,
        title: '✓ Fresh & Verified',
        lines: [
          if (score != null) 'Freshness Score: $score%',
          if (confidence != null) 'Confidence: ${(confidence! * 100).round()}%',
          justChecked || expiresAt == null
              ? 'Verified for 24 hours'
              : 'Verified until ${_formatTime(expiresAt!)}',
        ],
      );
    }

    switch (status) {
      case 'REVIEW':
        return _block(
          color: _warnAmber,
          icon: Icons.warning_amber_rounded,
          title: '⚠ Unable to Verify',
          lines: const [
            'The image does not provide enough visual information.',
            'Please provide a clearer product photo.',
          ],
        );
      case 'NOT_FRESH':
        return _block(
          color: _warnAmber,
          icon: Icons.warning_amber_rounded,
          title: '⚠ Freshness Assessment',
          lines: const ['Visible signs of reduced freshness were detected.'],
        );
      case 'INVALID_IMAGE':
        return _block(
          color: _warnAmber,
          icon: Icons.warning_amber_rounded,
          title: '⚠ Image Not Suitable',
          lines: const ['Please take a clearer photo showing the product.'],
        );
      case 'FRESH':
      case 'EXPIRED':
        // FRESH but no longer verified by this device's clock is an expiry too.
        return _block(
          color: _mutedText,
          icon: Icons.history,
          title: 'Verification Expired',
          lines: const ['Analyze the photo again to renew the badge for 24 hours.'],
        );
      default:
        return _block(
          color: _mutedText,
          icon: Icons.eco_outlined,
          title: 'Not yet analyzed',
          lines: const [
            'Analyze your cover photo to earn a "Fresh & Verified" badge for 24 hours.',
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
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 13.5)),
              const SizedBox(height: 3),
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(line, style: const TextStyle(fontSize: 12, color: Color(0xFF3A4B3D))),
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

  @override
  Widget build(BuildContext context) {
    final (label, color, icon, analysis) = switch (result.freshnessStatus) {
      'FRESH' => (
          'Fresh',
          _freshGreen,
          Icons.check_circle_outline,
          'The product appears fresh based on its visible condition.',
        ),
      'NOT_FRESH' => (
          'Not Fresh',
          _warnAmber,
          Icons.warning_amber_rounded,
          'Visible signs of reduced freshness were detected.',
        ),
      'INVALID_IMAGE' => (
          'Image Not Suitable',
          _warnAmber,
          Icons.warning_amber_rounded,
          'The photo is not clear enough. Please take a clearer photo showing the product.',
        ),
      _ => (
          'Unable to Verify',
          _warnAmber,
          Icons.warning_amber_rounded,
          'Unable to confidently determine freshness. Please inspect the product manually '
              'or scan a clearer photo.',
        ),
    };

    final observations = result.visibleIndicators.take(2).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Freshness Result',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _mutedText),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'Status: $label',
                style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 13.5),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (result.freshnessScore != null) _line('Freshness Score: ${result.freshnessScore}%'),
        if (result.aiConfidence != null) _line('Confidence: ${(result.aiConfidence! * 100).round()}%'),
        _line('Analysis: $analysis'),
        for (final note in observations) _line('• $note'),
        if (!matchesCoverPhoto) ...[
          const SizedBox(height: 6),
          const Text(
            'Your cover photo changed after this scan. Scan again to check the new cover photo.',
            style: TextStyle(fontSize: 11.5, color: _warnAmber, fontWeight: FontWeight.w600),
          ),
        ] else if (result.scanToken != null) ...[
          const SizedBox(height: 6),
          const Text(
            'Publish with this cover photo to show "Fresh & Verified" to buyers for 24 hours.',
            style: TextStyle(fontSize: 11.5, color: _freshGreen, fontWeight: FontWeight.w600),
          ),
        ],
      ],
    );
  }

  Widget _line(String text) => Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(text, style: const TextStyle(fontSize: 12, color: Color(0xFF3A4B3D))),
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
  String? _error;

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
        _error = SubscriptionErrors.describe(e);
        _analyzing = false;
      });
      _subscription.syncWithBackend();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'The freshness assessment failed. Please try again.';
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
    // Included on Trial (1 scan), Pro (3 / month) and Premium (100 photos);
    // the server counts every analysis and refuses past the allowance.
    final hasFeature = _subscription.hasFeature(PlanFeature.aiFreshness);
    final remaining = _subscription.aiScansRemaining;
    final isPremium = hasFeature && remaining > 0;
    final canAnalyze =
        isPremium && widget.hasSavedCoverPhoto && !widget.hasUnsavedPhotoChanges && !_analyzing;

    String? hint;
    if (!hasFeature) {
      hint = _subscription.isPending
          ? 'Your subscription is awaiting admin approval. AI Freshness Check unlocks once it is approved.'
          : 'AI Freshness Check is available with BagSakAni Pro and Premium.';
    } else if (remaining <= 0) {
      hint = 'AI Freshness Scan: 0 remaining. You have used all scans included in your plan.';
    } else if (!widget.hasSavedCoverPhoto) {
      hint = 'Add a cover photo and save the product to analyze freshness.';
    } else if (widget.hasUnsavedPhotoChanges) {
      hint = 'Save your photo changes first — the AI checks the saved cover photo.';
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E5E2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: const [
              Icon(Icons.auto_awesome, color: _freshGreen, size: 18),
              SizedBox(width: 6),
              Text(
                'AI Freshness Check',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: _freshGreen),
              ),
            ],
          ),
          if (hasFeature)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                _subscription.effectivePlan.id == SubscriptionPlan.premium.id
                    ? 'Freshness scans: ${_subscription.aiScansUsed} / ${_subscription.aiScanLimit} used'
                    : 'AI Freshness Scan: $remaining remaining',
                style: const TextStyle(fontSize: 11.5, color: _mutedText),
              ),
            ),
          const SizedBox(height: 10),
          if (_analyzing)
            const Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: _freshGreen),
                ),
                SizedBox(width: 10),
                Text('Analyzing freshness...', style: TextStyle(fontSize: 12.5, color: Color(0xFF3A4B3D))),
              ],
            )
          else if (result != null)
            FreshnessResultView(
              status: result.freshnessStatus,
              verifiedNow: result.isVerifiedNow,
              score: result.freshnessScore,
              confidence: result.aiConfidence,
              expiresAt: result.aiVerificationExpiresAt,
              justChecked: true,
            )
          else
            FreshnessResultView(
              status: widget.product.freshnessStatus,
              verifiedNow: widget.product.hasActiveFreshVerification,
              score: widget.product.freshnessScore,
              confidence: widget.product.aiConfidence,
              expiresAt: widget.product.aiVerificationExpiresAt,
            ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(fontSize: 12, color: Colors.red)),
          ],
          if (hint != null) ...[
            const SizedBox(height: 8),
            Text(hint, style: const TextStyle(fontSize: 11.5, color: _mutedText)),
          ],
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 40,
            child: OutlinedButton.icon(
              onPressed: !hasFeature ? _openPlans : (canAnalyze ? _analyze : null),
              icon: Icon(isPremium ? Icons.eco_outlined : Icons.lock_outline, size: 18),
              label: Text(
                !hasFeature
                    ? 'Upgrade to Pro'
                    : (_analyzing ? 'Analyzing freshness...' : 'Analyze Freshness'),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: _freshGreen,
                side: BorderSide(
                  color: canAnalyze || !hasFeature ? _freshGreen : const Color(0xFFE2E5E2),
                ),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
          const SizedBox(height: 6),
          const Text(kFreshnessDisclaimer, style: TextStyle(fontSize: 10.5, color: _mutedText)),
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
    builder: (_) => const PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: Colors.white,
        content: Row(
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: _freshGreen),
            ),
            SizedBox(width: 16),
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
  } on ApiException catch (e) {
    error = SubscriptionErrors.describe(e);
  } catch (_) {
    error = 'The freshness assessment failed. You can try again from Edit Product.';
  }
  subscriptionService.syncWithBackend();

  navigator.pop();
  if (!context.mounted) return result?.product;

  await showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (dialogCtx) => AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Text(
        'AI Freshness Check',
        style: TextStyle(fontWeight: FontWeight.bold, color: _freshGreen),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (result != null)
            FreshnessResultView(
              status: result.freshnessStatus,
              verifiedNow: result.isVerifiedNow,
              score: result.freshnessScore,
              confidence: result.aiConfidence,
              expiresAt: result.aiVerificationExpiresAt,
              justChecked: true,
            )
          else
            Text(
              '${error ?? 'The freshness assessment failed.'}\n\nYour product was published. '
              'You can try again from Edit Product.',
              style: const TextStyle(fontSize: 13),
            ),
          const SizedBox(height: 12),
          const Text(kFreshnessDisclaimer, style: TextStyle(fontSize: 10.5, color: _mutedText)),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogCtx),
          child: const Text('OK', style: TextStyle(color: _freshGreen, fontWeight: FontWeight.w700)),
        ),
      ],
    ),
  );

  return result?.product;
}
