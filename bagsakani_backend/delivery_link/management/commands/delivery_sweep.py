from django.core.management.base import BaseCommand

from delivery_link.flow import sweep


class Command(BaseCommand):
    help = 'Confirm-first deliveries: catch up on lost webhooks, retry releases, end day-old undecided ones.'

    def handle(self, *args, **options):
        self.stdout.write(f'swept {sweep()}')
