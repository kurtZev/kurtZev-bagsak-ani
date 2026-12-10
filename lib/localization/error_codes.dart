import 'l10n.dart';

/// The app-language message for a backend `error_code`, or null when the
/// code is unknown (the server's own message is used then).
///
/// The Django API answers refusals with a stable `error_code` next to an
/// English `detail`. Mapping the code here means a Filipino or Hiligaynon
/// user reads the reason in their language, while the backend and its
/// endpoints stay exactly as they are. Subscription codes are handled by
/// `SubscriptionErrors` and freshness-scan codes by `FreshnessErrors`.
String? localizedErrorCode(String? code, [Object? data]) {
  if (code == null) return null;
  final body = data is Map ? data : const {};
  switch (code) {
    case 'SELLER_AGREEMENT_REQUIRED':
      return l10n.errSellerAgreementRequired;
    case 'PASSWORD_CHANGE_REQUIRED':
      return l10n.errPasswordChangeRequired;
    case 'INVALID_CODE':
      return l10n.errInvalidCode;
    case 'CODE_EXPIRED':
      return l10n.errCodeExpired;
    case 'TOO_MANY_ATTEMPTS':
      return l10n.errTooManyAttempts;
    case 'RESEND_COOLDOWN':
      final wait = int.tryParse('${body['retry_after'] ?? ''}');
      return wait == null ? l10n.errResendCooldownShort : l10n.errResendCooldown(wait);
    case 'EMAIL_DELIVERY_FAILED':
      return l10n.errEmailDeliveryFailed;
    case 'EMAIL_VERIFICATION_REQUIRED':
      return l10n.errEmailVerificationRequired;
    case 'RESET_SESSION_EXPIRED':
      return l10n.errResetSessionExpired;
    case 'PASSWORD_RESET_FAILED':
      return l10n.errPasswordResetFailed;
    case 'EMAIL_NOT_VERIFIED':
      return l10n.errEmailNotVerified;
    case 'EMAIL_ALREADY_REGISTERED':
      return l10n.errEmailAlreadyRegistered;
    case 'FIREBASE_ACCOUNT_CONFLICT':
      return l10n.errFirebaseAccountConflict;
    case 'FIREBASE_AUTH_UNAVAILABLE':
      return l10n.errFirebaseAuthUnavailable;
    case 'CANNOT_FOLLOW_SELF':
      return l10n.errCannotFollowSelf;
    case 'PHOTO_CHANGED':
      return l10n.errPhotoChanged;
    case 'NOT_A_SELLER':
      return l10n.errNotASeller;
    case 'ALREADY_VERIFIED':
      return l10n.errAlreadyVerified;
    case 'UNDER_REVIEW':
      return l10n.errUnderReview;
    case 'VERIFICATION_REJECTED':
      return l10n.errVerificationRejected;
    case 'NOT_STARTED':
      return l10n.errNotStarted;
    case 'WRONG_STEP':
      return l10n.errWrongStep;
    case 'DOCUMENT_REQUIRED':
      return l10n.errDocumentRequired;
    case 'VERIFICATION_BUSY':
      return l10n.errVerificationBusy;
    case 'VERIFICATION_ERROR':
      return l10n.somethingWentWrongPleaseTryAgain;
    case 'ID_VERIFICATION_UNAVAILABLE':
      return l10n.errIdVerificationUnavailable;
    case 'PROVIDER_UNAVAILABLE':
      return l10n.errProviderUnavailable;
    case 'PROVIDER_TIMEOUT':
      return l10n.errProviderTimeout;
    case 'IMAGE_NOT_PROCESSED':
      return l10n.errImageNotProcessed;
    case 'PHONE_NOT_VERIFIED':
      return l10n.errPhoneNotVerified;
    case 'UNDERAGE':
      return l10n.errUnderage;
    case 'BIRTH_DATE_REQUIRED':
      return l10n.errBirthDateRequired;
    case 'REAUTH_REQUIRED':
      return l10n.errReauthRequired;
    case 'CONFIRMATION_REQUIRED':
      return l10n.errConfirmationRequired;
    case 'PRICE_CHANGED':
      return l10n.priceChangedPrompt;
  }
  return null;
}
