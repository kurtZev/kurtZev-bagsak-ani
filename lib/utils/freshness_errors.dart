import '../services/api_service.dart';
import 'subscription_errors.dart';
import 'package:bagsak_ani/localization/l10n.dart';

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
  static String get analysisFailedTitle => l10n.unableToAnalyzeTheProduct;

  static String get serverFailure => l10n.theFreshnessScannerCouldNotProcess;
  static String get networkFailure =>
      l10n.unableToConnectToTheFreshness;

  static FreshnessScanIssue fromError(Object error) {
    if (error is UnauthorizedException) {
      return FreshnessScanIssue(message: error.message);
    }
    if (error is NetworkException) {
      final slow = error.timedOut;
      return FreshnessScanIssue(
        title: slow ? l10n.scanTimedOut : l10n.noConnection,
        message: slow ? l10n.theFreshnessScanTookTooLong : networkFailure,
      );
    }
    if (error is! ApiException) {
      return FreshnessScanIssue(title: analysisFailedTitle, message: serverFailure);
    }

    final code = error.errorCode;
    final data = error.data is Map ? error.data as Map : null;
    final serverMessage = error.message.trim();
    final details = data?['details']?.toString();

    switch (code) {
      case productUndetected:
        return FreshnessScanIssue(
          title: l10n.productUndetected,
          message: l10n.pleaseUploadAClearPhotoOf,
          suggestNewPhoto: true,
        );
      case invalidImage:
        return FreshnessScanIssue(
          title: l10n.invalidImage,
          message: serverMessage.isNotEmpty ? serverMessage : l10n.pleaseChooseAValidPhoto,
          suggestNewPhoto: true,
        );
      case missingImage:
        return FreshnessScanIssue(message: serverMessage);
      case poorImage:
        return FreshnessScanIssue(
          title: l10n.photoNotClearEnough,
          message: serverMessage.isNotEmpty ? serverMessage : l10n.pleaseTakeAClearerPhotoOf,
          suggestNewPhoto: true,
        );
    }

    if (code != null) {
      final friendly = SubscriptionErrors.messageForCode(code, data);
      if (friendly != null) return FreshnessScanIssue(message: friendly);
      if (code == timeout) {
        return FreshnessScanIssue(title: l10n.scanTimedOut, message: serverMessage);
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
      return FreshnessScanIssue(title: analysisFailedTitle, message: serverFailure);
    }
    return FreshnessScanIssue(message: serverMessage);
  }

  /// One line of text, for places that only show a string.
  String get asText => [if (title != null) '$title. ', message].join();
}
