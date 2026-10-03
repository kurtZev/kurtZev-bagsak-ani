import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

/// Quick checks on a verification photo before it is uploaded, so a seller
/// can retake an obviously unusable picture straight away.
///
/// These are only hints for the user. They prove nothing about the ID:
/// whether a document is genuine is decided by the backend and ID Analyzer.
class ImageQualityReport {
  /// Problems that make the photo unusable (it is not sent).
  final List<String> blocking;

  /// Likely problems; the seller may still choose to use the photo.
  final List<String> warnings;

  const ImageQualityReport({this.blocking = const [], this.warnings = const []});

  bool get isUsable => blocking.isEmpty;
  bool get isClean => blocking.isEmpty && warnings.isEmpty;
}

typedef ImageQualityCheck = Future<ImageQualityReport> Function(Uint8List bytes, {required int minShortSide});

class ImageQualityChecker {
  ImageQualityChecker._();

  /// Width of the grayscale sample the sharpness and light checks run on.
  static const int _sampleWidth = 256;

  // Variance of the Laplacian below this reads as blurry; even, dark or
  // washed-out pictures get the brightness messages instead.
  static const double blurThreshold = 30;
  static const double darkThreshold = 45;
  static const double brightThreshold = 230;
  static const double flatThreshold = 6;

  static Future<ImageQualityReport> check(Uint8List bytes, {required int minShortSide}) async {
    if (bytes.isEmpty) {
      return const ImageQualityReport(blocking: ['No photo was taken. Please try again.']);
    }
    try {
      final full = await ui.instantiateImageCodec(bytes);
      final fullFrame = await full.getNextFrame();
      final width = fullFrame.image.width;
      final height = fullFrame.image.height;
      fullFrame.image.dispose();

      final sampleW = math.min(_sampleWidth, width);
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: sampleW);
      final frame = await codec.getNextFrame();
      final rgba = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final sampleH = frame.image.height;
      frame.image.dispose();
      if (rgba == null) {
        return const ImageQualityReport(blocking: ['This photo could not be read. Please take it again.']);
      }

      final luminance = Uint8List(sampleW * sampleH);
      final pixels = rgba.buffer.asUint8List();
      for (var i = 0; i < luminance.length; i++) {
        final p = i * 4;
        luminance[i] = ((pixels[p] * 299 + pixels[p + 1] * 587 + pixels[p + 2] * 114) ~/ 1000);
      }
      return evaluate(
        width: width,
        height: height,
        luminance: luminance,
        sampleWidth: sampleW,
        sampleHeight: sampleH,
        minShortSide: minShortSide,
      );
    } catch (_) {
      return const ImageQualityReport(blocking: ['This photo could not be read. Please take it again.']);
    }
  }

  /// The checks themselves, on a grayscale sample of the photo.
  @visibleForTesting
  static ImageQualityReport evaluate({
    required int width,
    required int height,
    required Uint8List luminance,
    required int sampleWidth,
    required int sampleHeight,
    required int minShortSide,
  }) {
    final blocking = <String>[];
    final warnings = <String>[];

    if (math.min(width, height) < minShortSide) {
      blocking.add('The photo is too small. Move closer and take it again.');
    }

    final count = luminance.length;
    if (count == 0) return ImageQualityReport(blocking: [...blocking, 'This photo could not be read.']);

    var sum = 0.0;
    for (final v in luminance) {
      sum += v;
    }
    final mean = sum / count;
    var spread = 0.0;
    for (final v in luminance) {
      spread += (v - mean) * (v - mean);
    }
    final stdDev = math.sqrt(spread / count);

    if (stdDev < flatThreshold) {
      blocking.add('The photo looks blank. Make sure nothing covers the camera.');
    } else if (mean < darkThreshold) {
      warnings.add('The photo is too dark. Move to a brighter place.');
    } else if (mean > brightThreshold) {
      warnings.add('The photo is too bright. Avoid direct light or flash glare.');
    } else if (laplacianVariance(luminance, sampleWidth, sampleHeight) < blurThreshold) {
      warnings.add('The photo looks blurry. Hold the phone steady and tap to focus.');
    }

    return ImageQualityReport(blocking: blocking, warnings: warnings);
  }

  /// Sharpness: variance of the 4-neighbour Laplacian (low = blurry).
  @visibleForTesting
  static double laplacianVariance(Uint8List luminance, int width, int height) {
    if (width < 3 || height < 3) return 0;
    var sum = 0.0;
    var sumSq = 0.0;
    var n = 0;
    for (var y = 1; y < height - 1; y++) {
      for (var x = 1; x < width - 1; x++) {
        final i = y * width + x;
        final lap = luminance[i - 1] + luminance[i + 1] + luminance[i - width] + luminance[i + width] -
            4 * luminance[i];
        sum += lap;
        sumSq += lap * lap;
        n++;
      }
    }
    final mean = sum / n;
    return sumSq / n - mean * mean;
  }
}
