import 'package:flutter/material.dart';

import '../models/review.dart';
import 'star_rating.dart';
import '../theme/app_colors.dart';
import 'skeleton/skeleton.dart';
import 'motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// A single buyer review: name, stars, text, uploaded photos and date.
///
/// Only the buyer's display name and avatar are ever shown — the API does not
/// return any other buyer detail.
class ReviewCard extends StatelessWidget {
  final Review review;
  final bool showSellerName;

  const ReviewCard({super.key, required this.review, this.showSellerName = false});

  @override
  Widget build(BuildContext context) {
    return Entrance(stagger: true, child: Container(
      margin: const EdgeInsets.only(bottom: AppSpace.md),
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildAvatar(),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      review.buyer.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppTextSize.body,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryText,
                      ),
                    ),
                    const SizedBox(height: AppSpace.xs),
                    Row(
                      children: [
                        StarRatingDisplay(rating: review.rating.toDouble(), size: 18),
                        const SizedBox(width: AppSpace.sm),
                        Flexible(
                          child: Text(
                            review.ratingLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.text.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (review.formattedDate.isNotEmpty) ...[
                const SizedBox(width: AppSpace.sm),
                Flexible(
                  child: Text(
                    review.formattedDate,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.secondaryText),
                  ),
                ),
              ],
            ],
          ),

          if (showSellerName && review.sellerName.isNotEmpty) ...[
            const SizedBox(height: AppSpace.sm),
            Text(
              review.sellerName,
              style: TextStyle(
                fontSize: AppTextSize.small,
                fontWeight: FontWeight.w600,
                color: AppColors.primaryGreen,
              ),
            ),
          ],

          if (review.reviewText.isNotEmpty) ...[
            const SizedBox(height: AppSpace.md),
            Text(
              review.reviewText,
              style: TextStyle(fontSize: AppTextSize.body, height: 1.5, color: AppColors.primaryText),
            ),
          ],

          if (review.photos.isNotEmpty) ...[
            const SizedBox(height: AppSpace.md),
            SizedBox(
              height: 72,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: review.photos.length,
                separatorBuilder: (_, _) => const SizedBox(width: AppSpace.sm),
                itemBuilder: (context, index) {
                  final photo = review.photos[index];
                  return GestureDetector(
                    onTap: () => _openPhoto(context, index),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      child: Image.network(
                        photo.imageUrl,
                        width: 72,
                        height: 72,
                        fit: BoxFit.cover,
                        frameBuilder: skeletonImageFrameBuilder,
                        errorBuilder: (context, error, stackTrace) => Container(
                          width: 72,
                          height: 72,
                          color: AppColors.inputBackground,
                          child: Icon(
                            Icons.broken_image_outlined,
                            size: 24,
                            color: AppColors.secondaryText,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    ));
  }

  Widget _buildAvatar() {
    final image = review.buyer.profileImage;
    if (image.isNotEmpty) {
      return ClipOval(
        child: Image.network(
          image,
          frameBuilder: skeletonImageFrameBuilder,
          width: 40,
          height: 40,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => _initialAvatar(),
        ),
      );
    }
    return _initialAvatar();
  }

  Widget _initialAvatar() {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(color: AppColors.elevatedSurface, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Text(
        review.buyer.initial,
        style: TextStyle(
          fontSize: AppTextSize.body,
          fontWeight: FontWeight.w700,
          color: AppColors.primaryGreen,
        ),
      ),
    );
  }

  void _openPhoto(BuildContext context, int initialIndex) {
    showDialog(
      context: context,
      barrierColor: AppColors.shadow.withValues(alpha: 0.87),
      builder: (dialogContext) => _ReviewPhotoViewer(
        photos: review.photos,
        initialIndex: initialIndex,
      ),
    );
  }
}

/// Full-screen viewer for the photos attached to a review.
class _ReviewPhotoViewer extends StatefulWidget {
  final List<ReviewPhoto> photos;
  final int initialIndex;

  const _ReviewPhotoViewer({required this.photos, required this.initialIndex});

  @override
  State<_ReviewPhotoViewer> createState() => _ReviewPhotoViewerState();
}

class _ReviewPhotoViewerState extends State<_ReviewPhotoViewer> {
  late final PageController _controller =
      PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(AppSpace.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              onPressed: () => Navigator.pop(context),
              tooltip: l10n.close,
              icon: Icon(Icons.close_rounded, color: AppColors.onPrimary, size: 30),
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.7,
              maxWidth: 720,
            ),
            child: PageView.builder(
              controller: _controller,
              itemCount: widget.photos.length,
              onPageChanged: (value) => setState(() => _index = value),
              itemBuilder: (context, index) => InteractiveViewer(
                child: Image.network(
                  widget.photos[index].imageUrl,
                  frameBuilder: skeletonImageFrameBuilder,
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) => Center(
                    child: Icon(Icons.broken_image_outlined, color: AppColors.onPrimary.withValues(alpha: 0.54), size: 48),
                  ),
                ),
              ),
            ),
          ),
          if (widget.photos.length > 1) ...[
            const SizedBox(height: AppSpace.md),
            Text(
              '${_index + 1} / ${widget.photos.length}',
              style: TextStyle(color: AppColors.onPrimary.withValues(alpha: 0.7), fontSize: AppTextSize.caption),
            ),
          ],
        ],
      ),
    );
  }
}

/// Placeholder shown wherever a shop or product has no reviews yet.
class EmptyReviewsPlaceholder extends StatelessWidget {
  final String? message;

  const EmptyReviewsPlaceholder({
    super.key,
    this.message,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: AppSpace.xl, horizontal: AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.inputBackground,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Icon(Icons.rate_review_outlined, size: 30, color: AppColors.primaryGreen),
          const SizedBox(height: AppSpace.sm),
          Text(
            message ?? l10n.noReviewsYet,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppTextSize.body, color: AppColors.primaryText, height: 1.4),
          ),
        ],
      ),
    );
  }
}
