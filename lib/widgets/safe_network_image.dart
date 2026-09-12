import 'package:flutter/material.dart';

import '../utils/media_url.dart';

/// A remote image that degrades to a neutral placeholder instead of throwing.
///
/// Backends hand us several flavours of "no image": an empty string, a JSON
/// null that stringifies to `"null"`, and relative media paths. Passing any of
/// those straight to [Image.network] raises `Invalid argument(s): No host
/// specified in URI`, and the resulting error box is laid out at its own
/// unbounded size — which overflows whatever [Row] it sits in. Routing every
/// remote image through here keeps both failures off the screen.
///
/// [resolveMediaUrl] absolutises relative backend paths and returns an empty
/// string for the unusable ones; Supabase Storage and other absolute URLs pass
/// through untouched. An empty result always means "this record has no image" —
/// it never substitutes a stand-in photo.
class SafeNetworkImage extends StatelessWidget {
  final String? source;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? borderRadius;
  final double placeholderIconSize;

  const SafeNetworkImage({
    super.key,
    required this.source,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.placeholderIconSize = 24,
  });

  static const Color _placeholderBg = Color(0xFFF1F5F2);
  static const Color _placeholderIcon = Color(0xFFB8C2B8);

  Widget _placeholder() {
    return Container(
      width: width,
      height: height,
      color: _placeholderBg,
      alignment: Alignment.center,
      child: Icon(
        Icons.image_outlined,
        size: placeholderIconSize,
        color: _placeholderIcon,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final url = resolveMediaUrl(source);

    final Widget image = url.isEmpty
        ? _placeholder()
        : Image.network(
            url,
            width: width,
            height: height,
            fit: fit,
            errorBuilder: (context, error, stackTrace) => _placeholder(),
            // Holding the placeholder's footprint while bytes arrive keeps the
            // surrounding layout from reflowing once the photo lands.
            loadingBuilder: (context, child, progress) =>
                progress == null ? child : _placeholder(),
          );

    if (borderRadius == null) return image;
    return ClipRRect(borderRadius: borderRadius!, child: image);
  }
}
