from rest_framework.exceptions import Throttled
from rest_framework.views import exception_handler as drf_exception_handler

from config.throttling import RATE_LIMITED_MESSAGE


def api_exception_handler(exc, context):
    """
    DRF's default handler, except a throttled request gets a fixed, generic
    message. DRF's own text ("Expected available in N seconds") hints at the
    limiter's internals; the wait is still sent in the Retry-After header,
    which the default handler sets from ``exc.wait``.

    Subscription refusals keep their machine-readable ``error_code`` so the
    app can explain them instead of showing a raw server message.
    """
    from agreements.services import SellerAgreementRequired
    from orders.price_guard import PriceChanged
    from subscriptions.errors import SubscriptionDenied

    response = drf_exception_handler(exc, context)
    if response is None:
        return None
    if isinstance(exc, Throttled):
        response.data = {'detail': RATE_LIMITED_MESSAGE}
    elif isinstance(exc, (SubscriptionDenied, SellerAgreementRequired, PriceChanged)):
        response.data = exc.payload()
    return response
