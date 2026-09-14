"""
Moves self-activated paid subscriptions into the admin approval queue.

Before admin approval existed, choosing Pro or Premium activated it instantly,
so no existing paid subscription was ever approved by an administrator. Each
still-active paid plan becomes a PENDING SubscriptionRequest (plan, price and
original term preserved) and the user returns to Free until an admin approves.
Nothing is deleted, and the migration is reversible.
"""

import re

from django.db import migrations
from django.utils import timezone
from django.utils.dateparse import parse_datetime

MARKER = '[legacy-migration]'
NOTE_RE = re.compile(
    re.escape(MARKER) + r' plan=(?P<plan>\w+) status=(?P<status>\w+) '
    r'start=(?P<start>\S+) end=(?P<end>\S+) price=(?P<price>\S+)'
)


def _iso(value):
    return value.isoformat() if value else 'none'


def forwards(apps, schema_editor):
    SellerSubscription = apps.get_model('subscriptions', 'SellerSubscription')
    SubscriptionRequest = apps.get_model('subscriptions', 'SubscriptionRequest')
    now = timezone.now()

    legacy = SellerSubscription.objects.exclude(plan_id='free').filter(status='ACTIVE')
    for sub in legacy:
        if sub.end_date is not None and sub.end_date <= now:
            # Already lapsed: expire it exactly as the lifecycle sweep would.
            sub.plan_id, sub.plan_name, sub.price = 'free', 'Free', 0
            sub.status, sub.end_date = 'EXPIRED', None
            sub.save(update_fields=['plan_id', 'plan_name', 'price', 'status', 'end_date', 'updated_at'])
            continue

        if not SubscriptionRequest.objects.filter(user_id=sub.user_id, status='PENDING').exists():
            SubscriptionRequest.objects.create(
                user_id=sub.user_id,
                plan_id=sub.plan_id,
                price=sub.price,
                status='PENDING',
                submitted_at=sub.start_date or now,
                admin_note=(
                    'Self-activated before admin approval was required; awaiting review.\n'
                    f'{MARKER} plan={sub.plan_id} status={sub.status} '
                    f'start={_iso(sub.start_date)} end={_iso(sub.end_date)} price={sub.price}'
                ),
            )

        sub.plan_id, sub.plan_name, sub.price = 'free', 'Free', 0
        sub.end_date = None
        sub.save(update_fields=['plan_id', 'plan_name', 'price', 'end_date', 'updated_at'])


def backwards(apps, schema_editor):
    SellerSubscription = apps.get_model('subscriptions', 'SellerSubscription')
    SubscriptionRequest = apps.get_model('subscriptions', 'SubscriptionRequest')
    names = {'pro': 'Pro', 'premium': 'Premium'}

    for req in SubscriptionRequest.objects.filter(status='PENDING', admin_note__contains=MARKER):
        match = NOTE_RE.search(req.admin_note)
        if not match:
            continue
        SellerSubscription.objects.filter(user_id=req.user_id, plan_id='free').update(
            plan_id=match['plan'],
            plan_name=names.get(match['plan'], match['plan'].title()),
            price=match['price'],
            status=match['status'],
            start_date=parse_datetime(match['start']) if match['start'] != 'none' else timezone.now(),
            end_date=parse_datetime(match['end']) if match['end'] != 'none' else None,
        )
        req.delete()


class Migration(migrations.Migration):

    dependencies = [
        ('subscriptions', '0002_subscription_request'),
    ]

    operations = [
        migrations.RunPython(forwards, backwards),
    ]
