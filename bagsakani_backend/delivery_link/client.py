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


def _cfg(fleet='farmer'):
    if fleet == 'women':
        w_url = (getattr(settings, 'WOMEN_DELIVERY_URL', '') or '').rstrip('/')
        w_key = getattr(settings, 'WOMEN_DELIVERY_KEY', '') or ''
        if w_url and w_key:
            return w_url, w_key
    return (getattr(settings, 'BAGSAKANI_DELIVERY_URL', '') or '').rstrip('/'), \
        getattr(settings, 'BAGSAKANI_DELIVERY_KEY', '') or ''


def is_configured(fleet='farmer'):
    url, key = _cfg(fleet)
    return bool(url and key)


def _call(method, path, body=None, fleet='farmer'):
    url, key = _cfg(fleet)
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


def register_requester(body, fleet='farmer'):
    return _call('POST', 'requesters', body, fleet=fleet)


def quote(body, fleet='farmer'):
    return _call('POST', 'quote', body, fleet=fleet)


def book(body, fleet='farmer'):
    return _call('POST', 'deliveries', body, fleet=fleet)


def cancel(delivery_id, reason, fleet='farmer'):
    return _call('POST', f'deliveries/{int(delivery_id)}/cancel', {'reason': reason}, fleet=fleet)


def confirm(delivery_id, body, fleet='farmer'):
    """Accept a confirm-first job: {requested_by, scheduled_for, deliver_by, rider_id}."""
    return _call('POST', f'deliveries/{int(delivery_id)}/confirm', body, fleet=fleet)


def not_available(delivery_id, requested_by, reason='', fleet='farmer'):
    return _call('POST', f'deliveries/{int(delivery_id)}/not-available',
                 {'requested_by': requested_by, 'reason': reason}, fleet=fleet)


def release(delivery_id, fleet='farmer'):
    """The buyer paid: the job may go to its rider now."""
    return _call('POST', f'deliveries/{int(delivery_id)}/release', {}, fleet=fleet)


def invite_rider(body, fleet='farmer'):
    """POST riders/invite {requested_by, for, name?, phone?} -> {code, expires_at, for, seats, seats_used}."""
    return _call('POST', 'riders/invite', body, fleet=fleet)


def login_link(external_id, apps=None, fleet='farmer'):
    """
    A one-time sign-in link to the Delivery website for this requester (a
    farmer with his own-vehicle seat): {url, expires_at}. One Delivery website
    for every subscriber (owner 2026-12-10); BagsakAni has no accept screen.
    """
    from urllib.parse import quote as _q

    return _call('POST', f'requesters/{_q(str(external_id), safe="")}/login-link',
                 {'apps': apps} if apps else {}, fleet=fleet)


def get(delivery_id, fleet='farmer'):
    return _call('GET', f'deliveries/{int(delivery_id)}', fleet=fleet)


def goods_photos(delivery_id):
    """{pickup: {url, at} | None, handover: {url, at} | None, expires_in}: signed links (about 10 min)."""
    return _call('GET', f'deliveries/{int(delivery_id)}/goods-photos')


def settlement(from_date, to_date):
    """GET settlement?from=YYYY-MM-DD&to=YYYY-MM-DD from BagsakAni Delivery."""
    return _call('GET', f'settlement?from={from_date}&to={to_date}')


def parse_fare_split(data):
    """
    Extracts (quoted_fare, delivery_fare, service_fee) as Decimals (or None)
    from a BagsakAni Delivery quote, booking, or webhook payload.
    Accepts payloads without the split (older jobs): delivery_fare falls back
    to quoted_fare and service_fee to 0.00.
    """
    from decimal import Decimal, InvalidOperation

    def _dec(val):
        if val is None or val == '':
            return None
        try:
            return Decimal(str(val)).quantize(Decimal('0.01'))
        except (InvalidOperation, TypeError, ValueError):
            return None

    data = data or {}
    money = data.get('money') if isinstance(data.get('money'), dict) else {}
    quoted = _dec(data.get('quoted_fare'))
    if quoted is None:
        quoted = _dec(data.get('total_fare'))
    if quoted is None:
        quoted = _dec(money.get('total'))

    delivery_fare = _dec(data.get('delivery_fare'))
    if delivery_fare is None:
        delivery_fare = _dec(money.get('delivery_fare'))

    service_fee = _dec(data.get('service_fee'))
    if service_fee is None:
        service_fee = _dec(money.get('service_fee'))

    if delivery_fare is not None and service_fee is not None:
        if quoted is None:
            quoted = delivery_fare + service_fee
        return quoted, delivery_fare, service_fee

    if quoted is not None:
        if service_fee is not None and delivery_fare is None:
            delivery_fare = max(Decimal('0.00'), quoted - service_fee)
        elif delivery_fare is not None and service_fee is None:
            service_fee = max(Decimal('0.00'), quoted - delivery_fare)
        else:
            # Older job / quote without the split: treat all of quoted_fare as delivery_fare.
            delivery_fare = quoted
            service_fee = Decimal('0.00')
    return quoted, delivery_fare, service_fee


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
