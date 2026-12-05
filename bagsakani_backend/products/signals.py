"""
Deletes the Supabase (or local) file behind a photo once its row is gone.

Django never does this on its own — removing a model instance leaves the
underlying storage object orphaned unless something explicitly deletes it.

Also keeps a seller's selected produce type listed as a Category.
"""
from django.db.models.signals import post_delete, post_save
from django.dispatch import receiver

from sellers.models import SellerProfile

from .categories import ensure_category
from .models import Product, ProductImage


@receiver(post_delete, sender=ProductImage)
def delete_product_image_file(sender, instance, **kwargs):
    if instance.image:
        instance.image.delete(save=False)


@receiver(post_delete, sender=Product)
def delete_product_legacy_image_file(sender, instance, **kwargs):
    if instance.image:
        instance.image.delete(save=False)


@receiver(post_save, sender=SellerProfile)
def ensure_seller_produce_category(sender, instance, **kwargs):
    if kwargs.get('raw'):
        return
    ensure_category(instance.produce_type)
