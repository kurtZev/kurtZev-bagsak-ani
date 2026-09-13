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
      widget.sellerId ?? widget.existingReview?.sellerId ?? widget.order.pendingReviewSellerId;

  String get _shopName {
    if (widget.sellerName.isNotEmpty) return widget.sellerName;
    if (widget.existingReview?.sellerName.isNotEmpty ?? false) {
      return widget.existingReview!.sellerName;
    }
    final pending = widget.order.reviewStatus.pendingSellers;
    if (pending.isNotEmpty && pending.first.shopName.isNotEmpty) {
      return pending.first.shopName;
    }
    return widget.order.sellerName.isNotEmpty ? widget.order.sellerName : 'this seller';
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
      _photos.length + _existingPhotos.where((p) => !_removedPhotoIds.contains(p.id)).length;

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
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Add a Product Photo',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kReviewTextDark),
              ),
              const SizedBox(height: 4),
              const Text(
                'Show other buyers what you actually received',
                style: TextStyle(fontSize: 12, color: kReviewSoftText),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: _sheetIcon(Icons.camera_alt_outlined),
                title: const Text(
                  'Take Photo with Camera',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  await _pickPhotos(ImageSource.camera);
                },
              ),
              ListTile(
                leading: _sheetIcon(Icons.photo_library_outlined),
                title: const Text(
                  'Choose from Photo Gallery',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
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
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: kReviewLightGreen,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(icon, color: kReviewDarkGreen),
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
        _showMessage('Only $kMaxReviewPhotos photos can be attached to a review.');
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
          backgroundColor: kReviewDarkGreen,
          content: Text(
            _isEditing
                ? 'Your review has been updated.'
                : 'Thank you! Your review has been submitted.',
          ),
        ),
      );
      Navigator.pop(context, saved);
    } on UnauthorizedException {
      _failWith('Your session has expired. Please log in again to post your review.');
    } on NetworkException catch (e) {
      _failWith(e.message);
    } on ApiException catch (e) {
      _failWith(e.message);
    } catch (_) {
      _failWith('Something went wrong while submitting your review. Please try again.');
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
    ScaffoldMessenger.of(context).showAppSnackBar(SnackBar(content: Text(message)));
  }

  // ==========================================
  // UI
  // ==========================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F9F7),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: ResponsiveBreakpoints.formMaxWidth),
            child: Column(
              children: [
                _buildHeader(),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildPromptCard(),
                        const SizedBox(height: 16),
                        _buildWrittenReviewSection(),
                        const SizedBox(height: 18),
                        _buildPhotoSection(),
                        if (_errorMessage != null) ...[
                          const SizedBox(height: 16),
                          _buildErrorBanner(),
                        ],
                        const SizedBox(height: 22),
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
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(4, 8, 14, 8),
      child: Row(
        children: [
          IconButton(
            onPressed: _isSubmitting ? null : () => Navigator.pop(context),
            icon: const Icon(Icons.arrow_back_ios_new_rounded, color: kReviewDarkGreen, size: 20),
          ),
          const SizedBox(width: 2),
          Flexible(
            child: Text(
              _isEditing ? 'Edit Review' : 'Leave a Review',
              style: const TextStyle(
                color: kReviewDarkGreen,
                fontSize: 19,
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
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: kReviewBorder),
      ),
      child: Column(
        children: [
          const Text(
            'How was your purchase?',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: kReviewTextDark,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Order #${widget.order.orderNumber} • $_shopName',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: kReviewSoftText),
          ),
          const SizedBox(height: 18),
          StarRatingSelector(
            rating: _rating,
            onChanged: _isSubmitting
                ? (_) {}
                : (value) => setState(() {
                      _rating = value;
                      _ratingError = false;
                    }),
            errorText: _ratingError ? 'Please select a star rating before submitting.' : null,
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
        const Text(
          'Share your experience (optional)',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: kReviewTextDark),
        ),
        const SizedBox(height: 6),
        const Text(
          'Tell other buyers about the product quality, how the seller communicated, '
          'whether the listing was accurate, and how the transaction went overall.',
          style: TextStyle(fontSize: 11.5, height: 1.45, color: kReviewSoftText),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _reviewController,
          enabled: !_isSubmitting,
          maxLines: 5,
          maxLength: kMaxReviewTextLength,
          // The counter is rendered below so the field keeps the app's styling.
          buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
          style: const TextStyle(fontSize: 13, height: 1.5),
          decoration: const InputDecoration(
            hintText: 'e.g. Fresh products and the seller was very responsive.',
            hintStyle: TextStyle(fontSize: 12.5, color: Color(0xFF9AA79E)),
          ),
        ),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerRight,
          child: Text(
            '$length / $kMaxReviewTextLength',
            style: TextStyle(
              fontSize: 11,
              color: length >= kMaxReviewTextLength ? const Color(0xFFC0392B) : kReviewSoftText,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPhotoSection() {
    final keptExisting =
        _existingPhotos.where((photo) => !_removedPhotoIds.contains(photo.id)).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: const Text(
                'Add Product Photos',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: kReviewTextDark),
              ),
            ),
            const Spacer(),
            Flexible(
              child: Text(
                '$_photoCount / $kMaxReviewPhotos',
                style: const TextStyle(fontSize: 11, color: kReviewSoftText),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        const Text(
          'Optional. JPG, PNG or WEBP, up to 5MB each.',
          style: TextStyle(fontSize: 11.5, color: kReviewSoftText),
        ),
        const SizedBox(height: 10),

        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            // ALREADY UPLOADED (edit mode)
            for (final photo in keptExisting)
              _buildThumbnail(
                child: Image.network(
                  photo.imageUrl,
                  width: 84,
                  height: 84,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) => Container(
                    width: 84,
                    height: 84,
                    color: kReviewVeryLight,
                    child: const Icon(Icons.broken_image_outlined, color: kReviewSoftText),
                  ),
                ),
                onRemove: _isSubmitting ? null : () => _removeExistingPhoto(photo),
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
                    color: kReviewVeryLight,
                    child: const Icon(Icons.broken_image_outlined, color: kReviewSoftText),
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
      width: 92,
      height: 92,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 8,
            child: ClipRRect(borderRadius: BorderRadius.circular(12), child: child),
          ),
          if (onRemove != null)
            Positioned(
              right: 0,
              top: 0,
              child: GestureDetector(
                onTap: onRemove,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: const BoxDecoration(
                    color: Color(0xFFC0392B),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.close_rounded, size: 14, color: Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAddPhotoTile() {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: GestureDetector(
        onTap: (_isSubmitting || _isPickingImage) ? null : _showPhotoSourceSheet,
        child: Container(
          width: 84,
          height: 84,
          decoration: BoxDecoration(
            color: kReviewVeryLight,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: kReviewBorder),
          ),
          child: _isPickingImage
              ? const Center(
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: kReviewDarkGreen),
                  ),
                )
              : const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.add_a_photo_outlined, size: 22, color: kReviewDarkGreen),
                    SizedBox(height: 4),
                    Text('Add Photo', style: TextStyle(fontSize: 9.5, color: kReviewSoftText)),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildErrorBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFDECEA),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFF5C6C2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline_rounded, size: 18, color: Color(0xFFC0392B)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _errorMessage!,
              style: const TextStyle(fontSize: 12, height: 1.4, color: Color(0xFFA5352A)),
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
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: _uploadProgress == 0 ? null : _uploadProgress,
              minHeight: 6,
              backgroundColor: kReviewVeryLight,
              valueColor: const AlwaysStoppedAnimation(kReviewDarkGreen),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Uploading ${_photos.length} photo${_photos.length == 1 ? '' : 's'}…',
            style: const TextStyle(fontSize: 11.5, color: kReviewSoftText),
          ),
          const SizedBox(height: 12),
        ],

        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: _isSubmitting ? null : _submit,
            style: ElevatedButton.styleFrom(
              backgroundColor: kReviewDarkGreen,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(50),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            child: _isSubmitting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : Text(
                    _isEditing ? 'Save Changes' : 'Submit Review',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
          ),
        ),

        const SizedBox(height: 10),

        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.pop(context),
          style: TextButton.styleFrom(
            foregroundColor: kReviewSoftText,
            minimumSize: const Size.fromHeight(44),
          ),
          child: Text(
            _isEditing ? 'Cancel' : 'Not Now',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}
