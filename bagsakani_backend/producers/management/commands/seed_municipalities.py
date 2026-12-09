"""
Kept for older deploy scripts: imports the bundled PSA PSGC fixture (the whole
Philippines) and opens the Iloilo 4th District pilot towns if none is open.
Same as `manage.py import_psgc --open-pilot`.
"""
from django.core.management import call_command
from django.core.management.base import BaseCommand


class Command(BaseCommand):
    help = 'Import the bundled PSGC geography and open the pilot towns (idempotent).'

    def handle(self, *args, **options):
        call_command('import_psgc', open_pilot=True, stdout=self.stdout)
