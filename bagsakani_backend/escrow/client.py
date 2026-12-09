"""
PayMongo, server to server (https://developers.paymongo.com).

Env: PAYMONGO_SECRET_KEY (sk_test_… / sk_live_…), PAYMONGO_WEBHOOK_SECRET
(whsk_…). With no secret key online payment is "not available yet" and the
app offers only the offline methods the buyer's trust level allows.

Only three calls are used:
    POST /v1/checkout_sessions        a hosted page: QR Ph, GCash, Maya
    GET  /v1/checkout_sessions/{id}   re-check a payment (never trust the phone)
    POST /v1/refunds                  give money back
"""
import base64
import hashlib
import hmac
import logging
import time

import requests
from django.conf import settings

logger = logging.getLogger(__name__)
API = 'https://api.paymongo.com/v1'
TIMEOUT = 20
METHODS = ['qrph', 'gcash', 'paymaya']
# PayMongo retries a webhook for a while; a signature older than this is refused.
SIGNATURE_TOLERANCE_SECONDS = 60 * 60


class PaymentUnavailable(Exception):
    message = 'Online payment is not available yet.'


class PaymentError(Exception):
    def __init__(self, status, message):
        super().__init__(message)
        self.status = status
        self.message = message


def secret_key():
    return getattr(settings, 'PAYMONGO_SECRET_KEY', '') or ''


def is_configured():
    return bool(secret_key())


def _call(method, path, body=None):
    key = secret_key()
    if not key:
        raise PaymentUnavailable()
    auth = base64.b64encode(f'{key}:'.encode()).decode()
    try:
        r = requests.request(method, f'{API}/{path.lstrip("/")}', json=body, timeout=TIMEOUT,
                             headers={'Authorization': f'Basic {auth}', 'Content-Type': 'application/json',
                                      'Accept': 'application/json'})
    except requests.RequestException as e:
        logger.warning('paymongo %s %s failed: %s', method, path, e)
        raise PaymentError(503, 'The payment service could not be reached. Try again.') from e
    try:
        data = r.json()
    except ValueError:
        data = {}
    if r.status_code >= 400:
        errors = (data or {}).get('errors') or []
        detail = errors[0].get('detail') if errors and isinstance(errors[0], dict) else ''
        logger.warning('paymongo %s %s -> %s %s', method, path, r.status_code, detail)
        raise PaymentError(r.status_code, detail or f'Payment service error {r.status_code}')
    return data


def centavos(amount):
    return int((amount * 100).to_integral_value())


def create_checkout(*, amount, name, description, reference, success_url, cancel_url, metadata):
    """Returns {'id', 'checkout_url'}."""
    body = {'data': {'attributes': {
        'line_items': [{'amount': centavos(amount), 'currency': 'PHP', 'name': name[:255], 'quantity': 1}],
        'payment_method_types': METHODS,
        'reference_number': reference,
        'description': description[:255],
        'send_email_receipt': False,
        'show_description': True,
        'show_line_items': True,
        'success_url': success_url,
        'cancel_url': cancel_url,
        'metadata': {k: str(v) for k, v in metadata.items()},
    }}}
    data = _call('POST', 'checkout_sessions', body)['data']
    return {'id': data['id'], 'checkout_url': data['attributes']['checkout_url']}


def get_checkout(checkout_id):
    return _call('GET', f'checkout_sessions/{checkout_id}')['data']


def paid_payment(session):
    """The paid payment inside a checkout session resource, or None."""
    attrs = (session or {}).get('attributes') or {}
    for p in attrs.get('payments') or []:
        if ((p.get('attributes') or {}).get('status')) == 'paid':
            return p
    return None


def refund(*, payment_id, amount, reason='requested_by_customer', notes=''):
    """Returns the refund resource ({'id', 'attributes': {'status'}})."""
    body = {'data': {'attributes': {
        'amount': centavos(amount), 'payment_id': payment_id,
        'reason': reason, 'notes': notes[:255],
    }}}
    return _call('POST', 'refunds', body)['data']


def verify_signature(raw_body, header, secret=None, now=None):
    """
    Paymongo-Signature: t=<unix>,te=<test sig>,li=<live sig>
    sig = HMAC-SHA256(webhook secret, f"{t}.{raw body}"). The live mode
    signature is checked when the key is live, the test one otherwise.
    """
    secret = secret if secret is not None else (getattr(settings, 'PAYMONGO_WEBHOOK_SECRET', '') or '')
    if not secret or not header:
        return False
    parts = {}
    for chunk in header.split(','):
        if '=' in chunk:
            k, v = chunk.split('=', 1)
            parts[k.strip()] = v.strip()
    t = parts.get('t', '')
    if not t.isdigit():
        return False
    if abs((now or time.time()) - int(t)) > SIGNATURE_TOLERANCE_SECONDS:
        return False
    body = raw_body.decode('utf-8') if isinstance(raw_body, bytes) else raw_body
    expected = hmac.new(secret.encode(), f'{t}.{body}'.encode(), hashlib.sha256).hexdigest()
    given = parts.get('li') if secret_key().startswith('sk_live') else parts.get('te')
    return bool(given) and hmac.compare_digest(expected, given)
