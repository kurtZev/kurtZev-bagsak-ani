"""
Firebase ID-token verification for the Firebase login exchange.

Reuses the Firebase Admin app that notifications.fcm_service already sets up
for push notifications -- same credentials (FIREBASE_SERVICE_ACCOUNT_JSON,
FIREBASE_CREDENTIALS_PATH or firebase-credentials.json), same default app.
Whichever runs first, a push or a login, initializes it; the other reuses it.

Unlike FCM, which falls back to a logging "mock mode" without credentials,
this fails closed: no Firebase app means no Firebase logins.
"""
import logging

logger = logging.getLogger(__name__)

# Tolerated clock difference between Render and Google when checking the
# token's issued-at / expiry times. Firebase allows at most 60.
CLOCK_SKEW_SECONDS = 10


class FirebaseAuthUnavailable(Exception):
    """Firebase cannot verify tokens right now (no credentials, Google unreachable)."""


class InvalidFirebaseToken(Exception):
    """The token is malformed, expired, revoked, for another project, or its user is disabled."""


def _ensure_firebase_app():
    # Imported here, not at module level: fcm_service imports
    # notifications.models, which must not load while Django is still
    # populating the app registry.
    from notifications.fcm_service import _init_firebase_app
    import firebase_admin

    if _init_firebase_app():
        return
    # Two requests starting the app at the same moment: the loser's
    # initialize_app() raises "already exists" and reports False, although
    # the app is there.
    if firebase_admin._apps:
        return
    raise FirebaseAuthUnavailable('Firebase Admin is not configured.')


def verify_firebase_id_token(id_token):
    """
    Returns the decoded claims of a valid Firebase ID token for this project.

    Raises InvalidFirebaseToken for anything the client got wrong and
    FirebaseAuthUnavailable for anything the server got wrong, so callers can
    answer 401 and 503 respectively.
    """
    if not id_token or not isinstance(id_token, str):
        raise InvalidFirebaseToken('No token.')

    _ensure_firebase_app()

    from firebase_admin import auth, exceptions as firebase_exceptions

    try:
        return auth.verify_id_token(
            id_token,
            check_revoked=True,
            clock_skew_seconds=CLOCK_SKEW_SECONDS,
        )
    except (auth.InvalidIdTokenError, auth.UserDisabledError, ValueError) as e:
        # Expired and revoked tokens are InvalidIdTokenError subclasses.
        # Log the type only: messages can quote token contents.
        logger.info('Rejected Firebase ID token: %s', type(e).__name__)
        raise InvalidFirebaseToken(type(e).__name__) from e
    except (auth.CertificateFetchError, firebase_exceptions.FirebaseError) as e:
        logger.error('Firebase token verification unavailable: %s', type(e).__name__)
        raise FirebaseAuthUnavailable(type(e).__name__) from e
