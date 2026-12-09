"""
Simple abuse signals for staff. They never block anyone by themselves; staff
look at the list (Django admin → Abuse signals) and decide.
"""
import hashlib
import logging
from datetime import timedelta
from decimal import Decimal

from django.db import IntegrityError, transaction
from django.utils import timezone

from .models import AbuseSignal, DeviceSighting, MarketSettings

logger = logging.getLogger(__name__)


def signal(kind, user, key, detail=None):
    try:
        with transaction.atomic():
            return AbuseSignal.objects.create(kind=kind, user=user, key=key[:120], detail=detail or {})
    except IntegrityError:
        return None


def device_hash(device_id):
    return hashlib.sha256(f'bagsakani-device:{device_id}'.encode()).hexdigest()


def record_device(user, device_id):
    """Remembers that this account used this phone; flags a phone used by many accounts."""
    device_id = (device_id or '').strip()[:200]
    if not device_id or user is None or not getattr(user, 'is_authenticated', False):
        return
    h = device_hash(device_id)
    sighting, created = DeviceSighting.objects.get_or_create(device_hash=h, user=user)
    if not created:
        DeviceSighting.objects.filter(pk=sighting.pk).update(last_seen=timezone.now())
        return
    cfg = MarketSettings.get()
    users = list(DeviceSighting.objects.filter(device_hash=h).values_list('user_id', flat=True))
    if len(users) >= cfg.abuse_accounts_per_device:
        signal('SHARED_DEVICE', user, f'device:{h[:16]}:{len(users)}',
               {'device': h[:16], 'accounts': len(users), 'user_ids': users})


class DeviceIdMiddleware:
    """Reads the optional X-Device-Id header after the API has signed the user in."""

    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        response = self.get_response(request)
        device_id = request.headers.get('X-Device-Id')
        if device_id and request.path.startswith('/api/'):
            try:
                record_device(getattr(request, 'user', None), device_id)
            except Exception:  # never affects the response
                logger.exception('device sighting failed')
        return response


def check_far_first_order(order):
    """First order of a buyer, delivered far from where they usually are."""
    from orders.models import Order

    from .models import BuyerProfile

    if order.delivery_latitude is None or Order.objects.filter(user=order.user).exclude(pk=order.pk).exists():
        return None
    profile = BuyerProfile.objects.filter(user=order.user).first()
    home = None
    if profile and profile.latitude is not None:
        home = (profile.latitude, profile.longitude)
    else:
        from accounts.models import BuyerLocation

        loc = BuyerLocation.objects.filter(user=order.user).first()
        if loc is not None:
            home = (loc.latitude, loc.longitude)
    if home is None:
        return None
    from config.geo import straight_line_distance_km

    km = straight_line_distance_km(home[0], home[1], order.delivery_latitude, order.delivery_longitude)
    if km is None or Decimal(str(km)) <= MarketSettings.get().abuse_far_first_order_km:
        return None
    return signal('FAR_FIRST_ORDER', order.user, f'far:{order.pk}',
                  {'order_id': order.pk, 'km': round(float(km), 1)})


def check_many_cancels(user, now=None):
    from orders.models import Order

    now = now or timezone.now()
    n = Order.objects.filter(user=user, status=Order.Status.CANCELLED, updated_at__gte=now - timedelta(days=1)).count()
    if n >= MarketSettings.get().abuse_cancels_per_day:
        return signal('MANY_CANCELS', user, f'cancels:{user.pk}:{timezone.localdate(now)}', {'cancelled_today': n})
    return None
