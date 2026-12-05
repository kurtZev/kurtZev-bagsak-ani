"""
Stores every seller category choice — plus each seller's selected produce
type — as a Category row, so the Categories page lists all of them even
before any product uses them.

Safe to re-run: existing categories (matched case-insensitively) are left
untouched, so no duplicates are created. Runs on every Render build.
"""
from django.core.management.base import BaseCommand

from products.categories import SELLER_CATEGORY_CHOICES, ensure_category
from products.models import Category
from sellers.models import SellerProfile


class Command(BaseCommand):
    help = 'Creates any missing seller category choices in the Category table.'

    def handle(self, *args, **options):
        names = list(SELLER_CATEGORY_CHOICES)
        names += SellerProfile.objects.exclude(produce_type='').values_list('produce_type', flat=True).distinct()

        before = Category.objects.count()
        for name in names:
            ensure_category(name)
        created = Category.objects.count() - before

        self.stdout.write(self.style.SUCCESS(
            f'Categories ready: {Category.objects.count()} total ({created} created).'
        ))
