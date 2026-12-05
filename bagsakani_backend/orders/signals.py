from django.db.models.signals import post_save
from django.dispatch import receiver

from .models import MeetupLocation, Order

FINAL_STATUSES = (Order.Status.COMPLETED, Order.Status.CANCELLED)


@receiver(post_save, sender=Order, dispatch_uid='orders_stop_meetup_sharing_on_final_status')
def stop_meetup_sharing_when_order_ends(sender, instance, **kwargs):
    """
    A completed or cancelled order ends live location sharing for good,
    whichever path changed the status (buyer, seller, admin).
    """
    if instance.status not in FINAL_STATUSES:
        return
    location = MeetupLocation.objects.filter(order_id=instance.pk).first()
    if location is not None and (location.location_sharing_enabled or location.has_live_location):
        location.stop_sharing()
