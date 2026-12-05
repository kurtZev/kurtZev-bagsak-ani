"""
Marks every AI freshness verification whose 24-hour window has passed as
EXPIRED.

Optional housekeeping: the API already reports an elapsed verification as
EXPIRED (and never shows the badge) whether or not this has run. Running it on
a schedule simply keeps the stored rows, admin and reports in step.
"""
from django.core.management.base import BaseCommand

from products.models import Product


class Command(BaseCommand):
    help = 'Expire AI freshness verifications whose validity window has passed.'

    def handle(self, *args, **options):
        count = Product.expire_due_ai_verifications()
        self.stdout.write(self.style.SUCCESS(f'Expired {count} freshness verification(s).'))
