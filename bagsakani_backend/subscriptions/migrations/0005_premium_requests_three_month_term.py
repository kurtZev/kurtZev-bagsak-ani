"""
Premium is a 3-month (90-day) plan. Requests still awaiting review were
created with the old 30-day default; give them the term they will be approved
for. Approved history is left exactly as it was.
"""

from django.db import migrations


def forwards(apps, schema_editor):
    SubscriptionRequest = apps.get_model('subscriptions', 'SubscriptionRequest')
    SubscriptionRequest.objects.filter(plan_id='premium', status='PENDING', duration_days=30).update(duration_days=90)


def backwards(apps, schema_editor):
    SubscriptionRequest = apps.get_model('subscriptions', 'SubscriptionRequest')
    SubscriptionRequest.objects.filter(plan_id='premium', status='PENDING', duration_days=90).update(duration_days=30)


class Migration(migrations.Migration):

    dependencies = [
        ('subscriptions', '0004_sellersubscription_trial_ends_at_and_more'),
    ]

    operations = [
        migrations.RunPython(forwards, backwards),
    ]
