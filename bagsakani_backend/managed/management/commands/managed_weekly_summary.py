from django.core.management.base import BaseCommand

from managed import services


class Command(BaseCommand):
    help = 'Managed by SmartPath: tells each managed farm what SmartPath did this week (nothing while switched off).'

    def handle(self, *args, **options):
        if not services.enabled():
            self.stdout.write('Managed by SmartPath is off: nothing sent.')
            return
        self.stdout.write(f'Sent {services.weekly_summary()} weekly summaries.')
