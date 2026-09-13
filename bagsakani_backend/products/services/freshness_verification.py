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
"""
from dataclasses import dataclass
from datetime import timedelta

from django.conf import settings
from django.db import transaction
from django.utils import timezone

from ai_services.freshness_service import (
    AssessmentStatus,
    FreshnessAssessment,
    FreshnessImageError,
    FreshnessMissingImageError,
    ImageQuality,
    assess_freshness,
)
from products.models import Product

Status = Product.FreshnessStatus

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

        if decision.verified:
            locked.ai_verified_at = now
            locked.ai_verification_expires_at = now + timedelta(hours=settings.AI_VERIFICATION_DURATION_HOURS)
        else:
            locked.ai_verified_at = None
            locked.ai_verification_expires_at = None

        locked.save(update_fields=[
            'freshness_status', 'ai_verified', 'freshness_score', 'ai_confidence',
            'ai_verified_at', 'ai_verification_expires_at', 'ai_model_version',
            'ai_image_reference', 'updated_at',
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
