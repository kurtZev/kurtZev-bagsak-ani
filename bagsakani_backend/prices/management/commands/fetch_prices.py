"""
Daily DA / PSA price fetch. Run once a day at about 10:00 Asia/Manila
(DA posts the day's index in the morning). See prices/README.md.

    python manage.py fetch_prices                     # all sources
    python manage.py fetch_prices --source da_r6
    python manage.py fetch_prices --source da_national --pdf report.pdf   # backfill a saved PDF
    python manage.py fetch_prices --relink            # after editing price_aliases
"""
from pathlib import Path

from django.core.management.base import BaseCommand, CommandError
from django.utils import timezone

from prices.fetchers.parsers import parse_da_national, parse_da_r6
from prices.fetchers.remote import FETCHERS, FetchError, pdf_text
from prices.models import FetchRun
from prices.services import relink_observations, store_rows

PDF_PARSERS = {'da_national': parse_da_national, 'da_r6': parse_da_r6}


class Command(BaseCommand):
    help = 'Fetch today\'s DA (Western Visayas + national) and PSA farmgate prices.'

    def add_arguments(self, parser):
        parser.add_argument('--source', action='append', choices=sorted(FETCHERS), help='Repeatable. Default: all.')
        parser.add_argument('--pdf', help='Parse this saved PDF instead of downloading (needs one --source).')
        parser.add_argument('--relink', action='store_true', help='Re-match stored rows to commodities and stop.')

    def handle(self, *args, **options):
        if options['relink']:
            self.stdout.write(f'Relinked {relink_observations()} row(s).')
            return
        sources = options['source'] or ['da_r6', 'da_national', 'psa']
        if options['pdf']:
            if len(sources) != 1 or sources[0] not in PDF_PARSERS:
                raise CommandError('--pdf needs exactly one --source: da_national or da_r6.')
            return self._from_pdf(sources[0], Path(options['pdf']))
        failures = 0
        for key in sources:
            failures += not self._run(key)
        if failures == len(sources):
            raise CommandError('Every price source failed; see FetchRun in the admin.')

    def _run(self, key):
        source, fetch = FETCHERS[key]
        run = FetchRun.objects.create(source=source)
        try:
            result = fetch()
            report_date, rows, url = result[:3]
            notes = result[3] if len(result) > 3 else []
            if not rows:
                raise FetchError('The report had no price lines.')
            stored, matched = store_rows(source, report_date, rows, url)
        except Exception as exc:  # noqa: BLE001 - every failure is logged, never swallowed silently
            run.message = f'{type(exc).__name__}: {exc}'[:4000]
            run.finished_at = timezone.now()
            run.save()
            self.stderr.write(f'{key}: FAILED {run.message}')
            return False
        run.ok, run.report_date, run.source_url = True, report_date, url[:500]
        run.rows, run.matched = stored, matched
        run.message = '; '.join(notes)[:4000]
        run.finished_at = timezone.now()
        run.save()
        self.stdout.write(f'{key}: {report_date} {stored} rows, {matched} matched to the catalogue')
        return True

    def _from_pdf(self, key, path):
        source, _ = FETCHERS[key]
        report_date, rows = PDF_PARSERS[key](pdf_text(path.read_bytes()))
        if report_date is None or not rows:
            raise CommandError('Could not read a report date and price lines from that PDF.')
        stored, matched = store_rows(source, report_date, rows, '')
        FetchRun.objects.create(source=source, ok=True, report_date=report_date, rows=stored, matched=matched,
                                message=f'from file {path.name}', finished_at=timezone.now())
        self.stdout.write(f'{key}: {report_date} {stored} rows, {matched} matched (from {path.name})')
