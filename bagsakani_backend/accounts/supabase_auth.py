"""
Supabase Auth access-token verification for the /api/auth/supabase/ exchange.

The app signs in with Supabase (email + password, or Google on web, Android
and iOS) and sends the session's access token here once; Django answers with
its usual SimpleJWT session, so every order, shop and chat stays on the same
User.id.

Tokens are checked against the project's public signing keys (JWKS) at
``{SUPABASE_URL}/auth/v1/.well-known/jwks.json``. Only asymmetric keys
(ES256, RS256) are accepted: a legacy HS256 token would need the project's
shared JWT secret on this server, and ``alg: none`` is never valid. No
Supabase secret or service key is needed here.

Fails closed: without SUPABASE_URL there are no Supabase logins.
"""
import logging
import threading

import jwt
from django.conf import settings

logger = logging.getLogger(__name__)

ALLOWED_ALGORITHMS = ('ES256', 'RS256')
AUDIENCE = 'authenticated'
# Tolerated clock difference between Cloudflare and Supabase.
CLOCK_SKEW_SECONDS = 10
# Providers whose email address the provider itself has confirmed.
EMAIL_TRUSTED_PROVIDERS = ('google', 'apple')


class SupabaseAuthUnavailable(Exception):
    """Supabase tokens cannot be checked right now (not configured, keys unreachable)."""


class InvalidSupabaseToken(Exception):
    """Malformed, expired, wrongly signed, for another project, or anonymous."""


_client_lock = threading.Lock()
_clients = {}


def supabase_url():
    return (getattr(settings, 'SUPABASE_URL', '') or '').strip().rstrip('/')


def issuer():
    return f'{supabase_url()}/auth/v1'


def jwks_client():
    """One cached PyJWKClient per project URL (keys cached for an hour)."""
    base = supabase_url()
    if not base:
        raise SupabaseAuthUnavailable('SUPABASE_URL is not set.')
    with _client_lock:
        client = _clients.get(base)
        if client is None:
            client = jwt.PyJWKClient(
                f'{base}/auth/v1/.well-known/jwks.json',
                cache_keys=True,
                lifespan=3600,
                timeout=10,
            )
            _clients[base] = client
        return client


def verify_supabase_access_token(token):
    """
    Returns the claims of a valid Supabase access token for this project.

    Raises InvalidSupabaseToken for anything the client got wrong and
    SupabaseAuthUnavailable for anything the server got wrong, so callers can
    answer 401 and 503.
    """
    if not token or not isinstance(token, str):
        raise InvalidSupabaseToken('No token.')
    if not supabase_url():
        raise SupabaseAuthUnavailable('SUPABASE_URL is not set.')

    try:
        header = jwt.get_unverified_header(token)
    except jwt.PyJWTError as e:
        raise InvalidSupabaseToken(type(e).__name__) from e
    if header.get('alg') not in ALLOWED_ALGORITHMS:
        # Checked before any key lookup: HS256 / none never get further.
        logger.info('Rejected Supabase token: algorithm %r', header.get('alg'))
        raise InvalidSupabaseToken('Algorithm not allowed.')

    try:
        signing_key = jwks_client().get_signing_key_from_jwt(token)
    except jwt.PyJWKClientConnectionError as e:
        logger.error('Supabase signing keys unreachable: %s', type(e).__name__)
        raise SupabaseAuthUnavailable(type(e).__name__) from e
    except jwt.PyJWTError as e:
        # Unknown kid, malformed token.
        logger.info('Rejected Supabase token: %s', type(e).__name__)
        raise InvalidSupabaseToken(type(e).__name__) from e

    try:
        claims = jwt.decode(
            token,
            signing_key.key,
            algorithms=list(ALLOWED_ALGORITHMS),
            audience=AUDIENCE,
            issuer=issuer(),
            leeway=CLOCK_SKEW_SECONDS,
            options={'require': ['exp', 'iat', 'sub', 'iss', 'aud']},
        )
    except jwt.PyJWTError as e:
        # Log the type only: messages can quote token contents.
        logger.info('Rejected Supabase token: %s', type(e).__name__)
        raise InvalidSupabaseToken(type(e).__name__) from e

    if claims.get('role') != 'authenticated' or claims.get('is_anonymous') is True:
        raise InvalidSupabaseToken('Not a signed-in user.')
    return claims


def email_is_verified(claims):
    """
    Whether Supabase (or the sign-in provider) confirmed the token's email.
    Supabase copies ``email_verified`` into user_metadata once the email is
    confirmed; Google and Apple confirm their own addresses.
    """
    meta = claims.get('user_metadata') or {}
    if meta.get('email_verified') is True:
        return True
    app_meta = claims.get('app_metadata') or {}
    return app_meta.get('provider') in EMAIL_TRUSTED_PROVIDERS


def signed_in_at(claims):
    """
    When the person last actually signed in (not a silent token refresh):
    the newest ``amr`` timestamp. None when the token does not say.
    """
    times = [
        entry.get('timestamp') for entry in (claims.get('amr') or [])
        if isinstance(entry, dict) and isinstance(entry.get('timestamp'), (int, float))
    ]
    return max(times) if times else None
