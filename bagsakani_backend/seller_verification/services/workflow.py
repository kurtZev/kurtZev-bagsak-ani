"""
The seller identity verification workflow.

    start -> DOCUMENT -> SELFIE -> MOBILE -> PENDING_ADMIN_REVIEW
          -> APPROVED | REJECTED | RESUBMISSION_REQUIRED (by an admin)

This module is the only code that changes a SellerVerification or
SellerProfile.identity_verified. Passing every automated check never
approves anyone: it only puts the verification in front of an admin.
"""
import logging
import math
import os
import uuid
from contextlib import contextmanager
from datetime import timedelta

from django.conf import settings
from django.core.files.base import ContentFile
from django.db import IntegrityError, transaction
from django.db.models import F, Q
from django.utils import timezone

from sellers.models import SellerProfile

from .. import errors
from ..documents import EXPECTED_COUNTRY, get_document
from ..models import SellerVerification, SellerVerificationEvent
from . import id_analyzer_service as provider
from . import otp, sms

logger = logging.getLogger('seller_verification')

Status = SellerVerification.Status
Step = SellerVerification.Step
DocumentOutcome = SellerVerification.DocumentOutcome
SelfieOutcome = SellerVerification.SelfieOutcome
Action = SellerVerificationEvent.Action

# What the seller is told after each check. Plain words, and nothing about
# which fraud signal fired.
DOCUMENT_MESSAGES = {
    DocumentOutcome.PASSED: 'Your ID was checked. Next, take a selfie.',
    DocumentOutcome.REVIEW: 'Your ID was received and our team will double-check it. Next, take a selfie.',
    DocumentOutcome.RETAKE: 'The photo was not clear enough. Please retake it in good light, '
                            'with the whole ID inside the frame.',
    DocumentOutcome.UNSUPPORTED: 'We could not recognise this as one of the supported Philippine IDs. '
                                 'Please use an ID from the list.',
    DocumentOutcome.EXPIRED: 'This ID has expired. Please use a valid, unexpired ID.',
    DocumentOutcome.FAILED: 'We could not verify this ID. Please try again, or use a different valid ID.',
}
DOCUMENT_DETAIL_MESSAGES = {
    'GLARE': 'There is a glare on the ID. Tilt it away from the light and retake the photo.',
    'NOT_PHYSICAL': 'Please take a photo of the actual ID card, not a screen, printout or photocopy.',
    'BLURRY': 'The photo is blurry. Hold the phone steady and retake it in good light.',
    'TYPE_MISMATCH': 'This does not look like the ID type you selected. Please check your choice and try again.',
}
SELFIE_MESSAGES = {
    SelfieOutcome.PASSED: 'Your selfie matched your ID. Next, verify your mobile number.',
    SelfieOutcome.REVIEW: 'Your selfie was received and our team will double-check it. '
                          'Next, verify your mobile number.',
    SelfieOutcome.RETAKE_SELFIE: 'We could not see your face clearly. Face the camera in good light and '
                                 'take the selfie again.',
    SelfieOutcome.RETAKE_DOCUMENT: 'We could not read the photo on your ID. Please take a new photo of your ID.',
    SelfieOutcome.FACE_MISMATCH: 'Your selfie did not match the photo on your ID. Please try again, '
                                 'looking straight at the camera.',
    SelfieOutcome.LIVENESS_FAILED: 'We could not confirm a live selfie. Take the selfie yourself, in person, '
                                   'not a photo of a photo or a screen.',
    SelfieOutcome.FAILED: 'We could not verify your selfie. Please try again.',
}
SELFIE_DETAIL_MESSAGES = {
    'MULTIPLE_FACES': 'More than one face is in the photo. Make sure only you are in the selfie.',
}

NOTIFICATIONS = {
    Status.APPROVED: ('Seller verification approved', 'Your BagsakAni seller verification has been approved.'),
    Status.REJECTED: ('Seller verification update',
                      'Seller verification was not approved. Open BagsakAni to see the reason.'),
    Status.RESUBMISSION_REQUIRED: ('Seller verification: action needed',
                                   'Please resubmit your seller verification in BagsakAni.'),
}

_DOCUMENT_FIELD_DEFAULTS = {
    'document_type': '', 'document_country': '', 'provider_document_type': '', 'id_name': '',
    'id_date_of_birth': '', 'id_number_last4': '', 'id_number_hash': '', 'document_outcome': '',
    'document_ocr_succeeded': False, 'document_supported': None, 'document_authenticity_passed': None,
    'document_verified': False, 'document_review_required': False, 'document_warnings': [],
    'id_analyzer_reference': '',
}
_SELFIE_FIELD_DEFAULTS = {
    'selfie_outcome': '', 'face_match_verified': False, 'liveness_verified': False, 'face_match_score': None,
    'selfie_review_required': False, 'selfie_warnings': [], 'selfie_reference': '',
}
_MOBILE_FIELD_DEFAULTS = {
    'mobile_number': '', 'mobile_number_last4': '', 'mobile_number_hash': '', 'mobile_verified': False,
    'mobile_verified_at': None, 'otp_hash': '', 'otp_sent_at': None, 'otp_expires_at': None, 'otp_attempts': 0,
}


# ---------------------------------------------------------------------------
# Lookups
# ---------------------------------------------------------------------------

def latest_for(user):
    return SellerVerification.objects.filter(user=user).order_by('-created_at', '-id').first()


def _open_for(user):
    return SellerVerification.objects.filter(user=user, status__in=SellerVerification.OPEN_STATUSES).first()


def _seller_profile(user):
    profile = SellerProfile.objects.filter(user=user).first()
    if profile is None or profile.status == SellerProfile.Status.REJECTED:
        raise errors.NotASeller()
    return profile


def _require_step(user, steps):
    """The user's in-progress verification, which must be at one of ``steps``."""
    verification = _open_for(user)
    if verification is None:
        latest = latest_for(user)
        if latest is not None and latest.status == Status.APPROVED:
            raise errors.AlreadyVerified()
        if latest is not None and latest.status == Status.REJECTED:
            raise errors.VerificationRejected()
        raise errors.NotStarted()
    if verification.status == Status.PENDING_ADMIN_REVIEW:
        raise errors.UnderReview()
    if verification.current_step not in steps:
        raise errors.WrongStep(current_step=verification.current_step)
    return verification


def duplicate_matches(verification):
    """
    Other accounts verified (or awaiting review) with the same ID number or
    the same verified mobile number. Shown to the reviewer; never acted on
    automatically.
    """
    matches = []
    others = (
        SellerVerification.objects
        .exclude(user_id=verification.user_id)
        .filter(status__in=[Status.APPROVED, Status.PENDING_ADMIN_REVIEW])
        .select_related('user')
    )
    if verification.id_number_hash:
        for other in others.filter(id_number_hash=verification.id_number_hash):
            matches.append({'verification': other, 'matched_on': 'ID number'})
    if verification.mobile_number_hash and verification.mobile_verified:
        for other in others.filter(mobile_number_hash=verification.mobile_number_hash, mobile_verified=True):
            matches.append({'verification': other, 'matched_on': 'mobile number'})
    return matches


# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------

def _log(verification, action, *, actor=None, previous_status=None, reason='', provider_reference='', **details):
    SellerVerificationEvent.objects.create(
        verification=verification,
        actor=actor,
        action=action,
        previous_status=previous_status if previous_status is not None else verification.status,
        new_status=verification.status,
        reason=reason,
        provider_reference=provider_reference or '',
        details=details,
    )


def _discard_document_image(verification):
    """Deletes the temporary ID photo from storage (not saved here)."""
    if verification.document_image:
        try:
            verification.document_image.delete(save=False)
        except Exception:
            logger.exception('Could not delete the temporary ID photo of verification %s.', verification.pk)
    verification.document_image = None
    verification.document_image_uploaded_at = None


def _reset(verification, defaults):
    for name, value in defaults.items():
        setattr(verification, name, list(value) if isinstance(value, list) else value)


def _image_is_stale(verification, now=None):
    uploaded = verification.document_image_uploaded_at
    if uploaded is None:
        return True
    hours = settings.SELLER_VERIFICATION_TEMP_IMAGE_HOURS
    return uploaded < (now or timezone.now()) - timedelta(hours=hours)


@contextmanager
def _processing(verification, step):
    """Holds the row for one provider call; a second submission gets VERIFICATION_BUSY."""
    now = timezone.now()
    stale = now - timedelta(seconds=settings.ID_ANALYZER_TIMEOUT_SECONDS * 2 + 30)
    claimed = (
        SellerVerification.objects
        .filter(pk=verification.pk, status=Status.IN_PROGRESS)
        .filter(Q(processing_step='') | Q(processing_started_at__lt=stale))
        .update(processing_step=step, processing_started_at=now)
    )
    if not claimed:
        raise errors.Busy()
    try:
        yield
    finally:
        SellerVerification.objects.filter(pk=verification.pk).update(processing_step='', processing_started_at=None)


def _provider_client():
    problems = provider.configuration_problems()
    if problems:
        logger.error('ID Analyzer is not configured: %s', '; '.join(problems))
        raise errors.ServiceUnavailable(problems)
    try:
        return provider.get_client()
    except provider.IDAnalyzerNotConfigured:
        raise errors.ServiceUnavailable()


def _call_provider(call):
    try:
        return call()
    except provider.IDAnalyzerTimeout:
        raise errors.ProviderTimeout()
    except provider.IDAnalyzerRequestRejected as exc:
        if exc.is_credentials_problem:
            raise errors.ServiceUnavailable()
        raise errors.ProviderRejectedImage()
    except provider.IDAnalyzerNotConfigured:
        raise errors.ServiceUnavailable()
    except provider.IDAnalyzerError:
        raise errors.ProviderUnavailable()


def _read(uploaded):
    uploaded.seek(0)
    data = uploaded.read()
    uploaded.seek(0)
    return data


def _extension(uploaded):
    ext = os.path.splitext(getattr(uploaded, 'name', '') or '')[1].lower()
    return ext if ext in ('.jpg', '.jpeg', '.png', '.webp') else '.jpg'


def _custom_data(verification):
    # Echoed back by ID Analyzer and kept in its transaction vault: an
    # internal reference only, no personal data.
    return f'bagsakani-seller-verification-{verification.pk}'


def _still_in_progress(verification, step):
    verification.refresh_from_db()
    if verification.status != Status.IN_PROGRESS or verification.current_step not in step:
        # An admin acted, or the seller restarted, while the check ran.
        raise errors.WrongStep(current_step=verification.current_step)


# ---------------------------------------------------------------------------
# Seller actions
# ---------------------------------------------------------------------------

def start(user, restart=False):
    """
    Returns the seller's in-progress verification, creating one when needed.
    A seller asked to resubmit gets a fresh row; the previous one stays as it
    was. ``restart`` clears an unfinished attempt and begins from the ID again.
    """
    profile = _seller_profile(user)
    if profile.identity_verified:
        raise errors.AlreadyVerified()
    purge_stale_images()

    current = _open_for(user)
    if current is not None:
        if current.status == Status.PENDING_ADMIN_REVIEW:
            raise errors.UnderReview()
        if restart:
            if current.processing_step:
                raise errors.Busy()
            _discard_document_image(current)
            _reset(current, {**_DOCUMENT_FIELD_DEFAULTS, **_SELFIE_FIELD_DEFAULTS, **_MOBILE_FIELD_DEFAULTS})
            current.current_step = Step.DOCUMENT
            current.save()
            _log(current, Action.RESTARTED, actor=user)
        return current

    latest = latest_for(user)
    if latest is not None and latest.status == Status.APPROVED:
        raise errors.AlreadyVerified()
    if latest is not None and latest.status == Status.REJECTED:
        raise errors.VerificationRejected()

    try:
        with transaction.atomic():
            verification = SellerVerification.objects.create(
                user=user, seller=profile, status=Status.IN_PROGRESS, current_step=Step.DOCUMENT,
            )
    except IntegrityError:
        # A second request started one at the same moment.
        verification = _open_for(user)
        if verification is None:
            raise
        return verification

    _log(
        verification, Action.STARTED, actor=user,
        previous_status=latest.status if latest else Status.NOT_STARTED,
        previous_verification=latest.pk if latest else None,
    )
    return verification


def submit_document(user, document_type, front, back=None):
    """Checks the ID with ID Analyzer. Returns (verification, feedback)."""
    document = get_document(document_type)
    verification = _require_step(user, (Step.DOCUMENT, Step.SELFIE))
    client = _provider_client()
    front_bytes = _read(front)
    back_bytes = _read(back) if back else None

    with _processing(verification, Step.DOCUMENT):
        result = _call_provider(lambda: client.verify_document(
            front_bytes, back_bytes,
            restrict_type=document.provider_type,
            expected_country=EXPECTED_COUNTRY,
            custom_data=_custom_data(verification),
        ))
        _still_in_progress(verification, (Step.DOCUMENT, Step.SELFIE))

        attempts = verification.document_attempts + 1
        # A new ID photo replaces everything learned from the previous one,
        # including any selfie compared against it.
        _discard_document_image(verification)
        _reset(verification, {**_DOCUMENT_FIELD_DEFAULTS, **_SELFIE_FIELD_DEFAULTS})
        verification.document_type = document.code
        verification.document_attempts = attempts
        verification.document_outcome = result.outcome
        verification.document_ocr_succeeded = result.ocr_succeeded
        verification.document_supported = result.document_supported
        verification.document_authenticity_passed = result.authenticity_passed
        verification.document_warnings = result.warning_codes
        verification.document_country = result.country_iso2
        verification.provider_document_type = result.provider_document_type
        verification.provider_status = f'document:{result.decision or "none"}'

        accepted = result.outcome in (DocumentOutcome.PASSED, DocumentOutcome.REVIEW)
        if accepted:
            verification.id_analyzer_reference = result.transaction_id
            verification.document_verified = result.outcome == DocumentOutcome.PASSED
            verification.document_review_required = result.outcome == DocumentOutcome.REVIEW
            verification.id_name = result.full_name[:255]
            verification.id_date_of_birth = result.date_of_birth
            number = otp.normalize_id_number(result.document_number)
            verification.id_number_last4 = number[-4:]
            verification.id_number_hash = (
                otp.hash_id_number(result.country_iso2, result.provider_document_type, number) if number else ''
            )
            # Held privately until the selfie is compared with it.
            verification.document_image.save(f'{uuid.uuid4().hex}{_extension(front)}', ContentFile(front_bytes),
                                             save=False)
            verification.document_image_uploaded_at = timezone.now()
            verification.current_step = Step.SELFIE
        else:
            verification.current_step = Step.DOCUMENT
        verification.save()

        _log(
            verification, Action.DOCUMENT_CHECKED, actor=user, provider_reference=result.transaction_id,
            outcome=result.outcome, decision=result.decision, warnings=result.warning_codes,
            ocr_succeeded=result.ocr_succeeded, document_supported=result.document_supported,
            authenticity_passed=result.authenticity_passed, document_type=document.code,
        )

    message = DOCUMENT_DETAIL_MESSAGES.get(result.detail) or DOCUMENT_MESSAGES[result.outcome]
    return verification, {'outcome': result.outcome, 'message': message, 'can_continue': accepted}


def submit_selfie(user, frames):
    """Compares the selfie with the ID photo (face match + liveness)."""
    verification = _require_step(user, (Step.SELFIE,))
    if not verification.document_image or _image_is_stale(verification):
        _discard_document_image(verification)
        verification.current_step = Step.DOCUMENT
        verification.save()
        _log(verification, Action.IMAGE_PURGED, actor=user, reason='expired before the selfie')
        raise errors.DocumentRequired()

    client = _provider_client()
    frame_bytes = [_read(frame) for frame in frames]

    with _processing(verification, Step.SELFIE):
        try:
            with verification.document_image.open('rb') as stored:
                reference = stored.read()
        except Exception:
            logger.exception('Temporary ID photo of verification %s could not be read.', verification.pk)
            reference = b''
        if not reference:
            _discard_document_image(verification)
            verification.current_step = Step.DOCUMENT
            verification.save()
            raise errors.DocumentRequired()

        result = _call_provider(lambda: client.verify_face(
            reference, frame_bytes, custom_data=_custom_data(verification),
        ))
        _still_in_progress(verification, (Step.SELFIE,))

        verification.selfie_attempts += 1
        verification.selfie_outcome = result.outcome
        verification.selfie_warnings = result.warning_codes
        verification.selfie_reference = result.transaction_id
        verification.face_match_score = result.face_match_score
        verification.face_match_verified = result.face_match_passed is True
        verification.liveness_verified = result.liveness_passed is True
        verification.selfie_review_required = result.outcome == SelfieOutcome.REVIEW
        verification.provider_status = f'selfie:{result.decision or "none"}'

        passed = result.outcome in (SelfieOutcome.PASSED, SelfieOutcome.REVIEW)
        if passed:
            # Compared: the ID photo is no longer needed.
            _discard_document_image(verification)
            verification.current_step = Step.MOBILE
        elif result.outcome == SelfieOutcome.RETAKE_DOCUMENT:
            attempts = verification.document_attempts
            _discard_document_image(verification)
            _reset(verification, _DOCUMENT_FIELD_DEFAULTS)
            verification.document_attempts = attempts
            verification.current_step = Step.DOCUMENT
        verification.save()

        _log(
            verification, Action.SELFIE_CHECKED, actor=user, provider_reference=result.transaction_id,
            outcome=result.outcome, decision=result.decision, warnings=result.warning_codes,
            face_match_passed=result.face_match_passed, liveness_passed=result.liveness_passed,
        )

    message = SELFIE_DETAIL_MESSAGES.get(result.detail) or SELFIE_MESSAGES[result.outcome]
    return verification, {'outcome': result.outcome, 'message': message, 'can_continue': passed}


def send_mobile_code(user, raw_number):
    verification = _require_step(user, (Step.MOBILE,))
    number = otp.normalize_ph_mobile(raw_number)
    if number is None:
        raise errors.InvalidMobileNumber()
    if not sms.is_available():
        logger.error('Seller verification SMS is not available (SMS_BACKEND=%s).', settings.SMS_BACKEND)
        raise errors.SMSUnavailable()

    now = timezone.now()
    cooldown = settings.SELLER_OTP_RESEND_COOLDOWN
    lifetime = settings.SELLER_OTP_LIFETIME
    code = otp.generate_code()
    # One atomic claim: the cooldown holds even for simultaneous requests.
    claimed = (
        SellerVerification.objects
        .filter(pk=verification.pk, status=Status.IN_PROGRESS, current_step=Step.MOBILE)
        .filter(Q(otp_sent_at__isnull=True) | Q(otp_sent_at__lte=now - timedelta(seconds=cooldown)))
        .update(
            mobile_number=number,
            mobile_number_last4=number[-4:],
            mobile_number_hash=otp.hash_mobile_number(number),
            mobile_verified=False,
            mobile_verified_at=None,
            otp_hash=otp.hash_code(verification.pk, number, code),
            otp_sent_at=now,
            otp_expires_at=now + timedelta(seconds=lifetime),
            otp_attempts=0,
            otp_send_count=F('otp_send_count') + 1,
        )
    )
    if not claimed:
        verification.refresh_from_db()
        if verification.otp_sent_at is not None:
            wait = cooldown - (now - verification.otp_sent_at).total_seconds()
            raise errors.ResendCooldown(max(1, math.ceil(wait)))
        raise errors.WrongStep(current_step=verification.current_step)

    try:
        sms.send_verification_code(number, code, max(1, lifetime // 60))
    except sms.SMSError:
        # Not sent: drop the code and let the seller try again straight away.
        SellerVerification.objects.filter(pk=verification.pk).update(
            otp_hash='', otp_sent_at=None, otp_expires_at=None,
        )
        raise errors.SMSUnavailable()

    verification.refresh_from_db()
    _log(verification, Action.MOBILE_CODE_SENT, actor=user)
    return verification, {
        'sent': True,
        'expires_in': lifetime,
        'resend_in': cooldown,
        'mobile_number_masked': verification.mobile_number_masked,
    }


def verify_mobile_code(user, code):
    verification = _require_step(user, (Step.MOBILE,))
    stored_hash = verification.otp_hash
    if not stored_hash:
        raise errors.NoCode()
    if verification.otp_expires_at is None or timezone.now() >= verification.otp_expires_at:
        raise errors.CodeExpired()

    max_attempts = settings.SELLER_OTP_MAX_ATTEMPTS
    # Counted before comparing, atomically, so parallel guesses cannot
    # exceed the limit.
    counted = (
        SellerVerification.objects
        .filter(pk=verification.pk, otp_hash=stored_hash, otp_attempts__lt=max_attempts)
        .update(otp_attempts=F('otp_attempts') + 1)
    )
    if not counted:
        verification.refresh_from_db()
        if verification.otp_hash != stored_hash:
            raise errors.NoCode()
        raise errors.TooManyAttempts()

    if not otp.code_matches(stored_hash, verification.pk, verification.mobile_number, code):
        verification.refresh_from_db()
        _log(verification, Action.MOBILE_CODE_FAILED, actor=user)
        remaining = max(0, max_attempts - verification.otp_attempts)
        if remaining == 0:
            raise errors.TooManyAttempts()
        raise errors.InvalidCode(attempts_remaining=remaining)

    with transaction.atomic():
        verification = SellerVerification.objects.select_for_update().get(pk=verification.pk)
        if verification.otp_hash != stored_hash:
            # Spent by a simultaneous request.
            raise errors.NoCode()
        verification.otp_hash = ''
        verification.otp_expires_at = None
        verification.mobile_verified = True
        verification.mobile_verified_at = timezone.now()
        verification.save()
        _log(verification, Action.MOBILE_VERIFIED, actor=user)
        _submit_for_review(verification, user)
    return verification


def _submit_for_review(verification, user):
    complete = (
        verification.document_outcome in (DocumentOutcome.PASSED, DocumentOutcome.REVIEW)
        and verification.selfie_outcome in (SelfieOutcome.PASSED, SelfieOutcome.REVIEW)
        and verification.face_match_verified
        and verification.liveness_verified
        and verification.mobile_verified
    )
    if not complete:
        raise errors.WrongStep(current_step=verification.current_step)

    previous = verification.status
    _discard_document_image(verification)
    verification.status = Status.PENDING_ADMIN_REVIEW
    verification.current_step = Step.REVIEW
    verification.submitted_at = timezone.now()
    verification.possible_duplicate = bool(duplicate_matches(verification))
    verification.save()
    _log(
        verification, Action.SUBMITTED, actor=user, previous_status=previous,
        possible_duplicate=verification.possible_duplicate,
        document_review_required=verification.document_review_required,
        selfie_review_required=verification.selfie_review_required,
    )
    logger.info('Seller verification %s submitted for admin review.', verification.pk)


# ---------------------------------------------------------------------------
# Admin decisions
# ---------------------------------------------------------------------------

def _notify(verification_id, status):
    from notifications.models import Notification
    from notifications.services import NotificationService

    verification = SellerVerification.objects.select_related('user').get(pk=verification_id)
    title, message = NOTIFICATIONS[status]
    try:
        # No identity details in the push: status only.
        NotificationService.send_notification(
            recipient=verification.user,
            title=title,
            message=message,
            notification_type=Notification.NotificationType.SYSTEM,
            data={'screen': 'seller_verification', 'verification_status': status},
            event_id=f'seller_verification_{verification.pk}_{status.lower()}',
        )
    except Exception:
        logger.exception('Seller verification %s: notification failed.', verification.pk)


def _decide(verification, admin, *, new_status, allowed_from, action, reason='', notes=''):
    with transaction.atomic():
        verification = (
            SellerVerification.objects.select_for_update().select_related('seller').get(pk=verification.pk)
        )
        if verification.status not in allowed_from:
            raise errors.ReviewError(
                f'This verification is {verification.get_status_display().lower()}, so it cannot be '
                f'{action.label.lower()}.'
            )
        previous = verification.status
        now = timezone.now()
        verification.status = new_status
        verification.reviewed_by = admin
        verification.reviewed_at = now
        verification.rejection_reason = reason
        if notes:
            verification.admin_notes = notes
        if new_status != Status.APPROVED:
            _discard_document_image(verification)
            verification.otp_hash = ''
            verification.otp_expires_at = None
        verification.save()

        seller = verification.seller
        if new_status == Status.APPROVED:
            seller.identity_verified = True
            seller.identity_verified_at = now
            seller.save(update_fields=['identity_verified', 'identity_verified_at', 'updated_at'])
        elif previous == Status.APPROVED:
            seller.identity_verified = False
            seller.identity_verified_at = None
            seller.save(update_fields=['identity_verified', 'identity_verified_at', 'updated_at'])

        _log(
            verification, action, actor=admin, previous_status=previous, reason=reason or notes,
            provider_reference=verification.id_analyzer_reference,
            document_verified=verification.document_verified,
            face_match_verified=verification.face_match_verified,
            liveness_verified=verification.liveness_verified,
            mobile_verified=verification.mobile_verified,
        )
        transaction.on_commit(lambda: _notify(verification.pk, new_status))
    logger.info('Seller verification %s: %s -> %s by admin %s.', verification.pk, previous, new_status, admin.pk)
    return verification


def approve(verification, admin, notes=''):
    """Marks the seller identity verified. Only from PENDING_ADMIN_REVIEW."""
    if not (verification.face_match_verified and verification.liveness_verified and verification.mobile_verified):
        raise errors.ReviewError('The selfie and mobile checks are not complete, so this cannot be approved.')
    return _decide(
        verification, admin, new_status=Status.APPROVED, allowed_from=(Status.PENDING_ADMIN_REVIEW,),
        action=Action.APPROVED, notes=notes,
    )


def reject(verification, admin, reason, notes=''):
    """Rejects (also revokes an approval). ``reason`` is shown to the seller."""
    reason = (reason or '').strip()
    if not reason:
        raise errors.ReviewError('A reason the seller can read is required to reject.')
    return _decide(
        verification, admin, new_status=Status.REJECTED,
        allowed_from=(Status.IN_PROGRESS, Status.PENDING_ADMIN_REVIEW, Status.RESUBMISSION_REQUIRED,
                      Status.APPROVED),
        action=Action.REJECTED, reason=reason, notes=notes,
    )


def request_resubmission(verification, admin, reason, notes=''):
    """The seller may start again; this attempt is kept as it is."""
    reason = (reason or '').strip()
    if not reason:
        raise errors.ReviewError('Tell the seller what to resubmit.')
    return _decide(
        verification, admin, new_status=Status.RESUBMISSION_REQUIRED,
        allowed_from=(Status.IN_PROGRESS, Status.PENDING_ADMIN_REVIEW, Status.REJECTED),
        action=Action.RESUBMISSION_REQUESTED, reason=reason, notes=notes,
    )


# ---------------------------------------------------------------------------
# Housekeeping
# ---------------------------------------------------------------------------

def purge_stale_images(now=None):
    """
    Deletes temporary ID photos older than SELLER_VERIFICATION_TEMP_IMAGE_HOURS
    (sellers who stopped before the selfie). Their ID step is redone.
    """
    now = now or timezone.now()
    cutoff = now - timedelta(hours=settings.SELLER_VERIFICATION_TEMP_IMAGE_HOURS)
    stale = (
        SellerVerification.objects
        .filter(document_image_uploaded_at__lt=cutoff, processing_step='')
        .exclude(document_image='')
        .exclude(document_image__isnull=True)
    )
    count = 0
    for verification in stale:
        _discard_document_image(verification)
        if verification.status == Status.IN_PROGRESS and verification.current_step == Step.SELFIE:
            verification.current_step = Step.DOCUMENT
        verification.save()
        _log(verification, Action.IMAGE_PURGED, reason='expired')
        count += 1
    return count
