import '../utils/media_url.dart';
import 'package:bagsak_ani/localization/l10n.dart';

// `resolveMediaUrl` now lives in `utils/media_url.dart` so products, profiles
// and reviews all resolve backend image references the same way. Re-exported
// here for the screens that already import it through this model.
export '../utils/media_url.dart' show resolveMediaUrl, hasMedia;

/// Star rating labels shown next to the selector.
Map<int, String> get kRatingLabels => {
  1: l10n.veryPoor,
  2: l10n.poor,
  3: l10n.average,
  4: l10n.good,
  5: l10n.excellent,
};

/// Limits mirrored from the Django `reviews` app so the UI can validate before
/// making a round trip. The backend remains the authority.
const int kMaxReviewTextLength = 1000;
const int kMaxReviewPhotos = 5;
const int kMaxReviewPhotoBytes = 5 * 1024 * 1024;
const List<String> kAllowedPhotoExtensions = ['jpg', 'jpeg', 'png', 'webp'];

class ReviewPhoto {
  final int id;
  final String imageUrl;

  const ReviewPhoto({required this.id, required this.imageUrl});

  factory ReviewPhoto.fromJson(Map<String, dynamic> json) {
    return ReviewPhoto(
      id: _toInt(json['id']),
      imageUrl: resolveMediaUrl(json['image_url']?.toString()),
    );
  }
}

class ReviewBuyer {
  final int id;
  final String name;
  final String profileImage;

  const ReviewBuyer({required this.id, required this.name, this.profileImage = ''});

  factory ReviewBuyer.fromJson(Map<String, dynamic>? json) {
    if (json == null) {
      return ReviewBuyer(id: 0, name: l10n.bagsakaniBuyer);
    }
    return ReviewBuyer(
      id: _toInt(json['id']),
      name: (json['name']?.toString().trim().isNotEmpty ?? false)
          ? json['name'].toString()
          : l10n.bagsakaniBuyer,
      profileImage: resolveMediaUrl(json['profile_image']?.toString()),
    );
  }

  /// First letter used by the avatar placeholder.
  String get initial => name.isEmpty ? 'B' : name.trim()[0].toUpperCase();
}

class Review {
  final int id;
  final int orderId;
  final String orderNumber;
  final ReviewBuyer buyer;
  final int sellerId;
  final String sellerName;
  /// The exact product reviewed; null for a shop-level review.
  final int? productId;
  final String productName;
  final int rating;
  final String ratingLabel;
  final String reviewText;
  final List<ReviewPhoto> photos;
  final bool isEditable;
  final DateTime? createdAt;

  const Review({
    required this.id,
    required this.orderId,
    this.orderNumber = '',
    required this.buyer,
    required this.sellerId,
    this.sellerName = '',
    this.productId,
    this.productName = '',
    required this.rating,
    this.ratingLabel = '',
    this.reviewText = '',
    this.photos = const [],
    this.isEditable = false,
    this.createdAt,
  });

  factory Review.fromJson(Map<String, dynamic> json) {
    final rawPhotos = json['photos'];
    return Review(
      id: _toInt(json['id']),
      orderId: _toInt(json['order_id']),
      orderNumber: json['order_number']?.toString() ?? '',
      buyer: ReviewBuyer.fromJson(json['buyer'] as Map<String, dynamic>?),
      sellerId: _toInt(json['seller_id']),
      sellerName: json['seller_name']?.toString() ?? '',
      productId: int.tryParse(json['product_id']?.toString() ?? ''),
      productName: json['product_name']?.toString() ?? '',
      rating: _toInt(json['rating']),
      ratingLabel: json['rating_label']?.toString() ?? kRatingLabels[_toInt(json['rating'])] ?? '',
      reviewText: json['review_text']?.toString() ?? '',
      photos: rawPhotos is List
          ? rawPhotos
              .whereType<Map<String, dynamic>>()
              .map(ReviewPhoto.fromJson)
              .toList()
          : const [],
      isEditable: json['is_editable'] == true,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString())
          : null,
    );
  }

  /// "September 7, 2026" — matches the date style used across BagsakAni.
  String get formattedDate {
    final date = createdAt;
    if (date == null) return '';
    final months = [
      l10n.january, l10n.february, l10n.march, l10n.april, l10n.may, l10n.june,
      l10n.july, l10n.august, l10n.september, l10n.october, l10n.november, l10n.december,
    ];
    return '${months[date.month - 1]} ${date.day}, ${date.year}';
  }
}

/// Aggregated seller rating: average, total and per-star counts.
class SellerRatingSummary {
  final double averageRating;
  final int reviewCount;
  final Map<int, int> distribution;

  const SellerRatingSummary({
    this.averageRating = 0,
    this.reviewCount = 0,
    this.distribution = const {5: 0, 4: 0, 3: 0, 2: 0, 1: 0},
  });

  factory SellerRatingSummary.fromJson(Map<String, dynamic> json) {
    final rawDistribution = json['rating_distribution'];
    final parsed = <int, int>{for (var star = 1; star <= 5; star++) star: 0};
    if (rawDistribution is Map) {
      rawDistribution.forEach((key, value) {
        final star = int.tryParse(key.toString());
        if (star != null && star >= 1 && star <= 5) {
          parsed[star] = _toInt(value);
        }
      });
    }

    return SellerRatingSummary(
      averageRating: double.tryParse(json['average_rating']?.toString() ?? '') ?? 0,
      reviewCount: _toInt(json['review_count']),
      distribution: parsed,
    );
  }

  bool get hasReviews => reviewCount > 0;

  /// "4.8" — or an em dash when the shop has no reviews yet.
  String get averageLabel => hasReviews ? averageRating.toStringAsFixed(1) : '—';

  /// "24 reviews" / "1 review" / "No reviews yet".
  String get countLabel {
    if (reviewCount == 0) return l10n.noReviewsYet;
    return reviewCount == 1 ? l10n.n1Review : l10n.reviews2(reviewCount);
  }

  int countFor(int star) => distribution[star] ?? 0;

  /// Share of reviews at [star], as 0.0-1.0, for the distribution bars.
  double fractionFor(int star) => reviewCount == 0 ? 0 : countFor(star) / reviewCount;
}

/// A seller in an order who is still waiting on this buyer's review.
class PendingReviewSeller {
  final int sellerId;
  final String shopName;

  const PendingReviewSeller({required this.sellerId, this.shopName = ''});

  factory PendingReviewSeller.fromJson(Map<String, dynamic> json) {
    return PendingReviewSeller(
      sellerId: _toInt(json['seller_id']),
      shopName: json['shop_name']?.toString() ?? '',
    );
  }
}

/// Whether a transaction can still be reviewed, straight from the backend.
class OrderReviewStatus {
  final bool canReview;
  final bool isReviewed;
  final List<PendingReviewSeller> pendingSellers;
  final List<Review> reviews;

  const OrderReviewStatus({
    this.canReview = false,
    this.isReviewed = false,
    this.pendingSellers = const [],
    this.reviews = const [],
  });

  factory OrderReviewStatus.fromJson(Map<String, dynamic> json) {
    final rawPending = json['pending_sellers'];
    final rawReviews = json['reviews'];
    return OrderReviewStatus(
      canReview: json['can_review'] == true,
      isReviewed: json['is_reviewed'] == true,
      pendingSellers: rawPending is List
          ? rawPending
              .whereType<Map<String, dynamic>>()
              .map(PendingReviewSeller.fromJson)
              .toList()
          : const [],
      reviews: rawReviews is List
          ? rawReviews.whereType<Map<String, dynamic>>().map(Review.fromJson).toList()
          : const [],
    );
  }
}

int _toInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}
