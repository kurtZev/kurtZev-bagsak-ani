import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../models/order.dart';
import '../../models/review.dart';
import '../../services/api_service.dart';
import '../../services/review_service.dart';
import '../../widgets/responsive_layout.dart';
import '../../widgets/star_rating.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';

/// "How was your purchase?" — the buyer's post-transaction feedback form.
///
/// Reachable only for a completed order that the buyer has not reviewed yet;
/// the Django backend re-checks both before saving anything.
class WriteReviewScreen extends StatefulWidget {
  final Order order;

  /// Seller being reviewed. Defaults to the outstanding seller on the order.
  final int? sellerId;
  final String sellerName;

  /// Supplied when the buyer is editing an existing review instead of
  /// creating a new one.
  final Review? existingReview;

  const WriteReviewScreen({
    super.key,
    required this.order,
    this.sellerId,
    this.sellerName = '',
    this.existingReview,
  });

  @override
  State<WriteReviewScreen> createState() => _WriteReviewScreenState();
}

class _WriteReviewScreenState extends State<WriteReviewScreen> {
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _reviewController = TextEditingController();

  int _rating = 0;
  bool _ratingError = false;

  // Selected but not yet uploaded. Bytes are kept in memory so previews use
  // Image.memory and work identically on Flutter Web and mobile.
  final List<PickedReviewPhoto> _photos = [];
  final List<int> _removedPhotoIds = [];
  List<ReviewPhoto> _existingPhotos = [];

  bool _isPickingImage = false;
  bool _isSubmitting = false;
  double _uploadProgress = 0;
  String? _errorMessage;

  bool get _isEditing => widget.existingReview != null;

  int? get _targetSellerId =>
      widget.sellerId ??
      widget.existingReview?.sellerId ??
      widget.order.pendingReviewSellerId;

  String get _shopName {
    if (widget.sellerName.isNotEmpty) return widget.sellerName;
    if (widget.existingReview?.sellerName.isNotEmpty ?? false) {
      return widget.existingReview!.sellerName;
    }
    final pending = widget.order.reviewStatus.pendingSellers;
    if (pending.isNotEmpty && pending.first.shopName.isNotEmpty) {
      return pending.first.shopName;
    }
    return widget.order.sellerName.isNotEmpty
        ? widget.order.sellerName
        : 'this seller';
  }

  @override
  void initState() {
    super.initState();
    final existing = widget.existingReview;
    if (existing != null) {
      _rating = existing.rating;
      _reviewController.text = existing.reviewText;
      _existingPhotos = List.of(existing.photos);
    }
    _reviewController.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    _reviewController.removeListener(_onTextChanged);
    _reviewController.dispose();
    super.dispose();
  }

  void _onTextChanged() => setState(() {});

  int get _photoCount =>
      _photos.length +
      _existingPhotos.where((p) => !_removedPhotoIds.contains(p.id)).length;

  // ==========================================
  // PHOTO SELECTION
  // ==========================================

  Future<void> _showPhotoSourceSheet() async {
    if (_photoCount >= kMaxReviewPhotos) {
      _showMessage('You can attach up to $kMaxReviewPhotos photos.');
      return;
    }

    // The camera is unavailable on desktop browsers, so on web the gallery
    // picker is opened directly rather than offering a dead option.
    if (kIsWeb) {
      await _pickPhotos(ImageSource.gallery);
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.lg,
            AppSpace.lg,
            AppSpace.lg,
            AppSpace.sm,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Add a photo', style: context.text.titleLarge),
              const SizedBox(height: AppSpace.md),
              ListTile(
                leading: _sheetIcon(Icons.camera_alt_outlined),
                title: const Text('Take a photo'),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  await _pickPhotos(ImageSource.camera);
                },
              ),
              ListTile(
                leading: _sheetIcon(Icons.photo_library_outlined),
                title: const Text('Choose from gallery'),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  await _pickPhotos(ImageSource.gallery);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sheetIcon(IconData icon) {
    return Container(
      padding: const EdgeInsets.all(AppSpace.sm),
      decoration: BoxDecoration(
        color: AppColors.elevatedSurface,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Icon(icon, color: AppColors.primaryGreen),
    );
  }

  Future<void> _pickPhotos(ImageSource source) async {
    final remaining = kMaxReviewPhotos - _photoCount;
    if (remaining <= 0) {
      _showMessage('You can attach up to $kMaxReviewPhotos photos.');
      return;
    }

    setState(() => _isPickingImage = true);
    try {
      // maxWidth/maxHeight/imageQuality make image_picker resize and
      // re-compress before the bytes ever reach us.
      final List<XFile> picked;
      if (source == ImageSource.gallery) {
        picked = await _picker.pickMultiImage(
          maxWidth: 1280,
          maxHeight: 1280,
          imageQuality: 82,
        );
      } else {
        final single = await _picker.pickImage(
          source: ImageSource.camera,
          maxWidth: 1280,
          maxHeight: 1280,
          imageQuality: 82,
        );
        picked = single == null ? <XFile>[] : [single];
      }

      if (picked.isEmpty) return;

      final accepted = <PickedReviewPhoto>[];
      final rejected = <String>[];

      for (final file in picked.take(remaining)) {
        final bytes = await file.readAsBytes();
        final photo = PickedReviewPhoto(bytes: bytes, fileName: file.name);

        if (bytes.isEmpty) {
          rejected.add('${file.name} could not be read.');
          continue;
        }
        if (!kAllowedPhotoExtensions.contains(photo.extension)) {
          rejected.add('${file.name} is not a supported image format.');
          continue;
        }
        if (photo.sizeInBytes > kMaxReviewPhotoBytes) {
          rejected.add('${file.name} is larger than 5MB.');
          continue;
        }
        accepted.add(photo);
      }

      if (!mounted) return;
      setState(() => _photos.addAll(accepted));

      if (picked.length > remaining) {
        _showMessage(
          'Only $kMaxReviewPhotos photos can be attached to a review.',
        );
      } else if (rejected.isNotEmpty) {
        _showMessage(rejected.first);
      }
    } catch (e) {
      _showMessage('Could not open your photos. Please try again.');
    } finally {
      if (mounted) setState(() => _isPickingImage = false);
    }
  }

  void _removePickedPhoto(int index) {
    setState(() => _photos.removeAt(index));
  }

  void _removeExistingPhoto(ReviewPhoto photo) {
    setState(() => _removedPhotoIds.add(photo.id));
  }

  // ==========================================
  // SUBMISSION
  // ==========================================

  Future<void> _submit() async {
    if (_rating == 0) {
      setState(() => _ratingError = true);
      return;
    }

    final sellerId = _targetSellerId;
    if (sellerId == null || sellerId <= 0) {
      setState(() => _errorMessage = 'This order has no seller to review.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _uploadProgress = 0;
      _errorMessage = null;
      _ratingError = false;
    });

    try {
      final Review saved;
      if (_isEditing) {
        saved = await reviewService.updateReview(
          reviewId: widget.existingReview!.id,
          rating: _rating,
          reviewText: _reviewController.text,
          newPhotos: _photos,
          removePhotoIds: _removedPhotoIds,
          onProgress: _onUploadProgress,
        );
      } else {
        saved = await reviewService.submitReview(
          orderId: int.tryParse(widget.order.id) ?? 0,
          sellerId: sellerId,
          rating: _rating,
          reviewText: _reviewController.text,
          photos: _photos,
          onProgress: _onUploadProgress,
        );
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          backgroundColor: AppColors.primaryGreen,
          content: Text(
            _isEditing ? 'Review saved' : 'Thank you! Review posted',
          ),
        ),
      );
      Navigator.pop(context, saved);
    } on UnauthorizedException {
      _failWith(
        'Your session has expired. Please log in again to post your review.',
      );
    } on NetworkException catch (e) {
      _failWith(e.message);
    } on ApiException catch (e) {
      _failWith(e.message);
    } catch (_) {
      _failWith(
        'Something went wrong while submitting your review. Please try again.',
      );
    }
  }

  void _onUploadProgress(double progress) {
    if (mounted) setState(() => _uploadProgress = progress);
  }

  void _failWith(String message) {
    if (!mounted) return;
    setState(() {
      _isSubmitting = false;
      _uploadProgress = 0;
      _errorMessage = message;
    });
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showAppSnackBar(SnackBar(content: Text(message)));
  }

  // ==========================================
  // UI
  // ==========================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: ResponsiveBreakpoints.formMaxWidth,
            ),
            child: Column(
              children: [
                _buildHeader(),
                Expanded(
                  child: SingleChildScrollView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.lg,
                      AppSpace.lg,
                      AppSpace.lg,
                      AppSpace.xl,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildPromptCard(),
                        const SizedBox(height: AppSpace.lg),
                        _buildWrittenReviewSection(),
                        const SizedBox(height: AppSpace.lg),
                        _buildPhotoSection(),
                        if (_errorMessage != null) ...[
                          const SizedBox(height: AppSpace.lg),
                          _buildErrorBanner(),
                        ],
                        const SizedBox(height: AppSpace.xl),
                        _buildActions(),
                      ],
                    ),
                  ),
                ),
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
      padding: const EdgeInsets.fromLTRB(
        AppSpace.xs,
        AppSpace.sm,
        AppSpace.lg,
        AppSpace.sm,
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: _isSubmitting ? null : () => Navigator.pop(context),
            tooltip: 'Back',
            icon: Icon(
              Icons.arrow_back_rounded,
              color: AppColors.brightAccent,
              size: 28,
            ),
          ),
          const SizedBox(width: AppSpace.sm),
          Flexible(
            child: Text(
              _isEditing ? 'Edit review' : 'Write a review',
              style: context.text.titleLarge!.copyWith(
                color: AppColors.primaryText,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPromptCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.lg,
        vertical: AppSpace.xl,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Text(
            'How was your order?',
            textAlign: TextAlign.center,
            style: context.text.titleLarge!.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: AppSpace.xs),
          Text(
            _shopName,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: AppTextSize.bodyLarge,
              color: AppColors.secondaryText,
            ),
          ),
          const SizedBox(height: AppSpace.lg),
          // Each star takes its size plus 12% padding; shrink on very narrow
          // phones instead of overflowing the card.
          LayoutBuilder(
            builder: (context, constraints) => StarRatingSelector(
              rating: _rating,
              size: (constraints.maxWidth / (5 * 1.12)).clamp(32.0, 46.0).floorToDouble(),
              activeColor: AppColors.brightAccent,
              inactiveColor: AppColors.brightAccent,
              onChanged: _isSubmitting
                  ? (_) {}
                  : (value) => setState(() {
                      _rating = value;
                      _ratingError = false;
                    }),
              errorText: _ratingError
                  ? 'Please select a star rating before submitting.'
                  : null,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWrittenReviewSection() {
    final length = _reviewController.text.characters.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Your review (optional)', style: context.text.titleMedium),
        const SizedBox(height: AppSpace.sm),
        TextField(
          controller: _reviewController,
          enabled: !_isSubmitting,
          maxLines: 5,
          maxLength: kMaxReviewTextLength,
          // The counter is rendered below so the field keeps the app's styling.
          buildCounter:
              (_, {required currentLength, required isFocused, maxLength}) =>
                  null,
          textCapitalization: TextCapitalization.sentences,
          // Keeps the counter below the field in view above the keyboard.
          scrollPadding: const EdgeInsets.only(bottom: 96),
          style: const TextStyle(fontSize: AppTextSize.bodyLarge, height: 1.5),
          decoration: InputDecoration(
            hintText: 'e.g. Very fresh, and the seller was kind.',
            hintStyle: TextStyle(
              fontSize: AppTextSize.bodyLarge,
              color: AppColors.secondaryText,
            ),
            enabledBorder: _fieldBorder(AppColors.inputBorder),
            disabledBorder: _fieldBorder(AppColors.border),
            focusedBorder: _fieldBorder(AppColors.primaryGreen, width: 2),
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        Align(
          alignment: Alignment.centerRight,
          child: Text(
            '$length / $kMaxReviewTextLength',
            style: TextStyle(
              fontSize: AppTextSize.caption,
              color: length >= kMaxReviewTextLength
                  ? AppColors.error
                  : AppColors.secondaryText,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPhotoSection() {
    final keptExisting = _existingPhotos
        .where((photo) => !_removedPhotoIds.contains(photo.id))
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Add photos (optional)',
                style: context.text.titleMedium,
              ),
            ),
            if (_photoCount > 0)
              Text(
                '$_photoCount / $kMaxReviewPhotos',
                style: context.text.bodySmall,
              ),
          ],
        ),
        const SizedBox(height: AppSpace.md),

        // Nothing picked yet: the large add tile with the tip beside it.
        if (_photoCount == 0)
          LayoutBuilder(
            builder: (context, constraints) {
              // Tip text width left beside the 128dp tile, gap and bulb.
              final besideWidth = constraints.maxWidth - 128 - AppSpace.lg - 52;
              final fitsBeside = besideWidth >= MediaQuery.textScalerOf(context).scale(120);
              if (fitsBeside) {
                return Row(
                  children: [
                    _buildAddPhotoTile(large: true),
                    const SizedBox(width: AppSpace.lg),
                    Expanded(child: _buildPhotoTip()),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildAddPhotoTile(large: true),
                  const SizedBox(height: AppSpace.md),
                  _buildPhotoTip(),
                ],
              );
            },
          )
        else
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              // ALREADY UPLOADED (edit mode)
              for (final photo in keptExisting)
                _buildThumbnail(
                  child: Image.network(
                    photo.imageUrl,
                    frameBuilder: skeletonImageFrameBuilder,
                    width: 84,
                    height: 84,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) => Container(
                      width: 84,
                      height: 84,
                      color: AppColors.inputBackground,
                      child: Icon(
                        Icons.broken_image_outlined,
                        color: AppColors.secondaryText,
                      ),
                    ),
                  ),
                  onRemove: _isSubmitting
                      ? null
                      : () => _removeExistingPhoto(photo),
                ),

              // NEWLY PICKED — Image.memory keeps this identical on web and mobile
              for (var i = 0; i < _photos.length; i++)
                _buildThumbnail(
                  child: Image.memory(
                    _photos[i].bytes,
                    width: 84,
                    height: 84,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) => Container(
                      width: 84,
                      height: 84,
                      color: AppColors.inputBackground,
                      child: Icon(
                        Icons.broken_image_outlined,
                        color: AppColors.secondaryText,
                      ),
                    ),
                  ),
                  onRemove: _isSubmitting ? null : () => _removePickedPhoto(i),
                ),

              if (_photoCount < kMaxReviewPhotos) _buildAddPhotoTile(),
            ],
          ),
      ],
    );
  }

  Widget _buildThumbnail({required Widget child, VoidCallback? onRemove}) {
    return SizedBox(
      width: 100,
      height: 100,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 16,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.lg),
              child: child,
            ),
          ),
          if (onRemove != null)
            Positioned(
              right: 0,
              top: 0,
              child: Semantics(
                button: true,
                label: 'Remove photo',
                excludeSemantics: true,
                // A 48dp hit area around the 32dp badge.
                child: GestureDetector(
                  onTap: onRemove,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpace.sm),
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: AppColors.error,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.surface, width: 2),
                      ),
                      child: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: AppColors.onPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Dashed "Add photo" tile. [large] is the roomy first-photo version; the
  /// compact one sits in the thumbnail row at the same size as a photo.
  Widget _buildAddPhotoTile({bool large = false}) {
    final double side = large ? 128 : 84;
    final radius = BorderRadius.circular(AppRadius.lg);

    return Padding(
      padding: EdgeInsets.only(top: large ? 0 : AppSpace.lg),
      child: Semantics(
        button: true,
        label: 'Add photo',
        excludeSemantics: true,
        child: CustomPaint(
          foregroundPainter: _DashedBorderPainter(
            color: AppColors.primaryGreen,
            radius: AppRadius.lg,
          ),
          child: Material(
            color: AppColors.surface,
            borderRadius: radius,
            child: InkWell(
              borderRadius: radius,
              onTap: (_isSubmitting || _isPickingImage)
                  ? null
                  : _showPhotoSourceSheet,
              child: Container(
                width: side,
                // Grows taller rather than clipping its label at large text sizes.
                constraints: BoxConstraints(minHeight: large ? 104 : side),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(
                  vertical: AppSpace.md,
                  horizontal: AppSpace.xs,
                ),
                child: _isPickingImage
                    ? SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: AppColors.brightAccent,
                        ),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.add_a_photo_outlined,
                            size: large ? 36 : 28,
                            color: AppColors.brightAccent,
                          ),
                          const SizedBox(height: AppSpace.sm),
                          Text(
                            'Add photo',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: large
                                  ? AppTextSize.body
                                  : AppTextSize.small,
                              fontWeight: FontWeight.w600,
                              color: AppColors.primaryText,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPhotoTip() {
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: AppColors.elevatedSurface,
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.lightbulb_outline_rounded,
            size: 22,
            color: AppColors.brightAccent,
          ),
        ),
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: Text(
            'Tip: Add a photo to help others see your experience!',
            style: TextStyle(
              fontSize: AppTextSize.body,
              height: 1.4,
              color: AppColors.secondaryText,
            ),
          ),
        ),
      ],
    );
  }

  OutlineInputBorder _fieldBorder(Color color, {double width = 1}) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.lg),
      borderSide: BorderSide(color: color, width: width),
    );
  }

  Widget _buildErrorBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.errorSoft,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.error),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 22, color: AppColors.error),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Text(
              _errorMessage!,
              style: TextStyle(
                fontSize: AppTextSize.body,
                height: 1.4,
                color: AppColors.error,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActions() {
    return Column(
      children: [
        if (_isSubmitting && _photos.isNotEmpty) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: LinearProgressIndicator(
              value: _uploadProgress == 0 ? null : _uploadProgress,
              minHeight: 6,
              backgroundColor: AppColors.inputBackground,
              valueColor: AlwaysStoppedAnimation(AppColors.primaryGreen),
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            'Uploading ${_photos.length} photo${_photos.length == 1 ? '' : 's'}…',
            style: TextStyle(
              fontSize: AppTextSize.body,
              color: AppColors.secondaryText,
            ),
          ),
          const SizedBox(height: AppSpace.md),
        ],

        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: _isSubmitting ? null : _submit,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryGreen,
              foregroundColor: AppColors.onPrimary,
              // Stays green while posting so the spinner reads as progress,
              // not as a disabled button.
              disabledBackgroundColor: AppColors.primaryGreen.withValues(
                alpha: 0.7,
              ),
              disabledForegroundColor: AppColors.onPrimary,
              minimumSize: const Size.fromHeight(58),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpace.xl,
                vertical: AppSpace.md,
              ),
              shape: const StadiumBorder(),
            ),
            child: _isSubmitting
                ? SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: AppColors.onPrimary,
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          _isEditing ? 'Save' : 'Post review',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: AppTextSize.bodyLarge,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (!_isEditing) ...[
                        const SizedBox(width: AppSpace.sm),
                        const Icon(Icons.arrow_forward_rounded, size: 24),
                      ],
                    ],
                  ),
          ),
        ),

        const SizedBox(height: AppSpace.md),

        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.pop(context),
          style: TextButton.styleFrom(
            foregroundColor: AppColors.secondaryText,
            minimumSize: const Size.fromHeight(48),
          ),
          child: Text(
            _isEditing ? 'Cancel' : 'Not now',
            style: const TextStyle(
              fontSize: AppTextSize.body,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

/// Dashed rounded outline for the "Add photo" tile.
class _DashedBorderPainter extends CustomPainter {
  _DashedBorderPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  static const double _dash = 6;
  static const double _gap = 5;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    final rrect = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(0.75),
      Radius.circular(radius),
    );

    for (final metric in (Path()..addRRect(rrect)).computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = (distance + _dash).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance = end + _gap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}
