"""
Daily DA / PSA price fetch. Run once a day at about 10:00 Asia/Manila (the
DA offices post the day's index in the morning). See prices/README.md.

    python manage.py fetch_prices                       # every feed
    python manage.py fetch_prices --feed da_r6 --feed psa
    python manage.py fetch_prices --feed da_car --pdf report.pdf   # backfill a saved PDF
    python manage.py fetch_prices --relink              # after editing price_aliases
    python manage.py fetch_prices --list                # the feeds and what each covers

Each feed runs on its own and gets its own FetchRun: one region's site being
down never stops the others. The command fails only when every feed failed.
"""
from pathlib import Path

from django.core.management.base import BaseCommand, CommandError
from django.utils import timezone

from prices.fetchers.parsers import PARSERS
from prices.fetchers.remote import FetchError, feeds, pdf_text
from prices.models import FetchRun, Source
from prices.regions import DA_SOURCES, da_source
from prices.services import relink_observations, store_rows


class Command(BaseCommand):
    help = "Fetch today's DA regional daily price indexes and PSA farmgate prices."

    def add_arguments(self, parser):
        parser.add_argument('--feed', action='append', choices=sorted(feeds()), help='Repeatable. Default: all.')
        parser.add_argument('--pdf', help='Parse this saved PDF instead of downloading (needs one DA --feed).')
        parser.add_argument('--relink', action='store_true', help='Re-match stored rows to commodities and stop.')
        parser.add_argument('--list', action='store_true', help='List the feeds and stop.')

    def handle(self, *args, **options):
        if options['list']:
            for key, entry in DA_SOURCES.items():
                self.stdout.write(f"{key:8} {entry['label']} ({entry['region_code']}, {entry['fetch']})")
            self.stdout.write('psa      PSA OpenSTAT farmgate (national, every region and province)')
            return
        if options['relink']:
            self.stdout.write(f'Relinked {relink_observations()} row(s).')
            return
        keys = options['feed'] or list(feeds())
        if options['pdf']:
            if len(keys) != 1 or keys[0] not in DA_SOURCES:
                raise CommandError('--pdf needs exactly one DA --feed, e.g. --feed da_r6.')
            return self._from_pdf(keys[0], Path(options['pdf']))
        available = feeds()
        failures = sum(not self._run(key, available[key]) for key in keys)
        if failures == len(keys):
            raise CommandError('Every price feed failed; see Fetch runs in the admin.')

    def _run(self, key, fetch):
        run = FetchRun.objects.create(feed=key)
        try:
            result = fetch()
            if not result.rows:
                raise FetchError('The report had no price lines.')
            stored, matched, skipped = store_rows(key, result.source, result.report_date, result.rows,
                                                  result.url, result.region_code)
        except Exception as exc:  # noqa: BLE001 - every failure is logged, never swallowed silently
            run.message = f'{type(exc).__name__}: {exc}'[:4000]
            run.finished_at = timezone.now()
            run.save()
            self.stderr.write(f'{key}: FAILED {run.message}')
            return False
        notes = list(result.notes) + ([f'{skipped} line(s) for places we could not code'] if skipped else [])
        run.ok, run.report_date, run.source_url = True, result.report_date, result.url[:500]
        run.rows, run.matched = stored, matched
        run.message = '; '.join(notes)[:4000]
        run.finished_at = timezone.now()
        run.save()
        self.stdout.write(f'{key}: {result.report_date} {stored} rows, {matched} matched to the catalogue')
        return True

    def _from_pdf(self, key, path):
        entry = da_source(key)
        report_date, rows = PARSERS[entry['parser']](pdf_text(path.read_bytes()), entry['market'])
        if report_date is None or not rows:
            raise CommandError('Could not read a report date and price lines from that PDF.')
        stored, matched, _ = store_rows(key, Source.DA, report_date, rows, '', entry['region_code'])
        FetchRun.objects.create(feed=key, ok=True, report_date=report_date, rows=stored, matched=matched,
                                message=f'from file {path.name}', finished_at=timezone.now())
        self.stdout.write(f'{key}: {report_date} {stored} rows, {matched} matched (from {path.name})')
