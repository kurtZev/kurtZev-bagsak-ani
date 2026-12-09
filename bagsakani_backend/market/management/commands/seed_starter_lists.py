"""
Ready-made needs lists per buyer type, so nobody builds one from scratch.
Lines name a commodity by code or English name; a commodity not in the
catalogue yet is skipped and listed. Re-running does not duplicate.
"""
from decimal import Decimal

from django.core.management.base import BaseCommand
from django.db.models import Q

from catalog.models import Commodity
from market.models import StarterItem

W, D = 'WEEKLY', 'DAILY'

LISTS = {
    'HOUSEHOLD': [('rice', 10, 'kg', W), ('tomato', 1, 'kg', W), ('onion', 1, 'kg', W), ('garlic', '0.5', 'kg', W),
                  ('eggplant', 1, 'kg', W), ('kangkong', 2, 'tali', W), ('egg', 1, 'tray', W), ('bangus', 1, 'kg', W)],
    'CARINDERIA': [('rice', 25, 'kg', W), ('tomato', 3, 'kg', D), ('onion', 2, 'kg', D), ('garlic', 1, 'kg', W),
                   ('eggplant', 3, 'kg', D), ('kangkong', 10, 'tali', D), ('bangus', 5, 'kg', D),
                   ('galunggong', 5, 'kg', D), ('egg', 2, 'tray', D), ('squash', 3, 'kg', D)],
    'RESTAURANT': [('rice', 50, 'kg', W), ('tomato', 5, 'kg', D), ('onion', 5, 'kg', D), ('garlic', 2, 'kg', W),
                   ('bangus', 10, 'kg', D), ('shrimp', 5, 'kg', W), ('native-chicken', 5, 'head', W),
                   ('egg', 3, 'tray', D)],
    'HOTEL': [('rice', 100, 'kg', W), ('tomato', 20, 'kg', W), ('onion', 15, 'kg', W), ('lettuce', 10, 'kg', W),
              ('mango', 30, 'kg', W), ('banana', 30, 'kg', W), ('tilapia', 30, 'kg', W), ('shrimp', 15, 'kg', W),
              ('egg', 10, 'tray', W)],
    'RESELLER': [('tomato', 1, 'kaing', D), ('onion', 1, 'sako', W), ('eggplant', 1, 'kaing', D),
                 ('banana', 1, 'kaing', D), ('egg', 10, 'tray', W)],
    'SCHOOL_FEEDING': [('rice', 100, 'kg', W), ('squash', 20, 'kg', W), ('malunggay', 20, 'tali', W),
                       ('mongo', 10, 'kg', W), ('egg', 10, 'tray', W), ('banana', 20, 'kg', W)],
    'INSTITUTION': [('rice', 100, 'kg', W), ('tomato', 10, 'kg', W), ('onion', 10, 'kg', W), ('egg', 10, 'tray', W)],
    'PROCESSOR': [('mango', 1, 'sako', W), ('cassava', 1, 'sako', W), ('calamansi', 1, 'sako', W)],
}


def find(name):
    return (
        Commodity.objects.filter(is_active=True)
        .filter(Q(code__iexact=name) | Q(code__istartswith=f'{name}-') | Q(name_en__iexact=name)
                | Q(name_en__iexact=name.replace('-', ' ')) | Q(name_fil__iexact=name))
        .order_by('sort_order', 'id').first()
    )


class Command(BaseCommand):
    help = 'Seed the ready-made needs lists per buyer type (skips commodities not in the catalogue).'

    def handle(self, *args, **options):
        missing = set()
        made = 0
        for buyer_type, rows in LISTS.items():
            for order, (name, qty, unit, freq) in enumerate(rows):
                commodity = find(name)
                if commodity is None:
                    missing.add(name)
                    continue
                if unit not in commodity.units() and commodity.to_kg(Decimal('1'), unit) is None:
                    unit = commodity.default_unit
                _, created = StarterItem.objects.get_or_create(
                    buyer_type=buyer_type, commodity=commodity,
                    defaults={'quantity': Decimal(str(qty)), 'unit': unit, 'frequency': freq, 'sort_order': order},
                )
                made += int(created)
        self.stdout.write(self.style.SUCCESS(f'seed_starter_lists: {made} lines added'))
        if missing:
            self.stdout.write(f'Not in the catalogue yet (skipped): {", ".join(sorted(missing))}')
