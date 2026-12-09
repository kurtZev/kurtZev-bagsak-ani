"""Send queued WoWFund reports to SmartPath Women and copy back its delivery progress."""
from django.core.cache import cache
from django.core.management.base import BaseCommand
from django.utils.dateparse import parse_datetime

from market import women_link


class Command(BaseCommand):
    help = 'SmartPath Women link: flush the 2% purchase outbox and pull group-delivery updates.'

    def handle(self, *args, **opts):
        if not women_link.is_configured():
            self.stdout.write('women link not configured; nothing to do')
            return
        sent = women_link.flush_purchases()
        since = parse_datetime(cache.get('women-sync-since') or '') if cache.get('women-sync-since') else None
        try:
            newest = women_link.pull_updates(since)
            if newest:
                cache.set('women-sync-since', newest.isoformat(), None)
        except women_link.WomenUnavailable:
            newest = None
        self.stdout.write(f'reported {sent}; updates to {newest}')
