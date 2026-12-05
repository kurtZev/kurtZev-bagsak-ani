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


class FirebaseEmailExists(Exception):
    """Firebase already has an account with this email."""


def create_firebase_user(email, password, display_name, email_verified=False):
    """
    Creates the Firebase email/password account and returns its UID.
    ``email_verified`` only when Django has already proven ownership.

    The password goes straight to Firebase; it is never stored or logged here.
    """
    _ensure_firebase_app()

    from firebase_admin import auth, exceptions as firebase_exceptions

    try:
        return auth.create_user(
            email=email,
            password=password,
            display_name=display_name,
            email_verified=email_verified,
        ).uid
    except auth.EmailAlreadyExistsError as e:
        raise FirebaseEmailExists() from e
    except (ValueError, firebase_exceptions.FirebaseError) as e:
        # ValueError: the SDK rejected an argument (Django validated them first).
        logger.error('Firebase account creation failed: %s', type(e).__name__)
        raise FirebaseAuthUnavailable(type(e).__name__) from e


def adopt_firebase_user(email, password, display_name, email_verified=True):
    """
    For sign-up: takes over a Firebase account with this email that no
    Django user uses (left by an earlier, unfinished sign-up), setting the
    new password. Returns its UID. The caller must have checked that no
    Django user is linked to it. ``email_verified`` is always set: without a
    code proof the new owner must open a fresh verification link, even if
    the old account had been verified.
    """
    _ensure_firebase_app()

    from firebase_admin import auth, exceptions as firebase_exceptions

    try:
        uid = auth.get_user_by_email(email).uid
        auth.update_user(uid, password=password, display_name=display_name, email_verified=email_verified)
        return uid
    except auth.UserNotFoundError as e:
        raise FirebaseEmailExists() from e
    except (ValueError, firebase_exceptions.FirebaseError) as e:
        logger.error('Firebase account update failed: %s', type(e).__name__)
        raise FirebaseAuthUnavailable(type(e).__name__) from e


def mark_firebase_email_verified(uid, email):
    """
    Keeps Firebase in step after Django verified ``email`` by code. Only
    when the Firebase account still has that address. Best effort: Django's
    Django's is_verified is the record. Returns True on success.
    """
    try:
        _ensure_firebase_app()
        from firebase_admin import auth
        record = auth.get_user(uid)
        if (record.email or '').strip().lower() != email.strip().lower():
            return False
        if not record.email_verified:
            auth.update_user(uid, email_verified=True)
        return True
    except Exception as e:  # noqa: BLE001 -- never fails the verification
        logger.warning('Could not mark the Firebase email verified: %s', type(e).__name__)
        return False


def reset_firebase_password(uid, password):
    """
    Forgot password for a linked account: sets the new Firebase password and
    revokes the account's Firebase sessions, so old ID tokens stop working
    (the /api/auth/firebase/ exchange checks revocation). Raises
    FirebaseAuthUnavailable when Firebase could not be updated.

    The password goes straight to Firebase; it is never stored or logged here.
    """
    _ensure_firebase_app()

    from firebase_admin import auth, exceptions as firebase_exceptions

    try:
        auth.update_user(uid, password=password)
    except (ValueError, firebase_exceptions.FirebaseError) as e:
        # Includes UserNotFoundError: a linked account missing from Firebase
        # is a server-side problem, not something the user can fix.
        logger.error('Firebase password reset failed: %s', type(e).__name__)
        raise FirebaseAuthUnavailable(type(e).__name__) from e
    try:
        auth.revoke_refresh_tokens(uid)
    except (ValueError, firebase_exceptions.FirebaseError) as e:
        # The password is already changed; Django's own sessions are revoked
        # by the caller either way.
        logger.warning('Could not revoke Firebase sessions after a reset: %s', type(e).__name__)


def sync_unlinked_firebase_password(email, password, linked_uids):
    """
    Forgot password for an account not linked to Firebase yet: a Firebase
    account with the same email (left by an earlier, unfinished link) gets
    the new password too, so the next login signs in there and links. Its
    email is marked verified -- the reset code just proved the inbox. Skipped
    when that Firebase account belongs to another Django user
    (``linked_uids(uid)`` is true). Best effort; never raises.
    """
    try:
        _ensure_firebase_app()
        from firebase_admin import auth
        record = auth.get_user_by_email(email)
        if linked_uids(record.uid):
            return False
        auth.update_user(record.uid, password=password, email_verified=True)
        auth.revoke_refresh_tokens(record.uid)
        return True
    except Exception as e:  # noqa: BLE001 -- the Django password is what counts here
        if type(e).__name__ != 'UserNotFoundError':
            logger.warning('Could not update the unlinked Firebase account: %s', type(e).__name__)
        return False


def delete_firebase_user(uid):
    """Best-effort removal of a Firebase account (a failed sign-up or a deleted account); never raises."""
    try:
        _ensure_firebase_app()
        from firebase_admin import auth
        auth.delete_user(uid)
    except Exception as e:  # noqa: BLE001 -- cleanup must not mask the original error
        logger.error('Could not remove Firebase account: %s', type(e).__name__)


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
