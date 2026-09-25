import '../services/api_service.dart';
import 'subscription_errors.dart';

/// Why a freshness scan produced no result, phrased for the seller.
///
/// Built from the backend's `error_code` so each failure reads differently:
/// no product in the photo, a bad file, a poor photo, no connection, or a
/// problem on the scanner's side. Never shows stack traces or SDK text.
class FreshnessScanIssue {
  final String? title;
  final String message;

  /// Short, safe diagnostic from the server (e.g. "The AI service is not
  /// configured on the server."), shown in smaller text.
  final String? details;

  /// Whether a new photo is the fix, so the camera/gallery action is offered.
  final bool suggestNewPhoto;

  const FreshnessScanIssue({
    this.title,
    required this.message,
    this.details,
    this.suggestNewPhoto = false,
  });

  static const String productUndetected = 'PRODUCT_UNDETECTED';
  static const String invalidImage = 'INVALID_IMAGE_FILE';
  static const String missingImage = 'MISSING_IMAGE';
  static const String poorImage = 'POOR_IMAGE_QUALITY';
  static const String timeout = 'AI_TIMEOUT';

  /// Title for any failure on the scanner's side (AI, server, unknown).
  static const String analysisFailedTitle = 'Unable to analyze the product';

  static const String serverFailure = 'The freshness scanner could not process the image. Please try again.';
  static const String networkFailure =
      'Unable to connect to the freshness scanner. Check your internet connection.';

  static FreshnessScanIssue fromError(Object error) {
    if (error is UnauthorizedException) {
      return FreshnessScanIssue(message: error.message);
    }
    if (error is NetworkException) {
      final slow = error.message.contains('too long');
      return FreshnessScanIssue(
        title: slow ? 'Scan timed out' : 'No connection',
        message: slow ? 'The freshness scan took too long. Please try again.' : networkFailure,
      );
    }
    if (error is! ApiException) {
      return const FreshnessScanIssue(title: analysisFailedTitle, message: serverFailure);
    }

    final code = error.errorCode;
    final data = error.data is Map ? error.data as Map : null;
    final serverMessage = error.message.trim();
    final details = data?['details']?.toString();

    switch (code) {
      case productUndetected:
        return const FreshnessScanIssue(
          title: 'Product undetected',
          message: 'Please upload a clear photo of the product.',
          suggestNewPhoto: true,
        );
      case invalidImage:
        return FreshnessScanIssue(
          title: 'Invalid image',
          message: serverMessage.isNotEmpty ? serverMessage : 'Please choose a valid photo.',
          suggestNewPhoto: true,
        );
      case missingImage:
        return FreshnessScanIssue(message: serverMessage);
      case poorImage:
        return FreshnessScanIssue(
          title: 'Photo not clear enough',
          message: serverMessage.isNotEmpty ? serverMessage : 'Please take a clearer photo of the product.',
          suggestNewPhoto: true,
        );
    }

    if (code != null) {
      final friendly = SubscriptionErrors.messageForCode(code, data);
      if (friendly != null) return FreshnessScanIssue(message: friendly);
      if (code == timeout) {
        return FreshnessScanIssue(title: 'Scan timed out', message: serverMessage);
      }
      // AI_* codes carry a safe message written by the backend.
      if (code.startsWith('AI_')) {
        return FreshnessScanIssue(
          title: analysisFailedTitle,
          message: serverMessage.isNotEmpty ? serverMessage : serverFailure,
          details: details,
        );
      }
    }

    if ((error.statusCode ?? 0) >= 500 || serverMessage.isEmpty) {
      return const FreshnessScanIssue(title: analysisFailedTitle, message: serverFailure);
    }
    return FreshnessScanIssue(message: serverMessage);
  }

  /// One line of text, for places that only show a string.
  String get asText => [if (title != null) '$title. ', message].join();
}
