from django.core.management.base import BaseCommand

from reservations.services import release_expired_holds


class Command(BaseCommand):
    help = 'Give back stock from reservations whose time ran out (counts as a no-show). Run every 5 minutes.'

    def handle(self, *args, **options):
        n = release_expired_holds()
        self.stdout.write(self.style.SUCCESS(f'release_expired_holds: {n} released'))
