"""
Refusals the seller verification API returns. Each carries an ``error_code``
the app acts on and a message that is safe to show as it is: never a provider
message, a stack trace or a fraud signal.
"""
from django.conf import settings
from rest_framework.exceptions import APIException


class VerificationError(APIException):
    status_code = 400
    error_code = 'VERIFICATION_ERROR'
    message = 'Something went wrong. Please try again.'

    def __init__(self, message=None, **extra):
        super().__init__()
        # Assigned directly so numbers stay numbers in the JSON.
        self.detail = {'detail': message or self.message, 'error_code': self.error_code, **extra}


class NotASeller(VerificationError):
    status_code = 403
    error_code = 'NOT_A_SELLER'
    message = 'Seller verification is for seller accounts. Please apply as a seller first.'


class AlreadyVerified(VerificationError):
    status_code = 409
    error_code = 'ALREADY_VERIFIED'
    message = 'Your seller account is already verified.'


class UnderReview(VerificationError):
    status_code = 409
    error_code = 'UNDER_REVIEW'
    message = 'Your verification has been submitted and is waiting for review.'


class VerificationRejected(VerificationError):
    status_code = 409
    error_code = 'VERIFICATION_REJECTED'
    message = 'Seller verification was not approved. Please contact BagsakAni support for help.'


class NotStarted(VerificationError):
    status_code = 409
    error_code = 'NOT_STARTED'
    message = 'Please start the seller verification first.'


class WrongStep(VerificationError):
    status_code = 409
    error_code = 'WRONG_STEP'
    message = 'This step is not available right now. Please continue from where you left off.'


class DocumentRequired(VerificationError):
    status_code = 409
    error_code = 'DOCUMENT_REQUIRED'
    message = 'Please take a new photo of your ID first.'


class Busy(VerificationError):
    status_code = 409
    error_code = 'VERIFICATION_BUSY'
    message = 'We are still checking your last photo. Please wait a moment.'


class ServiceUnavailable(VerificationError):
    status_code = 503
    error_code = 'ID_VERIFICATION_UNAVAILABLE'
    message = 'ID verification is not available right now. Please try again later.'

    def __init__(self, problems=()):
        # Setting names only (never values), and only in development.
        extra = {'configuration': list(problems)} if settings.DEBUG and problems else {}
        super().__init__(**extra)


class ProviderUnavailable(VerificationError):
    status_code = 503
    error_code = 'PROVIDER_UNAVAILABLE'
    message = 'We could not reach the ID checking service. Please try again in a few minutes.'


class ProviderTimeout(ProviderUnavailable):
    error_code = 'PROVIDER_TIMEOUT'
    message = 'The ID check is taking too long. Please check your connection and try again.'


class ProviderRejectedImage(VerificationError):
    status_code = 422
    error_code = 'IMAGE_NOT_PROCESSED'
    message = 'We could not process this photo. Please retake it and try again.'


class PhoneNotVerified(VerificationError):
    status_code = 409
    error_code = 'PHONE_NOT_VERIFIED'
    message = 'Please verify your mobile number with the code we text you first.'


class ReviewError(Exception):
    """An admin action that cannot be applied (shown in the admin, not the app)."""
