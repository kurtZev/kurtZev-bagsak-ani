"""
Generate every Statement of Account that is due.

    python manage.py generate_weekly_statements              # all ended weeks still missing statements
    python manage.py generate_weekly_statements --week 2026-11-23 [--seller 12]

Safe to run any number of times: an existing statement is never touched and
a sale is never counted twice. Schedule it for Monday 00:05 Asia/Manila
(Sunday 16:05 UTC) where a cron service is available. Without one, the
statement screens run the same catch-up themselves (at most every 15
minutes), so statements still appear on Monday.
"""
from django.core.management.base import BaseCommand, CommandError

from statements import services
from statements.models import StatementGenerationRun


class Command(BaseCommand):
    help = 'Generate and finalize weekly seller Statements of Account (idempotent).'

    def add_arguments(self, parser):
        parser.add_argument('--week', help='Any date in the week to generate (YYYY-MM-DD).')
        parser.add_argument('--seller', type=int, help='Only this seller profile ID.')

    def handle(self, *args, week=None, seller=None, **options):
        from sellers.models import SellerProfile

        trigger = StatementGenerationRun.Trigger.COMMAND
        if week:
            try:
                monday = services.parse_week(week)
                seller_obj = SellerProfile.objects.get(pk=seller) if seller else None
                runs = [services.generate_for_week(monday, trigger=trigger, seller=seller_obj)]
            except (services.StatementError, SellerProfile.DoesNotExist) as exc:
                raise CommandError(str(exc))
        else:
            runs = services.catch_up(trigger=trigger, force=True)
        if not runs:
            self.stdout.write('No statements due.')
        failed = False
        for run in runs:
            failed = failed or run.status in (run.Status.FAILED, run.Status.PARTIAL)
            self.stdout.write(f'Week of {run.period_start}: {run.get_status_display()} - '
                              f'{run.created_count} created, {run.skipped_count} skipped, {run.failed_count} failed')
            if run.error:
                self.stderr.write(run.error)
        if failed:
            raise CommandError('Some statements failed. Retry with --week once the cause is fixed.')
