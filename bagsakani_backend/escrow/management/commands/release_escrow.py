from django.core.management.base import BaseCommand

from escrow.services import release_due


class Command(BaseCommand):
    help = 'Completes delivered orders whose complaint time passed and pays the farmer (to their ledger).'

    def handle(self, *args, **options):
        self.stdout.write(f'released {release_due()}')
