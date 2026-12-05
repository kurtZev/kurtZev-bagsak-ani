from datetime import timedelta

from django.conf import settings
from django.core.management.base import BaseCommand
from django.utils import timezone

from assistant.models import AIConversation


class Command(BaseCommand):
    help = 'Delete AI conversations not updated for AI_CONVERSATION_RETENTION_DAYS. Run daily (e.g. a Render cron job).'

    def add_arguments(self, parser):
        parser.add_argument('--days', type=int, default=None, help='Override the retention period.')
        parser.add_argument('--dry-run', action='store_true')

    def handle(self, *args, **options):
        days = options['days'] if options['days'] is not None else int(settings.AI_CONVERSATION_RETENTION_DAYS)
        cutoff = timezone.now() - timedelta(days=max(1, days))
        stale = AIConversation.objects.filter(updated_at__lt=cutoff)
        count = stale.count()
        if not options['dry_run']:
            stale.delete()
        self.stdout.write(f'{"Would delete" if options["dry_run"] else "Deleted"} {count} conversation(s) '
                          f'older than {days} days.')
