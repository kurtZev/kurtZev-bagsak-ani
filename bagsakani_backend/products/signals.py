"""
Deletes the Supabase (or local) file behind a photo once its row is gone.

Django never does this on its own — removing a model instance leaves the
underlying storage object orphaned unless something explicitly deletes it.
"""
from django.db.models.signals import post_delete
from django.dispatch import receiver

from .models import Product, ProductImage


@receiver(post_delete, sender=ProductImage)
def delete_product_image_file(sender, instance, **kwargs):
    if instance.image:
        instance.image.delete(save=False)


@receiver(post_delete, sender=Product)
def delete_product_legacy_image_file(sender, instance, **kwargs):
    if instance.image:
        instance.image.delete(save=False)
