"""
Which Seller Agreement is current, whether a seller has accepted it, and the
check every selling action runs on the server.

* The *current* agreement is the newest published version whose effective
  date has arrived (Asia/Manila).
* The *required* agreement is the newest current version marked
  ``requires_reacceptance`` (a material change). A seller who accepted that
  version, or any later one, may sell.
"""
from zoneinfo import ZoneInfo

from django.conf import settings
from django.db import IntegrityError, transaction
from django.utils import timezone
from rest_framework import status
from rest_framework.exceptions import APIException

from .models import SellerAgreement, SellerAgreementAcceptance

MANILA = ZoneInfo('Asia/Manila')
SELLER_AGREEMENT_REQUIRED = 'SELLER_AGREEMENT_REQUIRED'
REQUIRED_MESSAGE = (
    'Please read and accept the BagsakAni Seller Agreement before selling. '
    'Open Seller Dashboard > Seller Agreement.'
)


class SellerAgreementRequired(APIException):
    status_code = status.HTTP_403_FORBIDDEN
    default_detail = REQUIRED_MESSAGE
    default_code = 'seller_agreement_required'

    def __init__(self, agreement=None):
        super().__init__(REQUIRED_MESSAGE)
        self.agreement = agreement

    def payload(self):
        return {
            'error_code': SELLER_AGREEMENT_REQUIRED,
            'detail': REQUIRED_MESSAGE,
            'message': REQUIRED_MESSAGE,
            'required_version': getattr(self.agreement, 'version', None),
        }


def manila_today():
    return timezone.now().astimezone(MANILA).date()


def _effective():
    return SellerAgreement.objects.filter(is_published=True, effective_date__lte=manila_today())


def current_agreement():
    return _effective().order_by('-effective_date', '-id').first()


def required_agreement():
    return _effective().filter(requires_reacceptance=True).order_by('-effective_date', '-id').first()


def _not_older_than(agreement):
    """Versions at or after ``agreement`` in (effective_date, id) order."""
    from django.db.models import Q
    return Q(agreement__effective_date__gt=agreement.effective_date) | Q(
        agreement__effective_date=agreement.effective_date, agreement__id__gte=agreement.id,
    )


def latest_acceptance(seller):
    return SellerAgreementAcceptance.objects.filter(seller=seller).select_related('agreement').order_by(
        '-agreement__effective_date', '-agreement__id',
    ).first()


def has_accepted_required(seller, required=None):
    required = required if required is not None else required_agreement()
    if required is None:
        return True  # nothing has been published yet
    return SellerAgreementAcceptance.objects.filter(
        _not_older_than(required), seller=seller, status=SellerAgreementAcceptance.Status.ACCEPTED,
    ).exists()


def enforcement_enabled():
    return getattr(settings, 'SELLER_AGREEMENT_ENFORCED', True)


def require_seller_agreement(user):
    """
    Raise ``SellerAgreementRequired`` (HTTP 403, error_code
    SELLER_AGREEMENT_REQUIRED) unless ``user`` may sell under the current
    agreement. Administrators are not sellers and are never blocked.
    """
    if not enforcement_enabled() or user is None or not user.is_authenticated:
        return
    if getattr(user, 'is_admin_user', False):
        return
    seller = getattr(user, 'seller_profile', None)
    if seller is None:
        return  # other permission checks reject non-sellers
    required = required_agreement()
    if not has_accepted_required(seller, required):
        raise SellerAgreementRequired(required)


def _client_ip(request):
    try:
        from config.throttling import get_client_ip
        return get_client_ip(request)
    except Exception:
        return request.META.get('REMOTE_ADDR')


def accept(seller, user, agreement, request=None):
    """
    Record ``seller`` accepting ``agreement``. Accepting the same version twice
    returns the first record unchanged (double taps / retries are harmless).
    Returns ``(acceptance, created)``.
    """
    existing = SellerAgreementAcceptance.objects.filter(seller=seller, agreement=agreement).first()
    if existing:
        return existing, False
    now = timezone.now()
    try:
        with transaction.atomic():
            acceptance = SellerAgreementAcceptance.objects.create(
                seller=seller,
                user=user,
                agreement=agreement,
                agreement_version=agreement.version,
                agreement_title=agreement.title,
                agreement_effective_date=agreement.effective_date,
                agreement_text=agreement.content,
                agreement_text_sha256=agreement.content_sha256,
                accepted_at=now,
                accepted_at_manila=now.astimezone(MANILA).isoformat(timespec='seconds'),
                ip_address=_client_ip(request) if request is not None else None,
                user_agent=(request.META.get('HTTP_USER_AGENT', '')[:300] if request is not None else ''),
            )
    except IntegrityError:
        return SellerAgreementAcceptance.objects.get(seller=seller, agreement=agreement), False
    return acceptance, True


def status_for(seller):
    current = current_agreement()
    required = required_agreement()
    latest = latest_acceptance(seller) if seller is not None else None
    accepted = has_accepted_required(seller, required) if seller is not None else False
    return {
        'current_version': getattr(current, 'version', None),
        'required_version': getattr(required, 'version', None),
        'has_accepted_current': accepted,
        'acceptance_required': bool(required) and not accepted and enforcement_enabled(),
        'accepted_version': latest.agreement_version if latest else None,
        'accepted_at': latest.accepted_at_manila if latest else None,
    }
