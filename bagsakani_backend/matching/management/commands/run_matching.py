from django.core.management.base import BaseCommand

from matching.services.needs import sweep


class Command(BaseCommand):
    help = 'Expire unanswered match offers, offer to the next farmers, and end needs whose deadline passed. Run every 5 minutes.'

    def handle(self, *args, **options):
        stats = sweep()
        self.stdout.write(self.style.SUCCESS(f'run_matching: {stats}'))
