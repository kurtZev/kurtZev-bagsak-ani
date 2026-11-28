import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:bagsak_ani/localization/l10n.dart';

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
            ? l10n.couldNotOpenTheCameraPlease
            : l10n.couldNotOpenYourPhotoGallery,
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
      onError?.call(l10n.thatPhotoCouldNotBeRead);
      return null;
    }

    if (bytes.isEmpty) {
      onError?.call(
        source == ImageSource.camera
            ? l10n.noPhotoWasCapturedPleaseTry
            : l10n.thatPhotoCouldNotBeRead,
      );
      return null;
    }

    if (bytes.lengthInBytes > maxBytes) {
      final mb = (maxBytes / (1024 * 1024)).round();
      onError?.call(l10n.imageIsTooLargePleaseChoose(mb));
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
      onError?.call(l10n.youHaveReachedYourPhotoLimit);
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
      onError?.call(l10n.couldNotOpenYourPhotoGallery);
      return const [];
    }

    if (picked.isEmpty) return const [];

    final selected = picked.length > remainingSlots ? picked.sublist(0, remainingSlots) : picked;
    if (picked.length > remainingSlots) {
      onError?.call(l10n.onlyMorePhotoSCanBe(remainingSlots));
    }

    final results = <PickedImage>[];
    for (final file in selected) {
      Uint8List bytes;
      try {
        bytes = await file.readAsBytes();
      } catch (_) {
        onError?.call(l10n.onePhotoCouldNotBeRead);
        continue;
      }

      if (bytes.isEmpty) continue;

      if (bytes.lengthInBytes > maxBytes) {
        final mb = (maxBytes / (1024 * 1024)).round();
        onError?.call(l10n.onePhotoIsOverMbAnd(mb));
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
        return l10n.cameraPermissionIsOffEnableIt;
      case 'photo_access_denied':
        return l10n.photoPermissionIsOffEnableIt;
      case 'no_available_camera':
        return l10n.noCameraIsAvailableOnThis;
      case 'invalid_image':
        return l10n.thatFileIsNotAValid;
      case 'multiple_request':
        return l10n.pleaseFinishThePhotoYouAlready;
      default:
        return source == ImageSource.camera
            ? l10n.couldNotOpenTheCameraPlease
            : l10n.couldNotOpenYourPhotoGallery;
    }
  }
}
