"""
ID Analyzer (API v2) client for seller identity verification.

Every request to ID Analyzer goes through this module; views, serializers
and the workflow only ever see the normalized results below, never a raw
provider response.

Endpoints used (https://developer.idanalyzer.com/help):
  POST {base}/scan  profile + document (+ documentBack): OCR, document
                    recognition, authenticity / anti-forgery checks and an
                    accept / review / reject decision.
  POST {base}/face  profile + reference (the ID front) + face (selfie): 1:1
                    face match plus a liveness check on the selfie.
Both authenticate with the X-API-KEY header and answer with the same
structure: success, transactionId, data, warning[], decision, scores.

Which checks run, and their thresholds, are set in the KYC Profile
(ID_ANALYZER_PROFILE_ID) in the ID Analyzer portal. A check the profile does
not run cannot raise its warning, so the profile must enable document
validation, the anti-forgery checks, face verification and face liveness.

Never logged or kept here: the API key, images, names, ID numbers or provider
response bodies. Logs carry the status code, decision, warning codes and the
transaction id only.
"""
import base64
import logging
from dataclasses import dataclass, field

import requests
from django.conf import settings

logger = logging.getLogger('seller_verification.id_analyzer')


# ---------------------------------------------------------------------------
# Errors -- the caller turns these into friendly messages.
# ---------------------------------------------------------------------------

class IDAnalyzerError(Exception):
    """``code`` is ours and safe to log; the provider's own text is never kept."""
    code = 'PROVIDER_ERROR'


class IDAnalyzerNotConfigured(IDAnalyzerError):
    code = 'NOT_CONFIGURED'


class IDAnalyzerUnavailable(IDAnalyzerError):
    """Network failure, rate limit or a provider-side error: try again later."""
    code = 'UNAVAILABLE'


class IDAnalyzerTimeout(IDAnalyzerUnavailable):
    code = 'TIMEOUT'


class IDAnalyzerRequestRejected(IDAnalyzerError):
    """4xx: our key or profile (401/403) or the payload (400 etc.) was refused."""
    code = 'REQUEST_REJECTED'

    def __init__(self, provider_code='', http_status=None):
        super().__init__(provider_code)
        self.http_status = http_status

    @property
    def is_credentials_problem(self):
        return self.http_status in (401, 403)


# ---------------------------------------------------------------------------
# Warning codes (https://developer.idanalyzer.com/help/validations-warnings)
# ---------------------------------------------------------------------------

UNSUPPORTED_CODES = frozenset({
    'UNRECOGNIZED_DOCUMENT', 'TYPE_NOT_ACCEPTED', 'COUNTRY_NOT_ACCEPTED', 'STATE_NOT_ACCEPTED',
})
EXPIRED_CODES = frozenset({'DOCUMENT_EXPIRED'})
# Image problems a better photo fixes.
DOCUMENT_QUALITY_CODES = frozenset({
    'IMAGE_TOO_BLURRY', 'IMAGE_TOO_SMALL', 'GLARE_DETECTED', 'LOW_TEXT_CONFIDENCE',
    'PHYSICAL_DOCUMENT_MISSING', 'DOCUMENT_FACE_NOT_FOUND', 'DOCUMENT_FACE_LANDMARK_ERR',
    'UNRECOGNIZED_BACK_DOCUMENT', 'UNRECOGNIZED_BACK_BARCODE',
})
# Signs the document may not be genuine or was altered.
AUTHENTICITY_CODES = frozenset({
    'FAKE_ID', 'IMAGE_FORGERY', 'FEATURE_VERIFICATION_FAILED', 'ARTIFICIAL_IMAGE', 'ARTIFICIAL_TEXT',
    'TEXT_FORGERY', 'RECAPTURED_DOCUMENT', 'SCREEN_DETECTED', 'IMAGE_EDITED', 'CHECK_DIGIT_FAILED',
    'BLACK_WHITE_DOCUMENT', 'MRZ_VISUAL_VALID', 'INVALID_CAMERA_PERSPECTIVE', 'INVALID_BACK_DOCUMENT',
    'DOCUMENT_COUNTRY_MISMATCH', 'DOCUMENT_STATE_MISMATCH', 'DOCUMENT_NAME_MISMATCH',
    'DOCUMENT_DOB_MISMATCH',
})
SELFIE_RETAKE_CODES = frozenset({'SELFIE_FACE_NOT_FOUND', 'SELFIE_MULTIPLE_FACES', 'SELFIE_FACE_LANDMARK_ERR'})
DOCUMENT_FACE_CODES = frozenset({'DOCUMENT_FACE_NOT_FOUND', 'DOCUMENT_FACE_LANDMARK_ERR'})
FACE_MISMATCH_CODES = frozenset({'FACE_MISMATCH'})
LIVENESS_CODES = frozenset({'FACE_LIVENESS_ERR', 'RECAPTURED_FACE', 'FACE_IDENTICAL'})
FACE_INTERNAL_ERROR_CODES = frozenset({'INTERNAL_FACE_VERIFICATION_ERR'})

_DECISIONS = ('accept', 'review', 'reject')


# ---------------------------------------------------------------------------
# Normalized results
# ---------------------------------------------------------------------------

@dataclass
class DocumentCheckResult:
    """
    outcome: PASSED, REVIEW, RETAKE, UNSUPPORTED, EXPIRED or FAILED.

    The four questions are answered separately on purpose:
      ocr_succeeded         -- text could be read (says nothing about authenticity)
      document_supported    -- a recognized document from the expected country
      authenticity_passed   -- True: no authenticity warning and an accept
                               decision; False: an authenticity warning was
                               raised; None: not determined (review)
      outcome == REVIEW     -- the provider asks for a human to look
    """
    outcome: str
    decision: str
    ocr_succeeded: bool
    document_supported: bool | None
    authenticity_passed: bool | None
    warning_codes: list = field(default_factory=list)
    transaction_id: str = ''
    provider_document_type: str = ''
    country_iso2: str = ''
    # For RETAKE / UNSUPPORTED: BLURRY, GLARE, NOT_PHYSICAL, UNREADABLE, TYPE_MISMATCH.
    detail: str = ''
    # Personal data: excluded from repr so it cannot reach a log by accident.
    full_name: str = field(default='', repr=False)
    date_of_birth: str = field(default='', repr=False)
    document_number: str = field(default='', repr=False)


@dataclass
class FaceCheckResult:
    """
    outcome: PASSED, REVIEW, RETAKE_SELFIE, RETAKE_DOCUMENT, FACE_MISMATCH,
    LIVENESS_FAILED or FAILED. face_match_passed / liveness_passed are None
    when the check could not be made (no usable face).
    """
    outcome: str
    decision: str
    face_match_passed: bool | None
    liveness_passed: bool | None
    face_match_score: float | None = None
    warning_codes: list = field(default_factory=list)
    transaction_id: str = ''
    detail: str = ''


# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

def configuration_problems():
    """Names of missing or unsafe settings (never their values)."""
    problems = []
    if not getattr(settings, 'ID_ANALYZER_API_KEY', ''):
        problems.append('ID_ANALYZER_API_KEY is not set')
    if not getattr(settings, 'ID_ANALYZER_PROFILE_ID', ''):
        problems.append('ID_ANALYZER_PROFILE_ID is not set')
    base_url = getattr(settings, 'ID_ANALYZER_BASE_URL', '') or ''
    if not base_url:
        problems.append('ID_ANALYZER_BASE_URL is not set')
    elif not base_url.startswith('https://') and not settings.DEBUG:
        problems.append('ID_ANALYZER_BASE_URL must use https://')
    return problems


def is_configured():
    return not configuration_problems()


# ---------------------------------------------------------------------------
# Client
# ---------------------------------------------------------------------------

def _b64(data):
    return base64.b64encode(data).decode('ascii')


class IDAnalyzerClient:

    def __init__(self, api_key, base_url, profile_id, timeout=60, session=None):
        self._api_key = api_key
        self._base_url = base_url.rstrip('/')
        self._profile_id = profile_id
        self._timeout = timeout
        self._session = session or requests

    def __repr__(self):
        # Never print the key.
        return f'<IDAnalyzerClient {self._base_url}>'

    @classmethod
    def from_settings(cls):
        problems = configuration_problems()
        if problems:
            raise IDAnalyzerNotConfigured('; '.join(problems))
        return cls(
            api_key=settings.ID_ANALYZER_API_KEY,
            base_url=settings.ID_ANALYZER_BASE_URL,
            profile_id=settings.ID_ANALYZER_PROFILE_ID,
            timeout=settings.ID_ANALYZER_TIMEOUT_SECONDS,
        )

    def verify_document(self, front, back=None, *, restrict_type='', expected_country='PH',
                        custom_data=''):
        """Document check (/scan) on the ID front (and back) image bytes."""
        payload = {
            'profile': self._profile_id,
            'document': _b64(front),
            'restrictCountry': expected_country,
        }
        if back:
            payload['documentBack'] = _b64(back)
        if restrict_type:
            payload['restrictType'] = restrict_type
        if custom_data:
            payload['customData'] = custom_data
        raw = self._post('scan', payload)
        result = normalize_document_response(raw, expected_country=expected_country,
                                             expected_type=restrict_type)
        logger.info(
            'ID Analyzer document check: outcome=%s decision=%s warnings=%s ref=%s',
            result.outcome, result.decision, ','.join(result.warning_codes) or '-', result.transaction_id,
        )
        return result

    def verify_face(self, reference, selfie_frames, *, custom_data=''):
        """Face match + liveness (/face): selfie frames against the ID front."""
        frames = [frame for frame in selfie_frames if frame]
        if not reference or not frames:
            raise ValueError('A reference image and at least one selfie frame are required.')
        payload = {
            'profile': self._profile_id,
            'reference': _b64(reference),
            # Several frames, comma separated, improve the liveness result.
            'face': ','.join(_b64(frame) for frame in frames),
        }
        if custom_data:
            payload['customData'] = custom_data
        raw = self._post('face', payload)
        result = normalize_face_response(raw)
        logger.info(
            'ID Analyzer face check: outcome=%s decision=%s warnings=%s ref=%s',
            result.outcome, result.decision, ','.join(result.warning_codes) or '-', result.transaction_id,
        )
        return result

    def _post(self, path, payload):
        url = f'{self._base_url}/{path}'
        try:
            response = self._session.post(
                url,
                json=payload,
                headers={
                    'X-API-KEY': self._api_key,
                    'Content-Type': 'application/json',
                    'Accept': 'application/json',
                },
                timeout=(10, self._timeout),
            )
        except requests.Timeout as exc:
            logger.warning('ID Analyzer /%s timed out.', path)
            raise IDAnalyzerTimeout('timeout') from exc
        except requests.RequestException as exc:
            logger.warning('ID Analyzer /%s unreachable (%s).', path, type(exc).__name__)
            raise IDAnalyzerUnavailable('unreachable') from exc

        status = response.status_code
        try:
            body = response.json()
        except ValueError:
            body = None

        error = body.get('error') if isinstance(body, dict) else None
        if status == 200 and isinstance(body, dict) and not error:
            return body

        error_code = error.get('code', '') if isinstance(error, dict) else ''
        if status in (400, 401, 403, 404, 413, 422):
            # Configuration (key, profile) or payload problem on our side.
            logger.error('ID Analyzer /%s refused the request: HTTP %s %s', path, status, error_code)
            raise IDAnalyzerRequestRejected(error_code, http_status=status)
        logger.warning('ID Analyzer /%s failed: HTTP %s %s', path, status, error_code)
        raise IDAnalyzerUnavailable(error_code or str(status))


# ---------------------------------------------------------------------------
# Response normalization
# ---------------------------------------------------------------------------

def _warnings(raw):
    """(all codes in order, codes that count toward review/reject)."""
    all_codes, active = [], set()
    for item in raw.get('warning') or []:
        if not isinstance(item, dict):
            continue
        code = str(item.get('code') or '').strip().upper()
        if not code:
            continue
        if code not in all_codes:
            all_codes.append(code)
        # A warning without its own decision is treated as counting.
        if str(item.get('decision') or 'review').lower() in ('review', 'reject'):
            active.add(code)
    return all_codes, active


def _decision(raw):
    decision = str(raw.get('decision') or '').strip().lower()
    return decision if decision in _DECISIONS else ''


def _field(data, *keys):
    """The most confident value among the candidates of the first key present."""
    for key in keys:
        candidates = data.get(key)
        if isinstance(candidates, list) and candidates:
            best = max(
                (c for c in candidates if isinstance(c, dict) and c.get('value') not in (None, '')),
                key=lambda c: c.get('confidence') or 0,
                default=None,
            )
            if best is not None:
                return str(best['value']).strip()
        elif isinstance(candidates, (str, int)) and str(candidates).strip():
            return str(candidates).strip()
    return ''


def _full_name(data):
    full = _field(data, 'fullName')
    if full:
        return full
    parts = [_field(data, key) for key in ('firstName', 'middleName', 'lastName')]
    return ' '.join(part for part in parts if part)


def _iso_date(value):
    """'1985/03/28' or '1985-03-28' -> '1985-03-28'; anything else -> ''."""
    value = (value or '').replace('/', '-')
    parts = value.split('-')
    if len(parts) == 3 and all(part.isdigit() for part in parts) and len(parts[0]) == 4:
        return f'{parts[0]}-{int(parts[1]):02d}-{int(parts[2]):02d}'
    return ''


def normalize_document_response(raw, expected_country='PH', expected_type=''):
    data = raw.get('data') if isinstance(raw.get('data'), dict) else {}
    codes, active = _warnings(raw)
    decision = _decision(raw)

    full_name = _full_name(data)
    document_number = _field(data, 'documentNumber', 'personalNumber')
    date_of_birth = _iso_date(_field(data, 'dob'))
    country = _field(data, 'countryIso2').upper()[:2]
    provider_type = _field(data, 'documentType').upper()[:2]

    ocr_succeeded = bool(full_name or document_number or date_of_birth)
    wrong_country = bool(country) and country != expected_country
    wrong_type = bool(expected_type and provider_type) and provider_type not in expected_type

    if active & UNSUPPORTED_CODES or wrong_country or wrong_type:
        document_supported = False
    elif country or provider_type or ocr_succeeded:
        document_supported = True
    else:
        document_supported = None

    if active & AUTHENTICITY_CODES:
        authenticity_passed = False
    elif decision == 'accept':
        authenticity_passed = True
    else:
        authenticity_passed = None

    detail = ''
    if document_supported is False:
        outcome = 'UNSUPPORTED'
        detail = 'TYPE_MISMATCH' if wrong_type and not wrong_country else ''
    elif active & EXPIRED_CODES:
        outcome = 'EXPIRED'
    elif decision == 'reject':
        quality = active & DOCUMENT_QUALITY_CODES
        if authenticity_passed is False:
            outcome = 'FAILED'
        elif quality or not ocr_succeeded:
            outcome = 'RETAKE'
            detail = _quality_detail(quality)
        else:
            outcome = 'FAILED'
    elif decision == 'accept' and ocr_succeeded:
        outcome = 'PASSED'
    else:
        # The provider asks for review, accepted without readable data, or
        # sent no decision at all: a person looks at it.
        outcome = 'REVIEW'

    return DocumentCheckResult(
        outcome=outcome,
        decision=decision,
        ocr_succeeded=ocr_succeeded,
        document_supported=document_supported,
        authenticity_passed=authenticity_passed,
        warning_codes=codes,
        transaction_id=str(raw.get('transactionId') or '')[:64],
        provider_document_type=provider_type,
        country_iso2=country,
        detail=detail,
        full_name=full_name,
        date_of_birth=date_of_birth,
        document_number=document_number,
    )


def _quality_detail(codes):
    if 'GLARE_DETECTED' in codes:
        return 'GLARE'
    if 'PHYSICAL_DOCUMENT_MISSING' in codes:
        return 'NOT_PHYSICAL'
    if codes & {'IMAGE_TOO_BLURRY', 'IMAGE_TOO_SMALL', 'DOCUMENT_FACE_LANDMARK_ERR'}:
        return 'BLURRY'
    return 'UNREADABLE'


def normalize_face_response(raw):
    codes, _active = _warnings(raw)
    decision = _decision(raw)
    found = set(codes)
    transaction_id = str(raw.get('transactionId') or '')[:64]

    if found & FACE_INTERNAL_ERROR_CODES:
        logger.warning('ID Analyzer face check hit a provider-side error; ref=%s', transaction_id)
        raise IDAnalyzerUnavailable('INTERNAL_FACE_VERIFICATION_ERR')

    score = None
    scores = raw.get('scores')
    if isinstance(scores, dict) and isinstance(scores.get('faceCompare'), (int, float)):
        score = float(scores['faceCompare'])

    if found & SELFIE_RETAKE_CODES:
        return FaceCheckResult(
            outcome='RETAKE_SELFIE', decision=decision, face_match_passed=None, liveness_passed=None,
            face_match_score=score, warning_codes=codes, transaction_id=transaction_id,
            detail='MULTIPLE_FACES' if 'SELFIE_MULTIPLE_FACES' in found else 'NO_FACE',
        )
    if found & DOCUMENT_FACE_CODES:
        return FaceCheckResult(
            outcome='RETAKE_DOCUMENT', decision=decision, face_match_passed=None, liveness_passed=None,
            face_match_score=score, warning_codes=codes, transaction_id=transaction_id,
        )

    # Match and liveness failures count whatever weight the profile gives them.
    face_match_passed = not (found & FACE_MISMATCH_CODES)
    liveness_passed = not (found & LIVENESS_CODES)
    if not liveness_passed:
        outcome = 'LIVENESS_FAILED'
    elif not face_match_passed:
        outcome = 'FACE_MISMATCH'
    elif decision == 'reject':
        outcome = 'FAILED'
    elif decision == 'accept':
        outcome = 'PASSED'
    else:
        outcome = 'REVIEW'

    return FaceCheckResult(
        outcome=outcome, decision=decision, face_match_passed=face_match_passed,
        liveness_passed=liveness_passed, face_match_score=score, warning_codes=codes,
        transaction_id=transaction_id,
    )


def get_client():
    """The configured client. Tests replace this to avoid real API calls."""
    return IDAnalyzerClient.from_settings()
