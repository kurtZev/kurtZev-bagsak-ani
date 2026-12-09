"""
Server-to-server client for BagsakAni Delivery (the partner API of the
copied SmartPath Delivery system; contract in
~/bagsakani-delivery/docs/partner-api.md).

Configured by env: BAGSAKANI_DELIVERY_URL (…/functions/v1/partner),
BAGSAKANI_DELIVERY_KEY, BAGSAKANI_DELIVERY_WEBHOOK_SECRET. When the URL or
key is missing every call raises DeliveryUnavailable and the app says
"Delivery booking is not available yet"; nothing else breaks.
"""
import hashlib
import hmac
import logging
import time

import requests
from django.conf import settings

logger = logging.getLogger(__name__)
TIMEOUT = 15


class DeliveryUnavailable(Exception):
    message = 'Delivery booking is not available yet.'


class DeliveryError(Exception):
    def __init__(self, status, message):
        super().__init__(message)
        self.status = status
        self.message = message


def _cfg():
    return (getattr(settings, 'BAGSAKANI_DELIVERY_URL', '') or '').rstrip('/'), \
        getattr(settings, 'BAGSAKANI_DELIVERY_KEY', '') or ''


def is_configured():
    url, key = _cfg()
    return bool(url and key)


def _call(method, path, body=None):
    url, key = _cfg()
    if not (url and key):
        raise DeliveryUnavailable()
    try:
        r = requests.request(method, f'{url}/{path.lstrip("/")}', json=body, timeout=TIMEOUT,
                             headers={'X-Partner-Key': key, 'Content-Type': 'application/json'})
    except requests.RequestException as e:
        logger.warning('delivery call %s %s failed: %s', method, path, e)
        raise DeliveryError(503, 'Delivery service could not be reached. Try again.') from e
    try:
        data = r.json()
    except ValueError:
        data = {}
    if r.status_code >= 400:
        raise DeliveryError(r.status_code, (data or {}).get('error') or f'Delivery service error {r.status_code}')
    return data


def register_requester(body):
    return _call('POST', 'requesters', body)


def quote(body):
    return _call('POST', 'quote', body)


def book(body):
    return _call('POST', 'deliveries', body)


def cancel(delivery_id, reason):
    return _call('POST', f'deliveries/{int(delivery_id)}/cancel', {'reason': reason})


def get(delivery_id):
    return _call('GET', f'deliveries/{int(delivery_id)}')


def goods_photos(delivery_id):
    """{pickup: {url, at} | None, handover: {url, at} | None, expires_in}: signed links (about 10 min)."""
    return _call('GET', f'deliveries/{int(delivery_id)}/goods-photos')


def verify_signature(header, raw_body, now=None, tolerance=300):
    """X-SmartPath-Signature: t=<unix>,v1=<hex>; v1 = HMAC-SHA256("<t>." + body)."""
    secret = getattr(settings, 'BAGSAKANI_DELIVERY_WEBHOOK_SECRET', '') or ''
    if not secret or not header:
        return False
    parts = dict(p.split('=', 1) for p in header.split(',') if '=' in p)
    try:
        t = int(parts.get('t', ''))
    except ValueError:
        return False
    now = now if now is not None else time.time()
    if abs(now - t) > tolerance:
        return False
    body = raw_body if isinstance(raw_body, bytes) else raw_body.encode()
    expected = hmac.new(secret.encode(), f'{t}.'.encode() + body, hashlib.sha256).hexdigest()
    return hmac.compare_digest(expected, parts.get('v1', ''))
