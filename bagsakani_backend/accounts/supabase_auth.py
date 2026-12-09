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


def fetch_auth_user(token):
    """
    Supabase's own record of the signed-in user (GET /auth/v1/user with the
    user's token). Needs only the public (publishable) key.
    """
    import requests

    key = (getattr(settings, 'SUPABASE_PUBLISHABLE_KEY', '') or '').strip()
    if not key:
        raise SupabaseAuthUnavailable('SUPABASE_PUBLISHABLE_KEY is not set.')
    try:
        resp = requests.get(
            f'{supabase_url()}/auth/v1/user',
            headers={'apikey': key, 'Authorization': f'Bearer {token}'},
            timeout=10,
        )
    except requests.RequestException as e:
        logger.error('Supabase user lookup failed: %s', type(e).__name__)
        raise SupabaseAuthUnavailable(type(e).__name__) from e
    if resp.status_code in (401, 403):
        raise InvalidSupabaseToken('Supabase refused the token.')
    if resp.status_code != 200:
        logger.error('Supabase user lookup answered %s', resp.status_code)
        raise SupabaseAuthUnavailable(f'HTTP {resp.status_code}')
    try:
        return resp.json()
    except ValueError as e:
        raise SupabaseAuthUnavailable('Bad JSON from Supabase.') from e


def email_is_verified(claims, token):
    """
    Whether Supabase confirmed the token's email, asked from Supabase itself.

    Not read from the token: ``user_metadata`` (where ``email_verified`` sits)
    can be edited by the user with updateUser(), so a person could mark an
    address they do not own as confirmed and be linked to its account.
    ``email_confirmed_at`` on the server record cannot be set by the user;
    Google sign-ins have it set by Supabase.
    """
    record = fetch_auth_user(token)
    if str(record.get('id') or '') != str(claims.get('sub') or ''):
        raise InvalidSupabaseToken('Token and user record disagree.')
    if (record.get('email') or '').strip().lower() != (claims.get('email') or '').strip().lower():
        return False
    return bool(record.get('email_confirmed_at'))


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
