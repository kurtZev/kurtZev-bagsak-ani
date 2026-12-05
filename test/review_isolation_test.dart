import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/models/review.dart';
import 'package:bagsak_ani/widgets/seller_reviews_section.dart';

Map<String, dynamic> _review(int id, {required int sellerId, int? productId, required String text}) => {
      'id': id,
      'order_id': id,
      'order_number': 'BSA-$id',
      'buyer': {'id': 9, 'name': 'Buyer $id', 'profile_image': ''},
      'seller_id': sellerId,
      'seller_name': 'Shop $sellerId',
      'product_id': productId,
      'product_name': productId == null ? '' : 'Product $productId',
      'rating': 5,
      'review_text': text,
      'photos': const [],
      'is_editable': false,
      'created_at': '2026-10-05T10:30:00Z',
    };

Map<String, dynamic> _productPayload(int productId, int sellerId, List<Map<String, dynamic>> reviews) => {
      'product_id': productId,
      'seller_id': sellerId,
      'average_rating': 5.0,
      'review_count': reviews.length,
      'rating_distribution': {'5': reviews.length, '4': 0, '3': 0, '2': 0, '1': 0},
      'seller_rating': {
        'average_rating': 4.5,
        'review_count': 7,
        'rating_distribution': {'5': 4, '4': 3, '3': 0, '2': 0, '1': 0},
      },
      'reviews': reviews,
    };

/// Hosts the section so a test can swap the product it shows, the way the
/// product page reuses the widget when the buyer opens another listing.
class _Host extends StatefulWidget {
  final int productId;
  final ValueChanged<SellerRatingSummary>? onSummary;
  const _Host({super.key, required this.productId, this.onSummary});

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late int productId = widget.productId;
  void show(int id) => setState(() => productId = id);

  @override
  Widget build(BuildContext context) => MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SellerReviewsSection(
              sellerId: 1,
              productId: productId,
              onSummaryLoaded: widget.onSummary,
            ),
          ),
        ),
      );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('product page asks for that product only and shows its reviews', (tester) async {
    final paths = <String>[];
    SellerRatingSummary? header;

    await http.runWithClient(() async {
      await tester.pumpWidget(_Host(productId: 10, onSummary: (s) => header = s));
      await tester.pumpAndSettle();
    }, () => MockClient((request) async {
      paths.add(request.url.path);
      return http.Response(
        jsonEncode(_productPayload(10, 1, [
          _review(1, sellerId: 1, productId: 10, text: 'Tomatoes were great'),
          // A mis-tagged row must never render under product 10.
          _review(2, sellerId: 1, productId: 11, text: 'Eggplant review'),
        ])),
        200,
      );
    }));

    expect(paths, ['/api/reviews/products/10/']);
    expect(find.text('Tomatoes were great'), findsOneWidget);
    expect(find.text('Eggplant review'), findsNothing);
    // The header still gets the shop's overall rating, not the product's.
    expect(header?.reviewCount, 7);
  });

  testWidgets('a slow reply for the previous product never paints over the new one', (tester) async {
    final slowA = Completer<http.Response>();
    final hostKey = GlobalKey<_HostState>();

    await http.runWithClient(() async {
      await tester.pumpWidget(_Host(key: hostKey, productId: 10));
      await tester.pump();

      hostKey.currentState!.show(20);
      await tester.pumpAndSettle();
      expect(find.text('Product B review'), findsOneWidget);

      // Product A's reply finally lands - it must be ignored.
      slowA.complete(http.Response(
        jsonEncode(_productPayload(10, 1, [
          _review(1, sellerId: 1, productId: 10, text: 'Product A review'),
        ])),
        200,
      ));
      await tester.pumpAndSettle();
    }, () => MockClient((request) {
      if (request.url.path == '/api/reviews/products/10/') return slowA.future;
      return Future.value(http.Response(
        jsonEncode(_productPayload(20, 1, [
          _review(3, sellerId: 1, productId: 20, text: 'Product B review'),
        ])),
        200,
      ));
    }));

    expect(find.text('Product B review'), findsOneWidget);
    expect(find.text('Product A review'), findsNothing);
  });

  testWidgets('switching products clears the old reviews while loading', (tester) async {
    final pendingB = Completer<http.Response>();
    final hostKey = GlobalKey<_HostState>();

    await http.runWithClient(() async {
      await tester.pumpWidget(_Host(key: hostKey, productId: 10));
      await tester.pumpAndSettle();
      expect(find.text('Product A review'), findsOneWidget);

      hostKey.currentState!.show(20);
      await tester.pump();
      expect(find.text('Product A review'), findsNothing);

      pendingB.complete(http.Response(jsonEncode(_productPayload(20, 1, [])), 200));
      await tester.pumpAndSettle();
    }, () => MockClient((request) {
      if (request.url.path == '/api/reviews/products/20/') return pendingB.future;
      return Future.value(http.Response(
        jsonEncode(_productPayload(10, 1, [
          _review(1, sellerId: 1, productId: 10, text: 'Product A review'),
        ])),
        200,
      ));
    }));

    expect(find.text('Product A review'), findsNothing);
  });

  test('Review.fromJson keeps the exact product id', () {
    final shopLevel = Review.fromJson(_review(1, sellerId: 1, text: 'x'));
    final exact = Review.fromJson(_review(2, sellerId: 1, productId: 10, text: 'y'));
    expect(shopLevel.productId, isNull);
    expect(exact.productId, 10);
    expect(exact.productName, 'Product 10');
  });
}
