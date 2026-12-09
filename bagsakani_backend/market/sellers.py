"""
Farmer protection works both ways: repeated failures (upheld complaints,
failed pre-orders, orders the farmer cancelled) pause the farmer's listings
for staff review once MarketSettings.seller_pause_failures is reached within
seller_pause_days. Staff lift the pause in admin.
"""
from datetime import timedelta

from django.utils import timezone

from .models import MarketSettings, ReliabilityEvent, SellerPause

FAILURE_KINDS = (ReliabilityEvent.Kind.COMPLAINT_UPHELD, ReliabilityEvent.Kind.PREORDER_FAILED,
                 ReliabilityEvent.Kind.ORDER_CANCELLED)


def failures(seller, now=None):
    now = now or timezone.now()
    cfg = MarketSettings.get()
    since = now - timedelta(days=cfg.seller_pause_days)
    return ReliabilityEvent.objects.filter(seller=seller, kind__in=FAILURE_KINDS, created_at__gte=since).count()


def is_paused(seller):
    return seller is not None and SellerPause.objects.filter(seller=seller, active=True).exists()


def check_pause(seller, now=None):
    """Pauses the farmer when they reach the limit. Returns the SellerPause or None."""
    cfg = MarketSettings.get()
    n = failures(seller, now)
    if n < cfg.seller_pause_failures:
        return None
    pause, created = SellerPause.objects.get_or_create(
        seller=seller, defaults={'reason': f'{n} problems in {cfg.seller_pause_days} days'})
    if not created and not pause.active:
        # Already reviewed: pause again only for failures after the review.
        later = ReliabilityEvent.objects.filter(
            seller=seller, kind__in=FAILURE_KINDS, created_at__gt=pause.reviewed_at or pause.created_at).count()
        if later < cfg.seller_pause_failures:
            return None
        pause.active = True
        pause.reason = f'{later} problems since the last review'
        pause.save(update_fields=['active', 'reason'])
    if created or pause.active:
        try:
            from notifications.services import NotificationService

            NotificationService.send_notification(
                recipient=seller.user, title='Your products are paused',
                message='Some orders had problems. BagsakAni will review your store and call you.',
                event_id=f'seller-pause-{pause.pk}-{pause.reason}'[:100])
        except Exception:  # never blocks
            pass
    return pause


def lift_pause(pause, staff_user, note=''):
    pause.active = False
    pause.reviewed_by = staff_user
    pause.reviewed_at = timezone.now()
    pause.review_note = (note or '')[:255]
    pause.save(update_fields=['active', 'reviewed_by', 'reviewed_at', 'review_note'])
    return pause
