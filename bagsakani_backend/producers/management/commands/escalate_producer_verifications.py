"""
Run every hour (cron). Moves MAO cases past the SLA (or in towns without an
active MAO) to the BagsakAni admin, ends lapsed provisional clearances, and
sends the 14-days-left reminder.
"""
from django.core.management.base import BaseCommand

from producers import services


class Command(BaseCommand):
    help = 'Escalate overdue producer checks, expire provisional producers, send reminders.'

    def handle(self, *args, **options):
        moved = services.escalate_overdue()
        ended = services.expire_provisionals()
        reminded = services.remind_provisionals()
        self.stdout.write(f'escalated={moved} expired={ended} reminded={reminded}')
