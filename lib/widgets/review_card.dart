import 'package:flutter/material.dart';

import '../models/review.dart';
import 'star_rating.dart';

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
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: kReviewBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildAvatar(),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      review.buyer.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: kReviewTextDark,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        StarRatingDisplay(rating: review.rating.toDouble(), size: 14),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            review.ratingLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 10.5, color: kReviewSoftText),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (review.formattedDate.isNotEmpty) ...[
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    review.formattedDate,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontSize: 10.5, color: kReviewSoftText),
                  ),
                ),
              ],
            ],
          ),

          if (showSellerName && review.sellerName.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              review.sellerName,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: kReviewDarkGreen,
              ),
            ),
          ],

          if (review.reviewText.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              review.reviewText,
              style: const TextStyle(fontSize: 12.5, height: 1.5, color: kReviewTextDark),
            ),
          ],

          if (review.photos.isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 72,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: review.photos.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final photo = review.photos[index];
                  return GestureDetector(
                    onTap: () => _openPhoto(context, index),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.network(
                        photo.imageUrl,
                        width: 72,
                        height: 72,
                        fit: BoxFit.cover,
                        loadingBuilder: (context, child, progress) {
                          if (progress == null) return child;
                          return Container(
                            width: 72,
                            height: 72,
                            color: kReviewVeryLight,
                            child: const Center(
                              child: SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: kReviewDarkGreen,
                                ),
                              ),
                            ),
                          );
                        },
                        errorBuilder: (context, error, stackTrace) => Container(
                          width: 72,
                          height: 72,
                          color: kReviewVeryLight,
                          child: const Icon(
                            Icons.broken_image_outlined,
                            size: 24,
                            color: kReviewSoftText,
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
    );
  }

  Widget _buildAvatar() {
    final image = review.buyer.profileImage;
    if (image.isNotEmpty) {
      return ClipOval(
        child: Image.network(
          image,
          width: 34,
          height: 34,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => _initialAvatar(),
        ),
      );
    }
    return _initialAvatar();
  }

  Widget _initialAvatar() {
    return Container(
      width: 34,
      height: 34,
      decoration: const BoxDecoration(color: kReviewLightGreen, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Text(
        review.buyer.initial,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: kReviewDarkGreen,
        ),
      ),
    );
  }

  void _openPhoto(BuildContext context, int initialIndex) {
    showDialog(
      context: context,
      barrierColor: Colors.black87,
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
      insetPadding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close_rounded, color: Colors.white),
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
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) => const Center(
                    child: Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48),
                  ),
                ),
              ),
            ),
          ),
          if (widget.photos.length > 1) ...[
            const SizedBox(height: 12),
            Text(
              '${_index + 1} / ${widget.photos.length}',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}

/// Placeholder shown wherever a shop or product has no reviews yet.
class EmptyReviewsPlaceholder extends StatelessWidget {
  final String message;

  const EmptyReviewsPlaceholder({
    super.key,
    this.message = 'No reviews yet. Be the first to share your experience.',
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
      decoration: BoxDecoration(
        color: kReviewVeryLight,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: kReviewBorder),
      ),
      child: Column(
        children: [
          const Icon(Icons.rate_review_outlined, size: 30, color: kReviewDarkGreen),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: kReviewSoftText, height: 1.4),
          ),
        ],
      ),
    );
  }
}
