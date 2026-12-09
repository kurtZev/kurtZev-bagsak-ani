"""
Per-request memo for rows read many times while serving one request.

MarketSettings.get() is called from dozens of places; under one request each
call used to be its own database round trip. The memo lives only for the
request (a ContextVar the middleware opens and closes), so nothing is cached
between requests: a fee change in Admin applies to the very next request, on
every instance, with no invalidation to get wrong. Outside a request
(management commands, cron, shell) there is no memo and every call queries.
"""

from contextvars import ContextVar

_memo: ContextVar = ContextVar('request_memo', default=None)


def get_or_load(key, loader):
    memo = _memo.get()
    if memo is None:
        return loader()
    if key not in memo:
        memo[key] = loader()
    return memo[key]


def forget(key):
    memo = _memo.get()
    if memo is not None:
        memo.pop(key, None)


class RequestMemoMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        token = _memo.set({})
        try:
            return self.get_response(request)
        finally:
            _memo.reset(token)
