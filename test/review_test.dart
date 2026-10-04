import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bagsak_ani/models/order.dart';
import 'package:bagsak_ani/models/review.dart';
import 'package:bagsak_ani/models/seller.dart';
import 'package:bagsak_ani/widgets/star_rating.dart';

Map<String, dynamic> _reviewJson() => {
      'id': 12,
      'order_id': 4,
      'order_number': 'BSA-1A2B3C4D',
      'buyer': {'id': 9, 'name': 'Review Buyer', 'profile_image': ''},
      'seller_id': 2,
      'seller_name': 'Review Farm',
      'rating': 5,
      'rating_label': 'Excellent',
      'review_text': 'Fresh products and the seller was very responsive.',
      'photos': [
        {'id': 1, 'image_url': 'http://127.0.0.1:8000/media/reviews/one.png', 'created_at': null},
        {'id': 2, 'image_url': '/media/reviews/two.png', 'created_at': null},
      ],
      'is_editable': true,
      'created_at': '2026-09-07T10:30:00Z',
    };

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  group('Review parsing', () {
    test('parses a review with its photos and buyer projection', () {
      final review = Review.fromJson(_reviewJson());

      expect(review.id, 12);
      expect(review.orderId, 4);
      expect(review.sellerId, 2);
      expect(review.rating, 5);
      expect(review.ratingLabel, 'Excellent');
      expect(review.buyer.name, 'Review Buyer');
      expect(review.buyer.initial, 'R');
      expect(review.photos, hasLength(2));
      expect(review.isEditable, isTrue);
    });

    test('resolves relative media paths against the API base URL', () {
      final review = Review.fromJson(_reviewJson());

      expect(review.photos[0].imageUrl, 'http://127.0.0.1:8000/media/reviews/one.png');
      expect(review.photos[1].imageUrl, endsWith('/media/reviews/two.png'));
      expect(review.photos[1].imageUrl, startsWith('http'));
    });

    test('formats the review date the way the review card shows it', () {
      final review = Review.fromJson(_reviewJson());
      expect(review.formattedDate, contains('2026'));
      expect(review.formattedDate, contains('September'));
    });

    test('falls back to a generic buyer name when none is provided', () {
      final review = Review.fromJson({...(_reviewJson()), 'buyer': null});
      expect(review.buyer.name, 'BagsakAni Buyer');
    });
  });

  group('Seller rating summary', () {
    test('parses the average, count and full star distribution', () {
      final summary = SellerRatingSummary.fromJson({
        'average_rating': 4.8,
        'review_count': 24,
        'rating_distribution': {'5': 18, '4': 4, '3': 2, '2': 0, '1': 0},
      });

      expect(summary.averageLabel, '4.8');
      expect(summary.countLabel, '24 reviews');
      expect(summary.countFor(5), 18);
      expect(summary.countFor(1), 0);
      expect(summary.fractionFor(5), closeTo(0.75, 0.001));
      expect(summary.hasReviews, isTrue);
    });

    test('reads as empty when the shop has no reviews yet', () {
      const summary = SellerRatingSummary();

      expect(summary.averageLabel, '—');
      expect(summary.countLabel, 'No reviews yet');
      expect(summary.fractionFor(5), 0);
      expect(summary.hasReviews, isFalse);
    });

    test('a seller carries the rating returned with its profile', () {
      final seller = Seller.fromJson({
        'id': 2,
        'shop_name': 'Review Farm',
        'average_rating': 4.5,
        'review_count': 2,
        'rating_distribution': {'5': 1, '4': 1, '3': 0, '2': 0, '1': 0},
      });

      expect(seller.rating, '4.5');
      expect(seller.reviewCount, 2);
    });
  });

  group('Order review eligibility', () {
    Order orderWith(String status, Map<String, dynamic> reviewStatus) {
      return Order.fromJson({
        'id': 4,
        'order_number': 'BSA-1A2B3C4D',
        'status': status,
        'subtotal': '100.00',
        'shipping_fee': '0.00',
        'total_amount': '100.00',
        'items': [
          {
            'id': 1,
            'product': 7,
            'product_name': 'Tomatoes',
            'seller_id': 2,
            'seller_name': 'Review Farm',
            'quantity': '2.00',
            'price': '50.00',
            'unit': 'kg',
          },
        ],
        'review_status': reviewStatus,
      });
    }

    test('a completed order with a pending seller can be reviewed', () {
      final order = orderWith('COMPLETED', {
        'can_review': true,
        'is_reviewed': false,
        'pending_sellers': [
          {'seller_id': 2, 'shop_name': 'Review Farm'},
        ],
        'reviews': [],
      });

      expect(order.canReview, isTrue);
      expect(order.isReviewed, isFalse);
      expect(order.pendingReviewSellerId, 2);
    });

    test('an already reviewed order shows as reviewed and not reviewable', () {
      final order = orderWith('COMPLETED', {
        'can_review': false,
        'is_reviewed': true,
        'pending_sellers': [],
        'reviews': [_reviewJson()],
      });

      expect(order.canReview, isFalse);
      expect(order.isReviewed, isTrue);
      expect(order.reviewStatus.reviews, hasLength(1));
    });

    test('an order that is not completed is never reviewable', () {
      final order = orderWith('TO_RECEIVE', {
        'can_review': true,
        'is_reviewed': false,
        'pending_sellers': [
          {'seller_id': 2, 'shop_name': 'Review Farm'},
        ],
        'reviews': [],
      });

      expect(order.status, OrderStatus.toReceive);
      expect(order.canReview, isFalse);
    });

    test('an order payload without review status defaults to not reviewable', () {
      final order = orderWith('COMPLETED', const {});

      expect(order.canReview, isFalse);
      expect(order.isReviewed, isFalse);
    });
  });

  group('Star rating selector', () {
    testWidgets('reports the tapped star and highlights the selection',
        (tester) async {
      var selected = 0;

      await tester.pumpWidget(
        _host(
          StatefulBuilder(
            builder: (context, setState) => StarRatingSelector(
              rating: selected,
              onChanged: (value) => setState(() => selected = value),
            ),
          ),
        ),
      );

      expect(find.text('Tap a star to rate'), findsOneWidget);
      expect(find.byIcon(Icons.star_border_rounded), findsNWidgets(5));

      // Tap the fourth star.
      await tester.tap(find.byIcon(Icons.star_border_rounded).at(3));
      await tester.pumpAndSettle();

      expect(selected, 4);
      expect(find.byIcon(Icons.star_rounded), findsNWidgets(4));
      expect(find.byIcon(Icons.star_border_rounded), findsOneWidget);
      expect(find.text('Good'), findsOneWidget);
    });

    testWidgets('shows the validation message when one is supplied',
        (tester) async {
      await tester.pumpWidget(
        _host(
          StarRatingSelector(
            rating: 0,
            onChanged: (_) {},
            errorText: 'Please select a star rating before submitting.',
          ),
        ),
      );

      expect(find.text('Please select a star rating before submitting.'), findsOneWidget);
    });
  });

  group('Rating breakdown', () {
    testWidgets('renders the average and one bar per star level',
        (tester) async {
      await tester.pumpWidget(
        _host(
          const RatingBreakdown(
            summary: SellerRatingSummary(
              averageRating: 4.8,
              reviewCount: 24,
              distribution: {5: 18, 4: 4, 3: 2, 2: 0, 1: 0},
            ),
          ),
        ),
      );

      expect(find.text('4.8'), findsOneWidget);
      expect(find.text('24 reviews'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNWidgets(5));
      expect(find.text('18'), findsOneWidget);
    });
  });
}
