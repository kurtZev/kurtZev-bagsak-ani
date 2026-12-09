from django.core.management.base import BaseCommand

from escrow.services import expire_unpaid_orders


class Command(BaseCommand):
    help = 'Cancels online orders not paid in time (after asking PayMongo) and returns the stock.'

    def handle(self, *args, **options):
        self.stdout.write(f'expired {expire_unpaid_orders()}')
