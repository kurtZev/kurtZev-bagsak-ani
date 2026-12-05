import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

/// Step-by-step freshness scanner diagnostics, printed in debug builds only
/// (compiled out of release builds). Never pass tokens, keys or personal data.
void scanLog(String message) {
  if (kDebugMode) debugPrint('[FreshnessScan] $message');
}

/// The image type from its first bytes, independent of the file name.
String imageTypeOf(Uint8List bytes) {
  if (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return 'image/jpeg';
  if (bytes.length >= 4 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) {
    return 'image/png';
  }
  if (bytes.length >= 12 &&
      String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
      String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP') {
    return 'image/webp';
  }
  if (bytes.length >= 12 && String.fromCharCodes(bytes.sublist(4, 8)) == 'ftyp') return 'image/heic';
  return 'unknown';
}

/// Logs a picked photo: source, name, type, pixel size and byte size.
/// Reading the size only parses the header; nothing is decoded in release.
Future<void> logPickedImage(String source, Uint8List bytes, String name) async {
  if (!kDebugMode) return;
  var dimensions = '?x?';
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    dimensions = '${descriptor.width}x${descriptor.height}';
    descriptor.dispose();
    buffer.dispose();
  } catch (_) {
    // Some renderers cannot read the header without decoding; the backend
    // logs the dimensions it received as well.
  }
  scanLog('Image selected via $source: "$name" ${imageTypeOf(bytes)} $dimensions ${bytes.length} bytes');
}
