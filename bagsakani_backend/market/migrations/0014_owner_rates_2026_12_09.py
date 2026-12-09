"""
Owner decision 2026-12-09 ("yes 10%"): one simple set of money rules on the
live Market settings row, and the Seller Agreement text that matches it.

- Farmer fee 10% of every sale; no separate suki rate (suki = 10%, from the
  first order, so it is never lower than the sale fee).
- SmartPath Women members 3% off (every level), Senior / PWD 5%, 2% of member
  purchases to the group's WoWFund.

Changing these numbers in Admin makes a 2.x agreement draft that staff
publish; this does the same in one step and publishes it, so every farmer is
asked to accept the new text before selling again. A database built from
scratch has no settings row yet (the model defaults already carry these
numbers), so nothing happens there.
"""
import datetime
import re
from decimal import Decimal

from django.db import migrations
from django.utils import timezone

RATES = {
    'seller_commission_percent': Decimal('10.00'),
    'suki_commission_percent': Decimal('10.00'),
    'suki_min_completed_orders': 0,
    'women_discount_basic_percent': Decimal('3.00'),
    'women_discount_bastante_percent': Decimal('3.00'),
    'women_discount_galante_percent': Decimal('3.00'),
    'women_discount_senior_percent': Decimal('5.00'),
    'women_wowfund_share_percent': Decimal('2.00'),
}


def _minor(version):
    major, _, minor = version.partition('.')
    return int(minor) if major == '2' and minor.isdigit() else None


def apply(apps, schema_editor):
    from agreements import agreement_v2 as v2

    MarketSettings = apps.get_model('market', 'MarketSettings')
    SellerAgreement = apps.get_model('agreements', 'SellerAgreement')

    cfg = MarketSettings.objects.filter(pk=1).first()
    if cfg is None:
        return
    for field, value in RATES.items():
        setattr(cfg, field, value)
    cfg.save(update_fields=list(RATES))

    live = (SellerAgreement.objects.filter(is_published=True)
            .order_by('-published_at', '-id').first())
    if live is None or _minor(live.version) is None:
        return
    numbers = v2.numbers_from(cfg)
    m = re.search(r'This version replaces version (\d+\.\d+)\.', live.content)
    replaces = None if live.version == v2.VERSION else (m.group(1) if m else None)
    if live.content == v2.content(numbers, replaces=replaces):
        return  # the published text already says these numbers

    minors = [n for n in (_minor(v) for v in SellerAgreement.objects.values_list('version', flat=True))
              if n is not None]
    draft = (SellerAgreement.objects.filter(is_published=False, version__startswith='2.')
             .order_by('-id').first())
    if draft is None:
        draft = SellerAgreement(version=f'2.{max(minors) + 1}')
    now = timezone.now()
    draft.title = v2.TITLE
    draft.content = v2.content(numbers, replaces=live.version)
    draft.summary_of_changes = v2.summary(numbers)
    draft.requires_reacceptance = True
    draft.effective_date = max(timezone.localdate(), datetime.date.fromisoformat(v2.EFFECTIVE_DATE))
    draft.is_published = True
    draft.published_at = now
    draft.save()


class Migration(migrations.Migration):

    dependencies = [
        ('market', '0013_marketsettings_buyer_cancel_minutes_and_more'),
        ('agreements', '0003_seed_agreement_v2'),
    ]

    operations = [
        migrations.RunPython(apply, migrations.RunPython.noop),
    ]
