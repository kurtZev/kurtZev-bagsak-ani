import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../utils/media_url.dart';

/// The BagSakAni blank avatar.
///
/// This is a *UI fallback only*. It is never uploaded, never written to a
/// profile record, and never stands in for another user's photo.
class BlankAvatar extends StatelessWidget {
  final double radius;
  final Color background;
  final Color foreground;

  const BlankAvatar({
    super.key,
    this.radius = 36,
    this.background = const Color(0xFFE8F2EC),
    this.foreground = const Color(0xFF175B2A),
  });

  @override
  Widget build(BuildContext context) {
    return CircleAvatar(
      radius: radius,
      backgroundColor: background,
      child: Icon(Icons.person, size: radius * 1.05, color: foreground),
    );
  }
}

/// Renders a user's profile picture with one consistent rule across the app:
///
///   locally picked bytes  ->  show them (pending upload preview)
///   valid remote URL      ->  show it
///   anything else / error ->  BagSakAni blank avatar
///
/// It never falls back to a logo, an asset photo, or any other stand-in image.
class UserAvatar extends StatelessWidget {
  /// Bytes of an image the user just picked but that has not been uploaded yet.
  final Uint8List? pendingBytes;

  /// Stored profile image reference — absolute URL or backend media path.
  final String? imageUrl;

  final double radius;
  final Color background;
  final Color foreground;

  const UserAvatar({
    super.key,
    this.pendingBytes,
    this.imageUrl,
    this.radius = 36,
    this.background = const Color(0xFFE8F2EC),
    this.foreground = const Color(0xFF175B2A),
  });

  @override
  Widget build(BuildContext context) {
    final blank = BlankAvatar(
      radius: radius,
      background: background,
      foreground: foreground,
    );

    final size = radius * 2;

    if (pendingBytes != null && pendingBytes!.isNotEmpty) {
      return ClipOval(
        child: Image.memory(
          pendingBytes!,
          width: size,
          height: size,
          fit: BoxFit.cover,
          // A picked file that cannot be decoded falls back to blank, never to
          // some other image.
          errorBuilder: (context, error, stackTrace) => blank,
        ),
      );
    }

    final resolved = resolveMediaUrl(imageUrl);
    if (resolved.isEmpty) return blank;

    return ClipOval(
      child: Image.network(
        resolved,
        width: size,
        height: size,
        fit: BoxFit.cover,
        // Broken or unreachable remote URLs degrade to the blank avatar.
        errorBuilder: (context, error, stackTrace) => blank,
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return SizedBox(
            width: size,
            height: size,
            child: CircleAvatar(
              radius: radius,
              backgroundColor: background,
              child: SizedBox(
                width: radius * 0.5,
                height: radius * 0.5,
                child: CircularProgressIndicator(strokeWidth: 2, color: foreground),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The neutral "this product has no photo" placeholder. Purely a UI fallback —
/// it is never saved as a product's image.
class NoProductImage extends StatelessWidget {
  final double size;
  final Color color;

  const NoProductImage({
    super.key,
    this.size = 40,
    this.color = const Color(0xFFB8C2B8),
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Icon(Icons.image_outlined, size: size, color: color),
    );
  }
}
