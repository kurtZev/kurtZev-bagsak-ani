import 'package:flutter/material.dart';

import '../models/review.dart';
import '../screens/reviews/seller_reviews_screen.dart';
import '../services/api_service.dart';
import '../services/review_service.dart';
import 'review_card.dart';
import 'star_rating.dart';

/// "Buyer Reviews" preview embedded in the product and shop screens: the
/// seller's rating breakdown plus the most recent reviews, with a link to the
/// full list.
class SellerReviewsSection extends StatefulWidget {
  final int sellerId;
  final String shopName;

  /// How many recent reviews to preview inline.
  final int previewCount;

  /// Called once the summary loads, so a host screen can show the same rating
  /// in its own header.
  final ValueChanged<SellerRatingSummary>? onSummaryLoaded;

  const SellerReviewsSection({
    super.key,
    required this.sellerId,
    this.shopName = '',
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant SellerReviewsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sellerId != widget.sellerId) {
      _load();
    }
  }

  Future<void> _load() async {
    if (widget.sellerId <= 0) {
      setState(() => _isLoading = false);
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final result = await reviewService.getSellerReviews(
        widget.sellerId,
        limit: widget.previewCount,
      );
      if (!mounted) return;
      setState(() {
        _summary = result.summary;
        _reviews = result.reviews;
        _isLoading = false;
      });
      widget.onSummaryLoaded?.call(result.summary);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'We could not load reviews right now.';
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
        const Text(
          'Reviews',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: kReviewTextDark),
        ),

        const SizedBox(height: 10),

        if (_isLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2, color: kReviewDarkGreen),
              ),
            ),
          )
        else if (_errorMessage != null)
          _buildErrorState()
        else if (!_summary.hasReviews)
          const EmptyReviewsPlaceholder()
        else ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: kReviewBorder),
            ),
            child: RatingBreakdown(summary: _summary),
          ),
          const SizedBox(height: 12),
          ..._reviews.map((review) => ReviewCard(review: review)),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: _openAll,
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: kReviewBorder, width: 1.5),
                minimumSize: const Size.fromHeight(48),
              ),
              child: Text(
                'See all ${_summary.reviewCount} reviews',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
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
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: kReviewVeryLight,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: kReviewBorder),
      ),
      child: Column(
        children: [
          const Icon(Icons.wifi_off_rounded, size: 24, color: Color(0xFFE08A2E)),
          const SizedBox(height: 8),
          Text(
            _errorMessage!,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14, color: kReviewTextDark),
          ),
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Try again'),
          ),
        ],
      ),
    );
  }
}
