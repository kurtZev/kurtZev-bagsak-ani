import datetime

from django.db import migrations
from django.utils import timezone


def seed(apps, schema_editor):
    from agreements import agreement_v1 as v1

    SellerAgreement = apps.get_model('agreements', 'SellerAgreement')
    if SellerAgreement.objects.filter(version=v1.VERSION).exists():
        return
    SellerAgreement.objects.create(
        version=v1.VERSION,
        title=v1.TITLE,
        effective_date=datetime.date.fromisoformat(v1.EFFECTIVE_DATE),
        content=v1.CONTENT,
        summary_of_changes='First version.',
        requires_reacceptance=True,
        is_published=True,
        published_at=timezone.now(),
    )


class Migration(migrations.Migration):

    dependencies = [
        ('agreements', '0001_initial'),
    ]

    operations = [
        migrations.RunPython(seed, migrations.RunPython.noop),
    ]
