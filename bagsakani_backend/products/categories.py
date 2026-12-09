"""
Seller category choices and the helper that keeps them in the Category table.

The Categories page lists rows from `Category`, so a category a seller can pick
only shows up for buyers once it exists as a row — whether or not any product
uses it yet.
"""
from django.db import IntegrityError, transaction


# The produce categories offered to sellers (matches the "Primary Type of
# Produce" choices on seller registration). Stored by `manage.py seed_categories`.
SELLER_CATEGORY_CHOICES = [
    'Vegetables',
    'Fruits',
    'Root Crops',
    'Herbs & Spices',
    'Rice & Grains',
    'Corn',
    'Organic Produce',
    'Highland Vegetables',
    'Farm Inputs (Seeds, Feeds & Fertilizer)',
    'Other Farm Produce',
]


def ensure_category(name):
    """
    Returns the Category named `name` (case-insensitive), creating it if it
    doesn't exist yet. Never creates a duplicate that differs only by case.
    Returns None for a blank name.
    """
    from .models import Category

    name = (name or '').strip()
    if not name:
        return None

    existing = Category.objects.filter(name__iexact=name).first()
    if existing is not None:
        return existing

    try:
        with transaction.atomic():
            return Category.objects.create(name=name)
    except IntegrityError:
        # Created concurrently by another request.
        return Category.objects.filter(name__iexact=name).first()
