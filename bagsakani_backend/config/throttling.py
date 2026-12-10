"""
Rate limiting for BagSakAni.

Why not DRF's stock AnonRateThrottle / ScopedRateThrottle
---------------------------------------------------------
* They throttle every HTTP method of a view, so a product list whose POST must
  be limited would also throttle public browsing (GET).
* They key anonymous clients on the *whole* X-Forwarded-For header unless
  NUM_PROXIES is set, which lets a client rotate a fake header and get a fresh
  limit on every request.
* They read-modify-write a timestamp list, so a burst of concurrent requests
  all read the same (empty) history and all get through.

Instead every limit here is a sliding-window counter held in the shared
``throttle`` cache (see CACHES in settings): ``cache.add`` creates the window
and ``cache.incr`` counts the hit *before* the view runs, so concurrent
requests are counted too. The ``throttle`` cache is Redis or the database in
production -- never per-process memory -- so every Render instance and worker
sees the same counters and a restart does not reset them.

Rates live in REST_FRAMEWORK['DEFAULT_THROTTLE_RATES'] and accept an optional
window multiplier, e.g. ``'10/15m'`` = 10 requests per 15 minutes.

Responses: DRF turns a failed throttle into HTTP 429 with a Retry-After
header; config.exceptions replaces the body with a generic message.
"""
import hashlib
import ipaddress
import logging
import math
import re
import time
from functools import wraps

from django.conf import settings
from django.core.cache import caches
from django.core.cache.backends.db import DatabaseCache
from django.core.exceptions import ImproperlyConfigured
from django.http import JsonResponse
from rest_framework.settings import api_settings
from rest_framework.throttling import BaseThrottle

logger = logging.getLogger(__name__)

THROTTLE_CACHE_ALIAS = 'throttle'
# Process-memory counters for everyday limits (see _cache_for).
LOCAL_THROTTLE_CACHE_ALIAS = 'throttle_local'

# Limits that guard accounts or paid API calls. These always use the shared
# ``throttle`` cache, so every instance sees the same count and a restart does
# not reset them. Every other scope (browsing, cart, orders, chat, product
# edits, follows, ...) is an abuse backstop and is counted in process memory
# when the shared cache is the database: there, one hit cost about ten
# database round trips (add, incr, read the previous window), which added
# over a second to every list and every save. With one instance the result
# is identical; with several, those backstops allow N x the rate.
SHARED_SCOPES = frozenset({
    'login_ip', 'login_account', 'register_ip', 'email_check_ip',
    'password_reset_ip', 'password_reset_email', 'password_reset_code_email',
    'verification_resend_ip', 'verification_resend_email',
    'auth_token_submit', 'token_refresh', 'password_change',
    'phone_verify', 'account_delete',
    'seller_verification_start', 'seller_verification_document',
    'seller_verification_selfie', 'seller_verification_mobile_confirm',
    'freshness_check', 'knowledge_base_ask',
    'ai_chat', 'ai_chat_burst', 'ai_chat_daily',
    'bagsak_presyo', 'seller_application',
})
RATE_LIMITED_MESSAGE = 'Too many requests. Please try again later.'

SAFE_METHODS = ('GET', 'HEAD', 'OPTIONS')
_PERIODS = {'s': 1, 'm': 60, 'h': 3600, 'd': 86400}
_RATE_RE = re.compile(r'^(\d+)/(\d*)([smhd])[a-z]*$')


def _now():
    # Indirection so tests can move the clock past a window.
    return time.time()


def parse_rate(rate):
    """'10/15m' -> (10, 900). Also accepts DRF's plain forms like '5/min'."""
    match = _RATE_RE.match(str(rate).strip().lower())
    if not match:
        raise ImproperlyConfigured(f'Invalid throttle rate: {rate!r}')
    count, multiplier, unit = match.groups()
    return int(count), int(multiplier or 1) * _PERIODS[unit]


def get_rate(scope):
    rates = api_settings.DEFAULT_THROTTLE_RATES or {}
    if scope not in rates:
        raise ImproperlyConfigured(f'No throttle rate configured for scope {scope!r}.')
    return parse_rate(rates[scope])


# ---------------------------------------------------------------------------
# Client identity
# ---------------------------------------------------------------------------

def get_client_ip(request):
    """
    The client address, taking only as many proxies into account as are
    actually trusted.

    * CLIENT_IP_HEADER (e.g. 'HTTP_CF_CONNECTING_IP'): a single-value header a
      trusted edge proxy overwrites on every request. Used when present.
    * Otherwise TRUSTED_PROXY_COUNT decides how X-Forwarded-For is read: each
      trusted proxy appends the address it received the connection from, so
      the real client is the Nth entry from the *right*. Entries further left
      were supplied by the client and are ignored.
    * TRUSTED_PROXY_COUNT = 0 uses REMOTE_ADDR only (local development).

    IPv6 clients are grouped by /64, because a single subscriber is usually
    handed a whole /64 and could otherwise rotate addresses freely.
    """
    meta = getattr(request, 'META', request)
    candidate = None

    header = getattr(settings, 'CLIENT_IP_HEADER', '')
    if header:
        candidate = (meta.get(header) or '').split(',')[0].strip() or None

    proxy_count = getattr(settings, 'TRUSTED_PROXY_COUNT', 0)
    if candidate is None and proxy_count > 0:
        forwarded = [
            part.strip()
            for part in (meta.get('HTTP_X_FORWARDED_FOR') or '').split(',')
            if part.strip()
        ]
        if forwarded:
            candidate = forwarded[-min(proxy_count, len(forwarded))]

    if candidate is None:
        candidate = meta.get('REMOTE_ADDR') or ''

    return _normalize_ip(candidate) or _normalize_ip(meta.get('REMOTE_ADDR') or '') or 'unknown'


def _normalize_ip(value):
    value = value.strip()
    # "[2001:db8::1]:443" / "203.0.113.5:443"
    if value.startswith('[') and ']' in value:
        value = value[1:value.index(']')]
    elif value.count(':') == 1:
        value = value.split(':')[0]
    try:
        address = ipaddress.ip_address(value)
    except ValueError:
        return None
    if address.version == 6:
        if address.ipv4_mapped:
            return str(address.ipv4_mapped)
        return str(ipaddress.ip_network(f'{address}/64', strict=False))
    return str(address)


def hash_identifier(value):
    """Cache keys never contain raw emails."""
    return hashlib.sha256(value.encode('utf-8')).hexdigest()[:32]


def normalize_email(value):
    if not isinstance(value, str):
        return None
    value = value.strip().lower()
    return value or None


# ---------------------------------------------------------------------------
# Counter core
# ---------------------------------------------------------------------------

def _cache_for(scope):
    """The shared ``throttle`` cache, or process memory for everyday scopes
    when the shared cache is the (slow, remote) database. Tests and Redis
    setups always get the shared cache."""
    cache = caches[THROTTLE_CACHE_ALIAS]
    if scope in SHARED_SCOPES or not isinstance(cache, DatabaseCache):
        return cache
    return caches[LOCAL_THROTTLE_CACHE_ALIAS]


def _key(scope, ident, bucket):
    return f'rl:{scope}:{ident}:{bucket}'


def hit(scope, ident):
    """
    Counts one request against ``scope`` for ``ident``.
    Returns (allowed, retry_after_seconds).

    Sliding-window approximation: the previous window's count is weighted by
    how much of it still overlaps the last ``duration`` seconds. Plain fixed
    windows reset on the clock boundary, so a lockout could end seconds after
    it began and a burst straddling a boundary got twice the limit.

    A cache outage fails open (the request is allowed and the error logged)
    so a Redis blip cannot lock every user out of the app.
    """
    limit, duration = get_rate(scope)
    now = _now()
    bucket = int(now // duration)
    elapsed = now - bucket * duration
    key = _key(scope, ident, bucket)
    cache = _cache_for(scope)
    try:
        # Kept for two windows: it is read back as "previous" in the next one.
        cache.add(key, 0, timeout=2 * duration + 60)
        try:
            count = cache.incr(key)
        except ValueError:
            # The key expired between add() and incr().
            cache.add(key, 1, timeout=2 * duration + 60)
            count = 1
        previous = cache.get(_key(scope, ident, bucket - 1), 0)

        if previous * (1 - elapsed / duration) + count <= limit:
            return True, 0

        # Rejected requests do not use up allowance, so a user retrying while
        # blocked is released on schedule rather than pushed further out.
        try:
            cache.decr(key)
        except ValueError:
            pass
        count -= 1
    except Exception:
        logger.exception('Rate-limit cache unavailable for scope %s; allowing request.', scope)
        return True, 0

    return False, _retry_after(limit, duration, elapsed, count, previous)


def _retry_after(limit, duration, elapsed, count, previous):
    """Seconds until one more request would fit, assuming no other traffic."""
    remaining = duration - elapsed
    room = limit - 1 - count
    if room >= 0 and previous > 0:
        # Still this window: wait for enough of the previous one to slide out.
        wait = duration * (1 - room / previous) - elapsed
        if wait <= remaining:
            return max(1, math.ceil(wait))
    if count <= 0:
        return max(1, math.ceil(remaining))
    # Next window, where this window's count becomes the weighted previous.
    return max(1, math.ceil(remaining + duration * max(0.0, 1 - (limit - 1) / count)))


def reset(scope, ident):
    """Clears the counters for ``ident``, e.g. an account's failed logins after a success."""
    _limit, duration = get_rate(scope)
    bucket = int(_now() // duration)
    try:
        _cache_for(scope).delete_many(
            [_key(scope, ident, bucket), _key(scope, ident, bucket - 1)]
        )
    except Exception:
        logger.exception('Rate-limit cache unavailable while resetting scope %s.', scope)


# ---------------------------------------------------------------------------
# DRF throttle classes
# ---------------------------------------------------------------------------

class WindowThrottle(BaseThrottle):
    """
    Base class. Subclasses set ``scope`` (or read it from the view) and return
    an identity from ``get_ident``; returning None skips the throttle.
    ``methods`` limits which HTTP methods count; None means all.
    """
    scope = None
    methods = None

    def get_scope(self, request, view):
        return self.scope

    def get_ident(self, request, view):
        raise NotImplementedError

    def allow_request(self, request, view):
        self.retry_after = None
        if self.methods is not None and request.method not in self.methods:
            return True
        scope = self.get_scope(request, view)
        if not scope:
            return True
        ident = self.get_ident(request, view)
        if ident is None:
            return True
        allowed, self.retry_after = hit(scope, ident)
        return allowed

    def wait(self):
        return self.retry_after


def _user_or_ip(request):
    user = getattr(request, 'user', None)
    if user is not None and user.is_authenticated:
        return f'user:{user.pk}'
    return f'ip:{get_client_ip(request)}'


class IPThrottle(WindowThrottle):
    methods = ('POST',)

    def get_ident(self, request, view):
        return get_client_ip(request)


class SubmittedEmailThrottle(WindowThrottle):
    """Keyed on the email in the request body, whether or not an account exists."""
    methods = ('POST',)
    email_field = 'email'

    def get_ident(self, request, view):
        try:
            email = normalize_email(request.data.get(self.email_field))
        except AttributeError:
            return None
        return hash_identifier(email) if email else None


class UserThrottle(WindowThrottle):
    """Per signed-in user; falls back to the client IP."""
    methods = ('POST', 'PUT', 'PATCH', 'DELETE')

    def get_ident(self, request, view):
        return _user_or_ip(request)


# --- Authentication -------------------------------------------------------

class LoginIPThrottle(IPThrottle):
    """One address guessing many accounts (password spraying, stuffing)."""
    scope = 'login_ip'


class LoginAccountThrottle(SubmittedEmailThrottle):
    """
    One account attacked from many addresses. Counted per attempt (so a
    parallel burst is counted too) and cleared by a successful login, so a
    user who eventually types the right password starts fresh.
    """
    scope = 'login_account'


class RegisterIPThrottle(IPThrottle):
    scope = 'register_ip'


class EmailCheckIPThrottle(IPThrottle):
    """The sign-up email check: limits probing which addresses are registered."""
    scope = 'email_check_ip'


class PasswordResetIPThrottle(IPThrottle):
    scope = 'password_reset_ip'


class PasswordResetEmailThrottle(SubmittedEmailThrottle):
    """Stops one inbox being mail-bombed from many addresses."""
    scope = 'password_reset_email'


class PasswordResetCodeEmailThrottle(SubmittedEmailThrottle):
    """Forgot-password codes: resends for one inbox, from any address."""
    scope = 'password_reset_code_email'


class VerificationResendIPThrottle(IPThrottle):
    scope = 'verification_resend_ip'


class VerificationResendEmailThrottle(SubmittedEmailThrottle):
    scope = 'verification_resend_email'


class AuthTokenSubmitThrottle(IPThrottle):
    """Email verification and password-reset confirmation tokens."""
    scope = 'auth_token_submit'


class TokenRefreshThrottle(IPThrottle):
    scope = 'token_refresh'


class PasswordChangeThrottle(UserThrottle):
    """A stolen access token must not be able to brute-force the current password."""
    scope = 'password_change'
    methods = ('POST',)


# --- Everything else --------------------------------------------------------

class ScopedWriteThrottle(UserThrottle):
    """
    Default for every API view (DEFAULT_THROTTLE_CLASSES).

    Counts POST/PUT/PATCH/DELETE per user under the view's ``throttle_scope``
    or, when the view declares none, under the generous ``write_default``
    backstop. GET requests are never counted here.

    ``throttle_scope`` may also be a {METHOD: scope} dict for views whose
    methods have different costs.
    """

    def get_scope(self, request, view):
        scope = getattr(view, 'throttle_scope', None)
        if isinstance(scope, dict):
            scope = scope.get(request.method)
        return scope or 'write_default'


class ScopedReadThrottle(WindowThrottle):
    """
    Opt-in GET limit for expensive or scrape-prone listings: only views that
    declare ``read_throttle_scope`` are affected.
    """
    methods = ('GET',)

    def get_scope(self, request, view):
        return getattr(view, 'read_throttle_scope', None)

    def get_ident(self, request, view):
        return _user_or_ip(request)


# ---------------------------------------------------------------------------
# Non-DRF entry points
# ---------------------------------------------------------------------------

def rate_limited_response(retry_after):
    response = JsonResponse({'detail': RATE_LIMITED_MESSAGE}, status=429)
    if retry_after:
        response['Retry-After'] = str(int(retry_after))
    return response


def rate_limit_admin_login(login_view):
    """
    Applies the same login limits to the Django admin login form, which is a
    plain Django view and so never passes through DRF throttling.
    """
    @wraps(login_view)
    def wrapped(request, *args, **kwargs):
        if request.method != 'POST':
            return login_view(request, *args, **kwargs)

        ip = get_client_ip(request)
        email = normalize_email(request.POST.get('username'))
        account = hash_identifier(email) if email else None

        ip_allowed, ip_wait = hit('login_ip', ip)
        account_allowed, account_wait = hit('login_account', account) if account else (True, 0)
        if not (ip_allowed and account_allowed):
            return rate_limited_response(max(ip_wait, account_wait))

        response = login_view(request, *args, **kwargs)
        if account and request.user.is_authenticated:
            reset('login_account', account)
        return response

    return wrapped
