from django.db.models.signals import post_save
from django.dispatch import receiver

from orders.models import Order


@receiver(post_save, sender=Order, dispatch_uid='escrow_order_status')
def order_status_changed(sender, instance, **kwargs):
    from .models import OrderEscrow
    from .services import goods_arrived, release_order

    if instance.status == Order.Status.COMPLETED:
        release_order(instance, reason='order completed')
    elif instance.status == Order.Status.TO_RECEIVE:
        # Pickup / meet-up / farmer's own delivery: handed over now. A booked
        # delivery starts the clock when the rider marks it delivered.
        if instance.delivery_bookings.exists():
            return
        if OrderEscrow.objects.filter(order_id=instance.pk, release_after__isnull=True,
                                      state=OrderEscrow.State.PAID_HELD).exists():
            goods_arrived(instance)
