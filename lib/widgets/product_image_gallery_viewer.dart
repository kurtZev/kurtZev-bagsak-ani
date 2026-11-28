import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// Full-screen, swipeable, zoomable viewer for a product's photo gallery.
///
/// Opened by tapping the product image or a thumbnail; starts on whichever
/// photo was tapped. Uses stock `PageView` + `InteractiveViewer` (the same
/// pinch-zoom pattern already used for chat image previews) rather than a new
/// photo-viewer package.
class ProductImageGalleryViewer extends StatefulWidget {
  final List<String> imageUrls;
  final int initialIndex;

  const ProductImageGalleryViewer({
    super.key,
    required this.imageUrls,
    this.initialIndex = 0,
  });

  static Future<void> open(
    BuildContext context, {
    required List<String> imageUrls,
    int initialIndex = 0,
  }) {
    if (imageUrls.isEmpty) return Future.value();
    return Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.black,
        pageBuilder: (context, animation, secondaryAnimation) => FadeTransition(
          opacity: animation,
          child: ProductImageGalleryViewer(
            imageUrls: imageUrls,
            initialIndex: initialIndex.clamp(0, imageUrls.length - 1),
          ),
        ),
      ),
    );
  }

  @override
  State<ProductImageGalleryViewer> createState() => _ProductImageGalleryViewerState();
}

class _ProductImageGalleryViewerState extends State<ProductImageGalleryViewer> {
  late final PageController _controller;
  late int _currentIndex;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _controller = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            PageView.builder(
              controller: _controller,
              itemCount: widget.imageUrls.length,
              onPageChanged: (index) => setState(() => _currentIndex = index),
              itemBuilder: (context, index) {
                return InteractiveViewer(
                  minScale: 1,
                  maxScale: 4,
                  child: Center(
                    child: Image.network(
                      widget.imageUrls[index],
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, stackTrace) => Icon(
                        Icons.image_outlined,
                        size: 70,
                        color: AppColors.onPrimary.withValues(alpha: 0.38),
                      ),
                    ),
                  ),
                );
              },
            ),
            Positioned(
              top: 8,
              left: 8,
              child: IconButton(
                tooltip: l10n.close,
                onPressed: () => Navigator.of(context).pop(),
                icon: Icon(Icons.close, color: AppColors.onPrimary, size: 28),
              ),
            ),
            if (widget.imageUrls.length > 1)
              Positioned(
                top: 16,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.xs),
                    decoration: BoxDecoration(
                      color: AppColors.shadow.withValues(alpha: 0.54),
                      borderRadius: BorderRadius.circular(AppRadius.lg),
                    ),
                    child: Text(
                      '${_currentIndex + 1} / ${widget.imageUrls.length}',
                      style: TextStyle(color: AppColors.onPrimary, fontWeight: FontWeight.w600, fontSize: AppTextSize.small),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
