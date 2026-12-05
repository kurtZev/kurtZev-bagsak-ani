import 'package:flutter/material.dart';

import '../models/review.dart';
import '../screens/reviews/seller_reviews_screen.dart';
import '../services/api_service.dart';
import '../services/review_service.dart';
import 'review_card.dart';
import 'star_rating.dart';
import '../theme/app_colors.dart';
import 'skeleton/skeleton_layouts.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// "Buyer Reviews" preview embedded in the product and shop screens: the
/// rating breakdown plus the most recent reviews, with a link to the full
/// list. With a [productId] it shows only that product's reviews; without
/// one, the whole shop's.
///
/// Replies are matched to the load that requested them, so a slow reply for
/// a previously opened product can never paint over the current one.
class SellerReviewsSection extends StatefulWidget {
  final int sellerId;
  final String shopName;

  /// When set, only reviews of this exact product are shown.
  final int? productId;

  /// How many recent reviews to preview inline.
  final int previewCount;

  /// Called once the shop's overall rating loads (also in product mode), so a
  /// host screen can show it in its own header.
  final ValueChanged<SellerRatingSummary>? onSummaryLoaded;

  const SellerReviewsSection({
    super.key,
    required this.sellerId,
    this.shopName = '',
    this.productId,
    this.previewCount = 3,
    this.onSummaryLoaded,
  });

  @override
  State<SellerReviewsSection> createState() => _SellerReviewsSectionState();
}

class _SellerReviewsSectionState extends State<SellerReviewsSection> {
  SellerRatingSummary _summary = const SellerRatingSummary();
  List<Review> _reviews = [];
  bool _isLoading = true;
  String? _errorMessage;

  /// Bumped per load; replies from an older load are ignored.
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant SellerReviewsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sellerId != widget.sellerId ||
        oldWidget.productId != widget.productId) {
      // Drop the previous listing's reviews before the new ones arrive.
      _summary = const SellerRatingSummary();
      _reviews = [];
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final productId = widget.productId;
    bool isCurrent() => mounted && generation == _loadGeneration;

    if (widget.sellerId <= 0) {
      setState(() => _isLoading = false);
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final SellerRatingSummary summary;
      final SellerRatingSummary sellerSummary;
      final List<Review> reviews;
      if (productId != null && productId > 0) {
        final result = await reviewService.getProductReviews(
          productId,
          limit: widget.previewCount,
        );
        summary = result.summary;
        sellerSummary = result.sellerSummary;
        reviews = result.reviews;
      } else {
        final result = await reviewService.getSellerReviews(
          widget.sellerId,
          limit: widget.previewCount,
        );
        summary = result.summary;
        sellerSummary = result.summary;
        reviews = result.reviews;
      }
      if (!isCurrent()) return;
      setState(() {
        _summary = summary;
        _reviews = reviews;
        _isLoading = false;
      });
      widget.onSummaryLoaded?.call(sellerSummary);
    } on ApiException catch (e) {
      if (!isCurrent()) return;
      setState(() {
        _errorMessage = e.message;
        _isLoading = false;
      });
    } catch (_) {
      if (!isCurrent()) return;
      setState(() {
        _errorMessage = l10n.weCouldNotLoadReviewsRight;
        _isLoading = false;
      });
    }
  }

  void _openAll() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SellerReviewsScreen(
          sellerId: widget.sellerId,
          shopName: widget.shopName,
          productId: widget.productId,
        ),
      ),
    ).then((_) => _load());
  }

  @override
  Widget build(BuildContext context) {
    if (widget.sellerId <= 0) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.reviews,
          style: context.text.titleMedium,
        ),

        const SizedBox(height: AppSpace.md),

        if (_isLoading)
          SkeletonColumn(
            itemCount: 2,
            semanticLabel: l10n.loadingReviews,
            itemBuilder: (_, _) => const SkeletonReviewTile(),
          )
        else if (_errorMessage != null)
          _buildErrorState()
        else if (!_summary.hasReviews)
          const EmptyReviewsPlaceholder()
        else ...[
          Container(
            padding: const EdgeInsets.all(AppSpace.lg),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: AppColors.border),
            ),
            child: RatingBreakdown(summary: _summary),
          ),
          const SizedBox(height: AppSpace.md),
          ..._reviews.map((review) => ReviewCard(review: review)),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: _openAll,
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: AppColors.border, width: 1.5),
                minimumSize: const Size.fromHeight(48),
              ),
              child: Text(
                l10n.seeAllReviews(_summary.reviewCount),
                style: const TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildErrorState() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.inputBackground,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Icon(Icons.wifi_off_rounded, size: 24, color: AppColors.warning),
          const SizedBox(height: AppSpace.sm),
          Text(
            _errorMessage!,
            textAlign: TextAlign.center,
            style: context.text.bodyMedium,
          ),
          const SizedBox(height: AppSpace.md),
          TextButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(l10n.tryAgain2),
          ),
        ],
      ),
    );
  }
}
