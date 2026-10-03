import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

/// An image the user actually picked or captured.
///
/// A `null` [PickedImage] always means "no image" — the caller must leave the
/// existing state untouched and must never substitute another image.
class PickedImage {
  final Uint8List bytes;
  final String filename;

  const PickedImage({required this.bytes, required this.filename});
}

/// Matches the backend's 5MB upload ceiling.
const int kMaxImageBytes = 5 * 1024 * 1024;

/// Shared image picker for products, profiles and shop photos.
///
/// Every failure path — cancellation, denied camera/photo permission, a device
/// with no camera, an unreadable file, an oversized file — resolves to `null`
/// after reporting through [onError]. Nothing is ever invented in its place.
class AppImagePicker {
  AppImagePicker._();

  static final ImagePicker _picker = ImagePicker();

  static Future<PickedImage?> pick({
    required ImageSource source,
    void Function(String message)? onError,
    int maxWidth = 1200,
    int maxHeight = 1200,
    int imageQuality = 85,
    int maxBytes = kMaxImageBytes,
    // Only a preference: some devices open the rear camera regardless.
    CameraDevice preferredCameraDevice = CameraDevice.rear,
  }) async {
    final XFile? picked;
    try {
      picked = await _picker.pickImage(
        source: source,
        maxWidth: maxWidth.toDouble(),
        maxHeight: maxHeight.toDouble(),
        imageQuality: imageQuality,
        preferredCameraDevice: preferredCameraDevice,
      );
    } on PlatformException catch (e) {
      onError?.call(_messageForPlatformError(e, source));
      return null;
    } catch (_) {
      onError?.call(
        source == ImageSource.camera
            ? 'Could not open the camera. Please try again.'
            : 'Could not open your photo gallery. Please try again.',
      );
      return null;
    }

    // The user backed out of the camera or the gallery. Keep the current
    // image state exactly as it was.
    if (picked == null) return null;

    final Uint8List bytes;
    try {
      bytes = await picked.readAsBytes();
    } catch (_) {
      onError?.call('That photo could not be read. Please choose another.');
      return null;
    }

    if (bytes.isEmpty) {
      onError?.call(
        source == ImageSource.camera
            ? 'No photo was captured. Please try again.'
            : 'That photo could not be read. Please choose another.',
      );
      return null;
    }

    if (bytes.lengthInBytes > maxBytes) {
      final mb = (maxBytes / (1024 * 1024)).round();
      onError?.call('Image is too large. Please choose an image under ${mb}MB.');
      return null;
    }

    final name = picked.name.trim();
    return PickedImage(
      bytes: bytes,
      filename: name.isNotEmpty ? name : 'upload.jpg',
    );
  }

  /// Multi-select from the gallery, for product photo galleries.
  ///
  /// Picking more than [remainingSlots] simply truncates to that many — the
  /// caller reports the truncation, nothing is ever dropped silently without
  /// a message.  Each file goes through the same size/read checks as [pick].
  static Future<List<PickedImage>> pickMulti({
    required int remainingSlots,
    void Function(String message)? onError,
    int maxWidth = 1200,
    int maxHeight = 1200,
    int imageQuality = 85,
    int maxBytes = kMaxImageBytes,
  }) async {
    if (remainingSlots <= 0) {
      onError?.call('You have reached your photo limit for this product.');
      return const [];
    }

    final List<XFile> picked;
    try {
      picked = await _picker.pickMultiImage(
        maxWidth: maxWidth.toDouble(),
        maxHeight: maxHeight.toDouble(),
        imageQuality: imageQuality,
      );
    } on PlatformException catch (e) {
      onError?.call(_messageForPlatformError(e, ImageSource.gallery));
      return const [];
    } catch (_) {
      onError?.call('Could not open your photo gallery. Please try again.');
      return const [];
    }

    if (picked.isEmpty) return const [];

    final selected = picked.length > remainingSlots ? picked.sublist(0, remainingSlots) : picked;
    if (picked.length > remainingSlots) {
      onError?.call('Only $remainingSlots more photo(s) can be added right now; the rest were skipped.');
    }

    final results = <PickedImage>[];
    for (final file in selected) {
      Uint8List bytes;
      try {
        bytes = await file.readAsBytes();
      } catch (_) {
        onError?.call('One photo could not be read and was skipped.');
        continue;
      }

      if (bytes.isEmpty) continue;

      if (bytes.lengthInBytes > maxBytes) {
        final mb = (maxBytes / (1024 * 1024)).round();
        onError?.call('One photo is over ${mb}MB and was skipped.');
        continue;
      }

      final name = file.name.trim();
      results.add(PickedImage(bytes: bytes, filename: name.isNotEmpty ? name : 'upload.jpg'));
    }

    return results;
  }

  static String _messageForPlatformError(PlatformException e, ImageSource source) {
    switch (e.code) {
      case 'camera_access_denied':
        return 'Camera permission is off. Enable it in Settings to take a photo.';
      case 'photo_access_denied':
        return 'Photo permission is off. Enable it in Settings to choose a photo.';
      case 'no_available_camera':
        return 'No camera is available on this device.';
      case 'invalid_image':
        return 'That file is not a valid image. Please choose another.';
      case 'multiple_request':
        return 'Please finish the photo you already started.';
      default:
        return source == ImageSource.camera
            ? 'Could not open the camera. Please try again.'
            : 'Could not open your photo gallery. Please try again.';
    }
  }
}
