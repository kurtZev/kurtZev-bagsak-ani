"""
Django's authority over AI freshness verification.

Gemini (ai_services.freshness_service) only reports what it sees. This module
turns that report into the stored verification state using thresholds from
settings, so no client -- and not the AI itself -- can mark a product
verified:

  FRESH      AI says FRESH, score >= FRESHNESS_MIN_SCORE and
             confidence >= FRESHNESS_MIN_CONFIDENCE. Verified for exactly
             AI_VERIFICATION_DURATION_HOURS.
  NOT_FRESH  AI says NOT_FRESH, or a confident score below
             FRESHNESS_NOT_FRESH_MAX_SCORE.
  INVALID_IMAGE  AI says INVALID_IMAGE or reports POOR image quality.
  REVIEW     everything else.

A photo with no recognizable product never reaches these rules: the AI
service raises FreshnessProductUndetectedError, so nothing is saved and no
score or confidence exists.

Separately from verification, every confident result (fresh, moderately
fresh or not fresh) gives the product a freshness percentage for buyers --
the AI's freshness_score, labelled by products.freshness_levels. Uncertain
and unusable-photo results give none, so "no scan" never reads as 0%.

A photo can also be scanned before its product exists (Add Product). That
scan stores nothing; a confident result instead returns a signed scan token
bound to the seller and to the exact photo bytes. Publishing the product with
that same cover photo applies the result, dated from the scan itself.
"""
import hashlib
import logging
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone as dt_timezone

from django.conf import settings
from django.core import signing
from django.db import transaction
from django.utils import timezone

from ai_services.freshness_service import (
    AssessmentStatus,
    FreshnessAssessment,
    FreshnessImageError,
    FreshnessMissingImageError,
    ImageQuality,
    PRODUCT_UNDETECTED_MESSAGE,
    assess_freshness,
)
from products.freshness_levels import percentage_payload
from products.models import Product

logger = logging.getLogger(__name__)

Status = Product.FreshnessStatus

SCAN_TOKEN_SALT = 'products.freshness-scan'

DISCLAIMER = (
    'This is an AI assessment of visible appearance only. It does not detect bacteria, '
    'contamination, residue or internal spoilage, and does not guarantee the product is safe to eat.'
)

MESSAGES = {
    Status.FRESH: 'Product passed the AI visual freshness assessment.',
    Status.REVIEW: 'The AI could not confidently assess freshness. Please provide a clearer photo.',
    Status.NOT_FRESH: 'Visible signs of reduced freshness were detected.',
    Status.INVALID_IMAGE: 'The image is not clear enough for a reliable visual assessment.',
}

# The result vocabulary the app shows. The stored status above stays the
# source of truth for verification; this only labels what was seen.
RESULT_FRESH = 'fresh'
RESULT_MODERATELY_FRESH = 'moderately_fresh'
RESULT_NOT_FRESH = 'not_fresh'
RESULT_UNCERTAIN = 'uncertain'

RESULT_MESSAGES = {
    RESULT_FRESH: MESSAGES[Status.FRESH],
    RESULT_MODERATELY_FRESH: ('The product looks moderately fresh. It did not meet the '
                              '"Fresh & Verified" threshold.'),
    RESULT_NOT_FRESH: MESSAGES[Status.NOT_FRESH],
    RESULT_UNCERTAIN: "We couldn't confidently assess this product. Try taking a clearer photo.",
}


class PhotoChangedDuringCheck(Exception):
    """The product photo was replaced while Gemini was assessing the old one."""


@dataclass(frozen=True)
class FreshnessDecision:
    status: str
    verified: bool


def decide(assessment: FreshnessAssessment) -> FreshnessDecision:
    if assessment.status == AssessmentStatus.INVALID_IMAGE or assessment.image_quality == ImageQuality.POOR:
        return FreshnessDecision(Status.INVALID_IMAGE, False)

    if assessment.status == AssessmentStatus.NOT_FRESH:
        return FreshnessDecision(Status.NOT_FRESH, False)

    confident = assessment.confidence >= settings.FRESHNESS_MIN_CONFIDENCE

    if (assessment.status == AssessmentStatus.FRESH
            and confident
            and assessment.freshness_score >= settings.FRESHNESS_MIN_SCORE):
        return FreshnessDecision(Status.FRESH, True)

    if confident and assessment.freshness_score < settings.FRESHNESS_NOT_FRESH_MAX_SCORE:
        return FreshnessDecision(Status.NOT_FRESH, False)

    return FreshnessDecision(Status.REVIEW, False)


def public_result(assessment: FreshnessAssessment, decision: FreshnessDecision) -> str:
    """fresh / moderately_fresh / not_fresh / uncertain, derived from Django's decision."""
    if decision.status == Status.FRESH:
        return RESULT_FRESH
    if decision.status == Status.NOT_FRESH:
        return RESULT_NOT_FRESH
    if (decision.status == Status.REVIEW
            and assessment.status in (AssessmentStatus.FRESH, AssessmentStatus.MODERATELY_FRESH)
            and assessment.confidence >= settings.FRESHNESS_MIN_CONFIDENCE):
        # Confidently seen as fresh-looking, just not enough to verify.
        return RESULT_MODERATELY_FRESH
    return RESULT_UNCERTAIN


def has_displayable_percentage(assessment: FreshnessAssessment, decision: FreshnessDecision) -> bool:
    """Whether buyers may see this result as "75% Fresh": only a confident result."""
    return public_result(assessment, decision) != RESULT_UNCERTAIN


def result_payload(assessment: FreshnessAssessment, decision: FreshnessDecision) -> dict:
    """The structured AI result both freshness endpoints return."""
    result = public_result(assessment, decision)
    uncertain = result == RESULT_UNCERTAIN
    shown = has_displayable_percentage(assessment, decision)
    poor_photo = decision.status == Status.INVALID_IMAGE
    message = MESSAGES[Status.INVALID_IMAGE] if poor_photo else RESULT_MESSAGES[result]
    return {
        'product_detected': True,
        'product_name': assessment.detected_product,
        'freshness_result': result,
        # Percent, for display. No number is shown for an image that could not be judged.
        'confidence': None if poor_photo else round(assessment.confidence * 100),
        'estimated_harvest_age': (assessment.estimated_harvest or None) if not uncertain else None,
        'assessment': assessment.summary or message,
        'message': message,
        **percentage_payload(assessment.freshness_score if shown else None),
    }


def undetected_payload() -> dict:
    """Product undetected: no freshness result, score or confidence exists."""
    return {
        'product_detected': False,
        'product_name': None,
        'freshness_result': RESULT_UNCERTAIN,
        'freshness_score': None,
        'ai_confidence': None,
        'confidence': None,
        'estimated_harvest_age': None,
        'assessment': PRODUCT_UNDETECTED_MESSAGE,
        'visible_indicators': [],
        **percentage_payload(None),
    }


def read_current_photo(product):
    """
    Returns (image_bytes, storage_reference) for the product's current cover
    photo through the existing storage backend (Supabase or local media).
    Raises FreshnessMissingImageError when there is no photo, FreshnessImageError
    when it cannot be read.
    """
    reference = product.current_ai_image_reference()
    if not reference:
        raise FreshnessMissingImageError()

    field_file = product.image if product.image and product.image.name == reference else None
    if field_file is None:
        primary = product.images.filter(is_primary=True).first()
        field_file = primary.image if primary else None
    if field_file is None:
        raise FreshnessMissingImageError()

    max_bytes = settings.FRESHNESS_MAX_IMAGE_MB * 1024 * 1024
    try:
        field_file.open('rb')
        try:
            # Read one byte past the limit so an oversized file is detected
            # without pulling an arbitrarily large object into memory.
            data = field_file.read(max_bytes + 1)
        finally:
            field_file.close()
    except FileNotFoundError:
        raise FreshnessImageError('The product photo could not be found. Please upload the photo again.')
    except Exception:
        raise FreshnessImageError('The product photo could not be loaded. Please try again.')

    return data, reference


def apply_decision(product, assessment, decision, image_reference, now=None):
    """
    Saves the verification state, but only if the assessed photo is still the
    product's current photo. Locks the row so a concurrent edit cannot slip a
    new photo under an old verification.
    """
    now = now or timezone.now()
    with transaction.atomic():
        locked = Product.objects.select_for_update().get(pk=product.pk)
        if locked.current_ai_image_reference() != image_reference:
            raise PhotoChangedDuringCheck()

        locked.freshness_status = decision.status
        locked.ai_verified = decision.verified
        locked.ai_model_version = (assessment.model_version or '')[:100]
        locked.ai_image_reference = image_reference[:500]

        if decision.status == Status.INVALID_IMAGE:
            locked.freshness_score = None
            locked.ai_confidence = None
        else:
            locked.freshness_score = assessment.freshness_score
            locked.ai_confidence = assessment.confidence

        # The freshness percentage buyers see: only for a confident result.
        locked.freshness_scanned_at = now if has_displayable_percentage(assessment, decision) else None

        if decision.verified:
            locked.ai_verified_at = now
            locked.ai_verification_expires_at = now + timedelta(hours=settings.AI_VERIFICATION_DURATION_HOURS)
        else:
            locked.ai_verified_at = None
            locked.ai_verification_expires_at = None

        # Advisory only: a "not fresh" verdict never hides or blocks the
        # listing. It flags it for staff to look at; any other result clears it.
        flagged = decision.status == Status.NOT_FRESH
        if flagged and not locked.ai_flagged:
            locked.ai_flagged_at = now
        elif not flagged:
            locked.ai_flagged_at = None
        locked.ai_flagged = flagged

        locked.save(update_fields=[
            'freshness_status', 'ai_verified', 'freshness_score', 'ai_confidence',
            'ai_verified_at', 'ai_verification_expires_at', 'ai_model_version',
            'ai_image_reference', 'freshness_scanned_at', 'ai_flagged', 'ai_flagged_at', 'updated_at',
        ])
    return locked


def run_freshness_check(product, client=None):
    """
    Full server-side flow: read the stored photo, assess it with Gemini, apply
    Django's rules and save. Raises FreshnessServiceError (nothing saved) or
    PhotoChangedDuringCheck. Returns (product, assessment, decision).
    """
    image_bytes, reference = read_current_photo(product)
    assessment = assess_freshness(image_bytes, client=client)
    decision = decide(assessment)
    saved = apply_decision(product, assessment, decision, reference)
    return saved, assessment, decision


# ---------------------------------------------------------------------------
# Scan before publishing (Add Product)
# ---------------------------------------------------------------------------

def photo_fingerprint(image_bytes):
    return hashlib.sha256(image_bytes).hexdigest()


def scan_photo(image_bytes, user, client=None):
    """
    Assesses a photo that is not saved to any product yet. Stores nothing.
    Returns (assessment, decision, scan_token); the token is issued for any
    result with a displayable freshness percentage (verified or not) and is
    None for an uncertain or unusable-photo result.
    """
    assessment = assess_freshness(image_bytes, client=client)
    decision = decide(assessment)
    token = None
    if has_displayable_percentage(assessment, decision):
        token = signing.dumps(
            {
                'u': user.pk,
                'h': photo_fingerprint(image_bytes),
                'a': assessment.status.value,
                's': assessment.freshness_score,
                'c': assessment.confidence,
                'q': assessment.image_quality.value,
                'm': (assessment.model_version or '')[:100],
                't': timezone.now().timestamp(),
            },
            salt=SCAN_TOKEN_SALT,
        )
    return assessment, decision, token


def apply_scan_token(product, token, cover_bytes, user, fingerprint=None):
    """
    Applies a pre-publish scan to a just-created product: its freshness
    percentage, and the verification when the result is FRESH. Returns True
    when the result was applied.

    Every condition is re-checked here, so a token can never apply anything
    it was not issued for: a valid signature, issued to this user within
    FRESHNESS_SCAN_TOKEN_MAX_AGE_MINUTES, for these exact photo bytes, decided
    again under today's thresholds, and the seller's current plan still
    including AI freshness. Applying a token is not charged again: the scan
    that issued it already was.
    """
    from subscriptions import plans
    from subscriptions.entitlements import has_feature

    if not token or not cover_bytes or user is None:
        return False
    try:
        payload = signing.loads(
            token,
            salt=SCAN_TOKEN_SALT,
            max_age=settings.FRESHNESS_SCAN_TOKEN_MAX_AGE_MINUTES * 60,
        )
    except signing.BadSignature:  # includes SignatureExpired
        logger.info('Ignored an invalid or expired freshness scan token for user %s.', user.pk)
        return False

    try:
        expected = fingerprint or photo_fingerprint(cover_bytes)
        if payload.get('u') != user.pk or payload.get('h') != expected:
            return False
        score = int(payload['s'])
        confidence = float(payload['c'])
        scanned_at = datetime.fromtimestamp(float(payload['t']), tz=dt_timezone.utc)
        quality = ImageQuality(payload.get('q', ImageQuality.GOOD.value))
        # Tokens issued before 'a' existed were only ever issued for FRESH.
        ai_status = AssessmentStatus(payload.get('a', AssessmentStatus.FRESH.value))
    except (KeyError, TypeError, ValueError):
        return False

    if not has_feature(user, plans.AI_FRESHNESS):
        return False

    reference = product.current_ai_image_reference()
    if not reference:
        return False

    assessment = FreshnessAssessment(
        detected_product='',
        freshness_score=score,
        confidence=confidence,
        status=ai_status,
        image_quality=quality,
        model_version=payload.get('m', ''),
    )
    decision = decide(assessment)
    if not has_displayable_percentage(assessment, decision):
        return False
    try:
        # The 24 hours run from the moment the photo was actually assessed.
        apply_decision(product, assessment, decision, reference, now=scanned_at)
    except PhotoChangedDuringCheck:
        return False
    return True
