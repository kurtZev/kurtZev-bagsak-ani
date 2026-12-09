from django.db.models.signals import post_save
from django.dispatch import receiver

from orders.models import Order


@receiver(post_save, sender=Order, dispatch_uid='market_cash_commission_on_complete')
def cash_commission_on_complete(sender, instance, **kwargs):
    if instance.status == Order.Status.COMPLETED:
        from .commission import record_cash_commission

        record_cash_commission(instance)


@receiver(post_save, sender=Order, dispatch_uid='market_women_wowfund_share')
def women_wowfund_share(sender, instance, **kwargs):
    """SmartPath Women members: 2% of a finished purchase goes to her group's
    WoWFund (reported to Women); a cancelled order is voided, and its group
    delivery is called off."""
    from django.db import transaction

    from . import women_link

    if instance.status == Order.Status.COMPLETED:
        if women_link.queue_purchase(instance) is not None:
            transaction.on_commit(lambda: _flush_quietly(women_link))
    elif instance.status == Order.Status.CANCELLED:
        women_link.queue_void(instance)
        if instance.women_status in ('waiting_goods', 'ready'):
            def cancel():
                try:
                    women_link.cancel_group_order(instance, 'Order cancelled in BagsakAni')
                except (women_link.WomenUnavailable, women_link.WomenRefused):
                    pass  # women_sync tries again from the order list
            transaction.on_commit(cancel)
        transaction.on_commit(lambda: _flush_quietly(women_link))


def _flush_quietly(women_link):
    try:
        women_link.flush_purchases(limit=20)
    except Exception:  # pragma: no cover - the women_sync command retries
        pass


@receiver(post_save, sender='market.ReliabilityEvent', dispatch_uid='market_seller_pause_check')
def reliability_event_added(sender, instance, created, **kwargs):
    if created:
        from .sellers import FAILURE_KINDS, check_pause

        if instance.kind in FAILURE_KINDS:
            check_pause(instance.seller)
