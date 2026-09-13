from rest_framework.exceptions import Throttled
from rest_framework.views import exception_handler as drf_exception_handler

from config.throttling import RATE_LIMITED_MESSAGE


def api_exception_handler(exc, context):
    """
    DRF's default handler, except a throttled request gets a fixed, generic
    message. DRF's own text ("Expected available in N seconds") hints at the
    limiter's internals; the wait is still sent in the Retry-After header,
    which the default handler sets from ``exc.wait``.
    """
    response = drf_exception_handler(exc, context)
    if response is not None and isinstance(exc, Throttled):
        response.data = {'detail': RATE_LIMITED_MESSAGE}
    return response
