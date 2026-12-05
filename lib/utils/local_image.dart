import 'dart:io' show File;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

/// Shows an image the user just picked, from the `path` image_picker gave.
///
/// On Android/iOS that path is a file on the device. On Flutter Web there is
/// no filesystem: image_picker returns a `blob:` URL instead, which the
/// browser loads like any other URL, so it goes through [Image.network].
Widget localPickedImage(
  String path, {
  double? width,
  double? height,
  BoxFit? fit,
  ImageErrorWidgetBuilder? errorBuilder,
}) {
  if (kIsWeb) {
    return Image.network(path, width: width, height: height, fit: fit, errorBuilder: errorBuilder);
  }
  return Image.file(File(path), width: width, height: height, fit: fit, errorBuilder: errorBuilder);
}
