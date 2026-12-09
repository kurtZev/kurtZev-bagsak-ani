"""
manage.py import_psgc [FILE] [--release 3Q-2026] [--write-fixture OUT] [--open-pilot]

FILE: the PSA "PSGC Publication Datafile" .xlsx, or a derived .csv.gz.
With no FILE, the bundled fixture (producers/data/psgc_*.csv.gz) is used,
so a fresh deploy needs no network. Idempotent by PSGC code.

To refresh the bundled fixture from a new PSA file:
    manage.py import_psgc PSGC-1Q-2027-Publication-Datafile.xlsx \
        --write-fixture producers/data/psgc_1Q-2027.csv.gz
"""
from django.core.management.base import BaseCommand, CommandError

from producers import psgc
from producers.models import Municipality


class Command(BaseCommand):
    help = 'Import PSA PSGC regions, provinces, cities/municipalities and barangays (idempotent).'

    def add_arguments(self, parser):
        parser.add_argument('file', nargs='?')
        parser.add_argument('--release', default='')
        parser.add_argument('--write-fixture', dest='write_fixture')
        parser.add_argument('--open-pilot', action='store_true',
                            help='Open the Iloilo 4th District pilot towns if no town is open yet.')

    def handle(self, *args, **options):
        path = options['file'] or psgc.bundled_fixture()
        release = options['release'] or psgc.release_from_name(path)
        try:
            rows = psgc.read_rows(path)
        except (OSError, KeyError) as exc:
            raise CommandError(f'Cannot read {path}: {exc}')
        if options['write_fixture']:
            psgc.write_fixture(rows, options['write_fixture'])
            self.stdout.write(f"Fixture written: {options['write_fixture']} ({len(rows)} rows)")
            return
        report = psgc.import_rows(rows, release)
        if options['open_pilot']:
            opened = open_pilot_towns()
            self.stdout.write(f'Pilot towns opened: {opened}')
        self.stdout.write(self.style.SUCCESS(
            f"PSGC {release or '?'}: {report['regions']} regions, {report['provinces']} provinces, "
            f"{report['towns']} cities/municipalities ({report['towns_created']} new, {report['towns_updated']} updated), "
            f"{report['barangays']} barangays ({report['barangays_created']} new, {report['barangays_updated']} updated)."
        ))
        for line in report['matched_by_name']:
            self.stdout.write(f'  matched by name: {line}')
        for line in report['unmatched_existing']:
            self.stdout.write(self.style.WARNING(f'  NOT matched (no PSGC code): {line}'))
        if report['barangays_skipped']:
            self.stdout.write(self.style.WARNING(f"  barangays without a town: {report['barangays_skipped']}"))


def open_pilot_towns():
    """First rollout: the Iloilo 4th District (config.district4_boundaries). Only when nothing is open yet."""
    from config.district4_boundaries import ILOILO_4TH_DISTRICT_NAMES
    if Municipality.objects.filter(is_active=True).exclude(psgc_code='').exists():
        return 0
    keys = {psgc.town_key(n) for n in ILOILO_4TH_DISTRICT_NAMES}
    towns = [
        m for m in Municipality.objects.filter(psgc_province__name='Iloilo')
        if psgc.town_key(m.name) in keys
    ]
    Municipality.objects.filter(pk__in=[m.pk for m in towns]).update(is_active=True)
    return len(towns)
