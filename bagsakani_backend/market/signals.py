from django.db.models.signals import post_save
from django.dispatch import receiver

from orders.models import Order


@receiver(post_save, sender=Order, dispatch_uid='market_cash_commission_on_complete')
def cash_commission_on_complete(sender, instance, **kwargs):
    if instance.status == Order.Status.COMPLETED:
        from .commission import record_cash_commission

        record_cash_commission(instance)


@receiver(post_save, sender='market.ReliabilityEvent', dispatch_uid='market_seller_pause_check')
def reliability_event_added(sender, instance, created, **kwargs):
    if created:
        from .sellers import FAILURE_KINDS, check_pause

        if instance.kind in FAILURE_KINDS:
            check_pause(instance.seller)
