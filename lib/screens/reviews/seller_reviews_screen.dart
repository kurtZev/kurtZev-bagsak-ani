import 'package:flutter/material.dart';

import '../../models/review.dart';
import '../../services/api_service.dart';
import '../../services/review_service.dart';
import '../../widgets/responsive_layout.dart';
import '../../widgets/review_card.dart';
import '../../widgets/star_rating.dart';

/// Full "Buyer Reviews" list for one shop, with the rating breakdown on top
/// and a star filter.
class SellerReviewsScreen extends StatefulWidget {
  final int sellerId;
  final String shopName;

  const SellerReviewsScreen({
    super.key,
    required this.sellerId,
    this.shopName = '',
  });

  @override
  State<SellerReviewsScreen> createState() => _SellerReviewsScreenState();
}

class _SellerReviewsScreenState extends State<SellerReviewsScreen> {
  SellerRatingSummary _summary = const SellerRatingSummary();
  List<Review> _reviews = [];
  bool _isLoading = true;
  String? _errorMessage;

  /// null = All; otherwise the selected star filter.
  int? _starFilter;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final result = await reviewService.getSellerReviews(widget.sellerId);
      if (!mounted) return;
      setState(() {
        _summary = result.summary;
        _reviews = result.reviews;
        _isLoading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Could not load reviews.';
        _isLoading = false;
      });
    }
  }

  List<Review> get _visibleReviews {
    if (_starFilter == null) return _reviews;
    return _reviews.where((review) => review.rating == _starFilter).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F9F7),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: Column(
              children: [
                _buildHeader(),
                Expanded(child: _buildBody()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(4, 8, 14, 8),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.pop(context),
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back_rounded, color: kReviewDarkGreen, size: 26),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Reviews',
                  style: TextStyle(
                    color: kReviewDarkGreen,
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (widget.shopName.isNotEmpty)
                  Text(
                    widget.shopName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, color: kReviewSoftText),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator(color: kReviewDarkGreen));
    }

    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.wifi_off_rounded, size: 34, color: Color(0xFFE08A2E)),
              const SizedBox(height: 10),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15, color: kReviewTextDark, height: 1.4),
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Try again'),
              ),
            ],
          ),
        ),
      );
    }

    final visible = _visibleReviews;

    return RefreshIndicator(
      color: kReviewDarkGreen,
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: kReviewBorder),
            ),
            child: RatingBreakdown(summary: _summary),
          ),

          if (_summary.hasReviews) ...[
            const SizedBox(height: 14),
            _buildFilters(),
          ],

          const SizedBox(height: 14),

          if (visible.isEmpty)
            EmptyReviewsPlaceholder(
              message: _starFilter == null
                  ? 'No reviews yet'
                  : 'No $_starFilter-star reviews yet.',
            )
          else
            _buildReviewsLayout(visible),
        ],
      ),
    );
  }

  Widget _buildFilters() {
    final filters = <int?>[null, 5, 4, 3, 2, 1];

    return SizedBox(
      height: 46,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: filters.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final value = filters[index];
          final selected = value == _starFilter;

          return GestureDetector(
            onTap: () => setState(() => _starFilter = value),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: selected ? kReviewLightGreen : Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: selected ? kReviewDarkGreen : kReviewBorder),
              ),
              child: Row(
                children: [
                  if (value != null) ...[
                    const Icon(Icons.star_rounded, size: 18, color: kStarColor),
                    const SizedBox(width: 3),
                  ],
                  Text(
                    value == null ? 'All' : '$value (${_summary.countFor(value)})',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: selected ? kReviewDarkGreen : kReviewTextDark,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// One column on phones, two on tablet and desktop widths.
  Widget _buildReviewsLayout(List<Review> reviews) {
    if (Responsive.isMobile(context)) {
      return Column(children: reviews.map((r) => ReviewCard(review: r)).toList());
    }

    final left = <Review>[];
    final right = <Review>[];
    for (var i = 0; i < reviews.length; i++) {
      (i.isEven ? left : right).add(reviews[i]);
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Column(children: left.map((r) => ReviewCard(review: r)).toList())),
        const SizedBox(width: 12),
        Expanded(child: Column(children: right.map((r) => ReviewCard(review: r)).toList())),
      ],
    );
  }
}
