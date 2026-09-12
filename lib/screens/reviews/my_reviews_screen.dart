import 'package:flutter/material.dart';

import '../../models/review.dart';
import '../../services/api_service.dart';
import '../../services/review_service.dart';
import '../../widgets/responsive_layout.dart';
import '../../widgets/review_card.dart';
import '../../widgets/star_rating.dart';

/// Every review the signed-in buyer has written.
class MyReviewsScreen extends StatefulWidget {
  const MyReviewsScreen({super.key});

  @override
  State<MyReviewsScreen> createState() => _MyReviewsScreenState();
}

class _MyReviewsScreenState extends State<MyReviewsScreen> {
  List<Review> _reviews = [];
  bool _isLoading = true;
  String? _errorMessage;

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
      final reviews = await reviewService.getMyReviews();
      if (!mounted) return;
      setState(() {
        _reviews = reviews;
        _isLoading = false;
      });
    } on UnauthorizedException {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Please log in again to see your reviews.';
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
        _errorMessage = 'We could not load your reviews. Please try again.';
        _isLoading = false;
      });
    }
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
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(4, 8, 14, 8),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: kReviewDarkGreen,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 2),
                      const Text(
                        'My Reviews',
                        style: TextStyle(
                          color: kReviewDarkGreen,
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(child: _buildBody()),
              ],
            ),
          ),
        ),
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
                style: const TextStyle(fontSize: 12.5, color: kReviewSoftText, height: 1.4),
              ),
              const SizedBox(height: 14),
              ElevatedButton(
                onPressed: _load,
                style: ElevatedButton.styleFrom(
                  backgroundColor: kReviewDarkGreen,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(120, 42),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Retry', style: TextStyle(fontSize: 13)),
              ),
            ],
          ),
        ),
      );
    }

    if (_reviews.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: EmptyReviewsPlaceholder(
            message: 'You have not reviewed any orders yet.\n'
                'Once an order is completed you can rate the seller from your order history.',
          ),
        ),
      );
    }

    return RefreshIndicator(
      color: kReviewDarkGreen,
      onRefresh: _load,
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          14,
          14,
          14,
          Responsive.isMobile(context) ? 20 : 28,
        ),
        children: _reviews
            .map((review) => ReviewCard(review: review, showSellerName: true))
            .toList(),
      ),
    );
  }
}
