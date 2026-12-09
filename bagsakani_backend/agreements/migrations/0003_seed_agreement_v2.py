import datetime

from django.db import migrations
from django.utils import timezone


def seed(apps, schema_editor):
    from agreements import agreement_v2 as v2

    SellerAgreement = apps.get_model('agreements', 'SellerAgreement')
    if SellerAgreement.objects.filter(version=v2.VERSION).exists():
        return
    # The fee numbers in the text are today's Market settings (defaults if
    # the row does not exist yet). Frozen once published.
    cfg = apps.get_model('market', 'MarketSettings').objects.filter(pk=1).first()
    numbers = v2.numbers_from(cfg)
    SellerAgreement.objects.create(
        version=v2.VERSION,
        title=v2.TITLE,
        effective_date=datetime.date.fromisoformat(v2.EFFECTIVE_DATE),
        content=v2.content(numbers),
        summary_of_changes=v2.summary(numbers),
        requires_reacceptance=True,
        is_published=True,
        published_at=timezone.now(),
    )


class Migration(migrations.Migration):

    dependencies = [
        ('agreements', '0002_seed_agreement_v1'),
        ('market', '0003_suki_commission'),
    ]

    operations = [
        migrations.RunPython(seed, migrations.RunPython.noop),
    ]
