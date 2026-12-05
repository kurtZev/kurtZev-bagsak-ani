import 'package:flutter/foundation.dart';

import '../models/review.dart';
import 'api_service.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// One photo the buyer picked but has not uploaded yet. Held as bytes so the
/// preview renders with `Image.memory` on Flutter Web as well as on mobile.
class PickedReviewPhoto {
  final Uint8List bytes;
  final String fileName;

  const PickedReviewPhoto({required this.bytes, required this.fileName});

  int get sizeInBytes => bytes.lengthInBytes;

  String get extension {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }
}

/// Talks to the Django `reviews` API. Buyer and seller identity are always
/// derived server-side from the auth token, so nothing here sends a buyer id.
class ReviewService {
  static final ReviewService _instance = ReviewService._internal();
  factory ReviewService() => _instance;
  ReviewService._internal();

  final ApiService _api = ApiService();

  /// POST /api/reviews/
  /// Submits a review, uploading any selected photos in the same request.
  Future<Review> submitReview({
    required int orderId,
    required int sellerId,
    required int rating,
    String reviewText = '',
    List<PickedReviewPhoto> photos = const [],
    void Function(double progress)? onProgress,
  }) async {
    final fields = <String, String>{
      'order_id': orderId.toString(),
      'seller_id': sellerId.toString(),
      'rating': rating.toString(),
      if (reviewText.trim().isNotEmpty) 'review_text': reviewText.trim(),
    };

    final dynamic response;
    if (photos.isEmpty) {
      onProgress?.call(0.05);
      response = await _api.post('/api/reviews/', body: {
        'order_id': orderId,
        'seller_id': sellerId,
        'rating': rating,
        if (reviewText.trim().isNotEmpty) 'review_text': reviewText.trim(),
      });
      onProgress?.call(1.0);
    } else {
      response = await _api.multipartRequestMulti(
        method: 'POST',
        endpoint: '/api/reviews/',
        fields: fields,
        files: photos
            .map((photo) => MultipartFileData(
                  field: 'photos',
                  bytes: photo.bytes,
                  fileName: photo.fileName,
                ))
            .toList(),
        onProgress: onProgress,
      );
    }

    if (response is Map<String, dynamic> && response['review'] is Map<String, dynamic>) {
      return Review.fromJson(response['review'] as Map<String, dynamic>);
    }
    throw ApiException(l10n.theServerDidNotConfirmYour4);
  }

  /// PATCH /api/reviews/{id}/
  /// Updates the buyer's own review while it is still inside the edit window.
  Future<Review> updateReview({
    required int reviewId,
    int? rating,
    String? reviewText,
    List<PickedReviewPhoto> newPhotos = const [],
    List<int> removePhotoIds = const [],
    void Function(double progress)? onProgress,
  }) async {
    final dynamic response;

    if (newPhotos.isEmpty) {
      onProgress?.call(0.05);
      response = await _api.patch('/api/reviews/$reviewId/', body: {
        'rating': ?rating,
        if (reviewText != null) 'review_text': reviewText.trim(),
        if (removePhotoIds.isNotEmpty) 'remove_photo_ids': removePhotoIds,
      });
      onProgress?.call(1.0);
    } else {
      final fields = <String, String>{
        if (rating != null) 'rating': rating.toString(),
        if (reviewText != null) 'review_text': reviewText.trim(),
      };
      // A String map cannot repeat a key, so removals are sent as indexed
      // fields, which is the form-data list shape DRF parses.
      for (var i = 0; i < removePhotoIds.length; i++) {
        fields['remove_photo_ids[$i]'] = removePhotoIds[i].toString();
      }

      response = await _api.multipartRequestMulti(
        method: 'PATCH',
        endpoint: '/api/reviews/$reviewId/',
        fields: fields,
        files: newPhotos
            .map((photo) => MultipartFileData(
                  field: 'photos',
                  bytes: photo.bytes,
                  fileName: photo.fileName,
                ))
            .toList(),
        onProgress: onProgress,
      );
    }

    if (response is Map<String, dynamic> && response['review'] is Map<String, dynamic>) {
      return Review.fromJson(response['review'] as Map<String, dynamic>);
    }
    throw ApiException(l10n.theServerDidNotConfirmYour5);
  }

  /// DELETE /api/reviews/{id}/
  Future<void> deleteReview(int reviewId) async {
    await _api.delete('/api/reviews/$reviewId/');
  }

  /// GET /api/reviews/sellers/{id}/
  /// Public reviews for a shop, together with its aggregated rating.
  Future<({SellerRatingSummary summary, List<Review> reviews})> getSellerReviews(
    int sellerId, {
    int? limit,
  }) async {
    final response = await _api.get(
      '/api/reviews/sellers/$sellerId/',
      queryParams: {'limit': ?limit},
    );

    if (response is Map<String, dynamic>) {
      return (
        summary: SellerRatingSummary.fromJson(response),
        reviews: _parseReviews(response['reviews'])
            .where((review) => review.sellerId == sellerId)
            .toList(),
      );
    }
    return (summary: const SellerRatingSummary(), reviews: <Review>[]);
  }

  /// GET /api/reviews/products/{id}/
  /// Reviews of exactly this product (never the shop's other listings), its
  /// own rating, and the shop's overall rating for the header.
  Future<({SellerRatingSummary summary, SellerRatingSummary sellerSummary, List<Review> reviews})>
      getProductReviews(int productId, {int? limit}) async {
    final response = await _api.get(
      '/api/reviews/products/$productId/',
      queryParams: {'limit': ?limit},
    );

    if (response is Map<String, dynamic> &&
        int.tryParse(response['product_id']?.toString() ?? '') == productId) {
      final seller = response['seller_rating'];
      return (
        summary: SellerRatingSummary.fromJson(response),
        sellerSummary: seller is Map<String, dynamic>
            ? SellerRatingSummary.fromJson(seller)
            : const SellerRatingSummary(),
        // Belt and braces: drop anything not tagged with this product.
        reviews: _parseReviews(response['reviews'])
            .where((review) => review.productId == productId)
            .toList(),
      );
    }
    return (
      summary: const SellerRatingSummary(),
      sellerSummary: const SellerRatingSummary(),
      reviews: <Review>[],
    );
  }

  /// GET /api/reviews/sellers/{id}/summary/
  Future<SellerRatingSummary> getSellerRatingSummary(int sellerId) async {
    final response = await _api.get('/api/reviews/sellers/$sellerId/summary/');
    if (response is Map<String, dynamic>) {
      return SellerRatingSummary.fromJson(response);
    }
    return const SellerRatingSummary();
  }

  /// GET /api/reviews/me/
  /// Reviews written by the signed-in buyer.
  Future<List<Review>> getMyReviews() async {
    final response = await _api.get('/api/reviews/me/');
    return _parseReviews(response is Map ? response['results'] : response);
  }

  /// GET /api/reviews/my-shop/
  /// Reviews received by the signed-in seller, for the dashboard.
  Future<({int sellerId, SellerRatingSummary summary, List<Review> reviews})>
      getMyShopReviews({int? limit}) async {
    final response = await _api.get(
      '/api/reviews/my-shop/',
      queryParams: {'limit': ?limit},
    );

    if (response is Map<String, dynamic>) {
      return (
        sellerId: int.tryParse(response['seller_id']?.toString() ?? '') ?? 0,
        summary: SellerRatingSummary.fromJson(response),
        reviews: _parseReviews(response['reviews']),
      );
    }
    return (sellerId: 0, summary: const SellerRatingSummary(), reviews: <Review>[]);
  }

  /// GET /api/reviews/orders/{id}/
  /// Whether this transaction has already been reviewed.
  Future<OrderReviewStatus> getOrderReviewStatus(int orderId) async {
    final response = await _api.get('/api/reviews/orders/$orderId/');
    if (response is Map<String, dynamic>) {
      return OrderReviewStatus.fromJson(response);
    }
    return const OrderReviewStatus();
  }

  List<Review> _parseReviews(dynamic raw) {
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().map(Review.fromJson).toList();
    }
    return const [];
  }
}

/// Shared review service used throughout the app.
final ReviewService reviewService = ReviewService();
