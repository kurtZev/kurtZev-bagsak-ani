import 'package:flutter/material.dart';

import '../../models/review.dart';
import '../../services/api_service.dart';
import '../../services/review_service.dart';
import '../../widgets/responsive_layout.dart';
import '../../widgets/review_card.dart';
import '../../widgets/star_rating.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/widgets/state_view.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// Full "Buyer Reviews" list for one shop, with the rating breakdown on top
/// and a star filter.
class SellerReviewsScreen extends StatefulWidget {
  final int sellerId;
  final String shopName;

  /// When set, lists only reviews of this exact product.
  final int? productId;

  const SellerReviewsScreen({
    super.key,
    required this.sellerId,
    this.shopName = '',
    this.productId,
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

  /// Bumped per load; replies from an older load are ignored.
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    bool isCurrent() => mounted && generation == _loadGeneration;
    final productId = widget.productId;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final SellerRatingSummary summary;
      final List<Review> reviews;
      if (productId != null && productId > 0) {
        final result = await reviewService.getProductReviews(productId);
        summary = result.summary;
        reviews = result.reviews;
      } else {
        final result = await reviewService.getSellerReviews(widget.sellerId);
        summary = result.summary;
        reviews = result.reviews;
      }
      if (!isCurrent()) return;
      setState(() {
        _summary = summary;
        _reviews = reviews;
        _isLoading = false;
      });
    } on ApiException catch (e) {
      if (!isCurrent()) return;
      setState(() {
        _errorMessage = e.message;
        _isLoading = false;
      });
    } catch (_) {
      if (!isCurrent()) return;
      setState(() {
        _errorMessage = l10n.couldNotLoadReviews;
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
      backgroundColor: AppColors.primaryBackground,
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
      color: AppColors.surface,
      padding: const EdgeInsets.fromLTRB(AppSpace.xs, AppSpace.sm, AppSpace.lg, AppSpace.sm),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.pop(context),
            tooltip: l10n.back,
            icon: Icon(Icons.arrow_back_rounded, color: AppColors.primaryGreen, size: 26),
          ),
          const SizedBox(width: AppSpace.xxs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.reviews,
                  style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                ),
                if (widget.shopName.isNotEmpty)
                  Text(
                    widget.shopName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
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
      return SkeletonList(
        padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
        itemCount: 4,
        semanticLabel: l10n.loadingReviews,
        itemBuilder: (_, _) => const SkeletonReviewTile(),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: SingleChildScrollView(
          child: StateView.error(
            title: l10n.couldNotLoadReviews2,
            message: _errorMessage,
            onAction: _load,
          ),
        ),
      );
    }

    final visible = _visibleReviews;

    return RefreshIndicator(
      color: AppColors.primaryGreen,
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpace.lg),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: AppColors.border),
            ),
            child: RatingBreakdown(summary: _summary),
          ),

          if (_summary.hasReviews) ...[
            const SizedBox(height: AppSpace.lg),
            _buildFilters(),
          ],

          const SizedBox(height: AppSpace.lg),

          if (visible.isEmpty)
            EmptyReviewsPlaceholder(
              message: _starFilter == null
                  ? l10n.noReviewsYet
                  : l10n.noStarReviewsYet(_starFilter),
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
        separatorBuilder: (_, _) => const SizedBox(width: AppSpace.sm),
        itemBuilder: (context, index) {
          final value = filters[index];
          final selected = value == _starFilter;

          return GestureDetector(
            onTap: () => setState(() => _starFilter = value),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
              decoration: BoxDecoration(
                color: selected ? AppColors.elevatedSurface : AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: selected ? AppColors.primaryGreen : AppColors.border),
              ),
              child: Row(
                children: [
                  if (value != null) ...[
                    Icon(Icons.star_rounded, size: 18, color: AppColors.warning),
                    const SizedBox(width: AppSpace.xs),
                  ],
                  Text(
                    value == null ? l10n.all : '$value (${_summary.countFor(value)})',
                    style: TextStyle(
                      fontSize: AppTextSize.body,
                      fontWeight: FontWeight.w600,
                      color: selected ? AppColors.primaryGreen : AppColors.primaryText,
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
        const SizedBox(width: AppSpace.md),
        Expanded(child: Column(children: right.map((r) => ReviewCard(review: r)).toList())),
      ],
    );
  }
}
