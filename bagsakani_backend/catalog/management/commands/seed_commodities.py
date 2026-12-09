from django.core.management.base import BaseCommand

from catalog.services import seed_commodities, tag_legacy_products


class Command(BaseCommand):
    help = 'Create/update the standard commodity catalogue (idempotent). --tag-products also tags old listings.'

    def add_arguments(self, parser):
        parser.add_argument('--tag-products', action='store_true', help='Tag untagged listings whose name is obvious.')
        parser.add_argument('--dry-run', action='store_true', help='With --tag-products: only print what would be tagged.')

    def handle(self, *args, **options):
        created, updated = seed_commodities()
        self.stdout.write(f'Commodities: {created} created, {updated} updated.')
        if options['tag_products']:
            tagged = tag_legacy_products(dry_run=options['dry_run'])
            verb = 'Would tag' if options['dry_run'] else 'Tagged'
            self.stdout.write(f'{verb} {len(tagged)} listing(s).')
            for pk, code in tagged:
                self.stdout.write(f'  product {pk} -> {code}')
