import json
import logging
import os
from pathlib import Path
from django.conf import settings
from .models import DeviceToken

logger = logging.getLogger(__name__)

_firebase_app_initialized = False


def _init_firebase_app():
    global _firebase_app_initialized
    if _firebase_app_initialized:
        return True

    try:
        import firebase_admin
        from firebase_admin import credentials

        if firebase_admin._apps:
            _firebase_app_initialized = True
            return True

        cred_path = getattr(settings, 'FIREBASE_CREDENTIALS_PATH', None) or os.getenv('FIREBASE_CREDENTIALS_PATH')
        cred_json = getattr(settings, 'FIREBASE_SERVICE_ACCOUNT_JSON', None) or os.getenv('FIREBASE_SERVICE_ACCOUNT_JSON')

        cred = None
        if cred_path and not os.path.exists(cred_path):
            # Otherwise this falls through to mock mode and Firebase logins
            # fail with 503 without any hint why.
            logger.warning(f'FIREBASE_CREDENTIALS_PATH is set but no file exists at {cred_path}.')
        if cred_path and os.path.exists(cred_path):
            cred = credentials.Certificate(cred_path)
            logger.info(f'Firebase initialized using certificate file: {cred_path}')
        elif cred_json:
            try:
                cert_dict = json.loads(cred_json)
                cred = credentials.Certificate(cert_dict)
                logger.info('Firebase initialized using FIREBASE_SERVICE_ACCOUNT_JSON env variable.')
            except Exception as e:
                # Type only: the message could quote parts of the credentials.
                logger.error(f'Failed to parse FIREBASE_SERVICE_ACCOUNT_JSON: {type(e).__name__}')
        else:
            default_path = Path(settings.BASE_DIR) / 'firebase-credentials.json'
            if default_path.exists():
                cred = credentials.Certificate(str(default_path))
                logger.info(f'Firebase initialized using default path: {default_path}')

        if cred:
            firebase_admin.initialize_app(cred)
            _firebase_app_initialized = True
            return True
        else:
            logger.info('No Firebase credentials found. FCM will operate in Mock / Sandbox Mode.')
            return False

    except Exception as e:
        logger.error(f'Error initializing Firebase Admin SDK: {type(e).__name__}')
        return False


def send_push_multicast(tokens, title, body, data=None, notification_type=None):
    """
    Sends push notification to a list of client device FCM tokens.
    Automatically deactivates invalid/unregistered tokens reported by FCM.
    """
    if not tokens:
        return {
            'mode': 'noop',
            'success_count': 0,
            'failure_count': 0,
            'invalid_tokens': [],
        }

    sanitized_data = {}
    if data and isinstance(data, dict):
        for k, v in data.items():
            if v is not None:
                sanitized_data[str(k)] = str(v)
    if notification_type:
        sanitized_data['notification_type'] = str(notification_type)

    is_initialized = _init_firebase_app()

    if not is_initialized:
        logger.info(
            f'[MOCK FCM PUSH] Target tokens ({len(tokens)}): {title} - {body} | Data: {sanitized_data}'
        )
        return {
            'mode': 'mock',
            'success_count': len(tokens),
            'failure_count': 0,
            'invalid_tokens': [],
        }

    try:
        from firebase_admin import messaging

        message = messaging.MulticastMessage(
            tokens=tokens,
            notification=messaging.Notification(
                title=title,
                body=body,
            ),
            data=sanitized_data,
            android=messaging.AndroidConfig(
                priority='high',
                notification=messaging.AndroidNotification(
                    sound='default',
                    channel_id='bagsakani_general',
                ),
            ),
            apns=messaging.APNSConfig(
                payload=messaging.APNSPayload(
                    aps=messaging.Aps(sound='default'),
                ),
            ),
        )

        response = messaging.send_each_for_multicast(message)

        invalid_tokens = []
        for idx, resp in enumerate(response.responses):
            if not resp.success:
                err = resp.exception
                logger.warning(f'FCM delivery failure for token {tokens[idx][:12]}...: {err}')
                if isinstance(err, messaging.UnregisteredError) or (
                    hasattr(err, 'code') and err.code in (
                        'registration-token-not-registered',
                        'invalid-registration-token',
                        'invalid-argument'
                    )
                ):
                    invalid_tokens.append(tokens[idx])

        if invalid_tokens:
            deactivate_tokens(invalid_tokens)

        logger.info(
            f'FCM Multicast complete: {response.success_count} success, '
            f'{response.failure_count} failure, {len(invalid_tokens)} deactivated.'
        )

        return {
            'mode': 'firebase',
            'success_count': response.success_count,
            'failure_count': response.failure_count,
            'invalid_tokens': invalid_tokens,
        }

    except Exception as e:
        logger.error(f'FCM send_each_for_multicast exception: {e}')
        return {
            'mode': 'firebase_error',
            'success_count': 0,
            'failure_count': len(tokens),
            'invalid_tokens': [],
        }


def deactivate_tokens(tokens):
    """
    Deactivates obsolete or unregistered device tokens in the database.
    """
    if not tokens:
        return 0
    updated = DeviceToken.objects.filter(token__in=tokens).update(is_active=False)
    return updated