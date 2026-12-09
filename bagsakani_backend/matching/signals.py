from django.db import transaction
from django.db.models.signals import post_save
from django.dispatch import receiver

from products.models import Product

from .models import Need


@receiver(post_save, sender=Need, dispatch_uid='matching_run_new_need')
def run_new_need(sender, instance, created, **kwargs):
    if created and instance.is_live:
        from .services.matcher import run_for_need

        transaction.on_commit(lambda: run_for_need(instance))


@receiver(post_save, sender=Product, dispatch_uid='matching_run_on_new_supply')
def run_on_new_supply(sender, instance, created, update_fields=None, **kwargs):
    # A new listing, or a seller's full edit (more stock, new harvest). Stock
    # going down at checkout saves with update_fields and is not new supply.
    if instance.commodity_id is None or not instance.is_available:
        return
    if not created and update_fields is not None:
        return
    from .services.matcher import run_for_commodity

    commodity_id = instance.commodity_id
    transaction.on_commit(lambda: run_for_commodity(commodity_id))
