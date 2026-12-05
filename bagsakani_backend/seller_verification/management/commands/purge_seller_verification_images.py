from django.core.management.base import BaseCommand

from seller_verification.services.workflow import purge_stale_images


class Command(BaseCommand):
    help = (
        'Deletes temporary seller-verification ID photos older than '
        'SELLER_VERIFICATION_TEMP_IMAGE_HOURS (sellers who stopped before the selfie).'
    )

    def handle(self, *args, **options):
        count = purge_stale_images()
        self.stdout.write(self.style.SUCCESS(f'Deleted {count} expired temporary ID photo(s).'))
