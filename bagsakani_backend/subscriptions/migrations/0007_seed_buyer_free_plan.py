"""
Seeds the Buyer Free plan: the marketplace features every buyer already has.

No paid buyer plan is created here. Its price, term, benefits and badge are
the administrator's to set in the Django admin (Subscriptions -> Buyer Plans),
so the app never shows a price or benefit the business has not defined.
"""

from django.db import migrations

FREE_BENEFITS = '\n'.join([
    'Browse products',
    'Search products',
    'Add to cart',
    'Place orders',
    'Message sellers',
    'Track orders',
])


def seed(apps, schema_editor):
    BuyerPlan = apps.get_model('subscriptions', 'BuyerPlan')
    BuyerPlan.objects.get_or_create(
        code='buyer-free',
        defaults={
            'name': 'Buyer Free',
            'description': 'Everything you need to shop on BagSakAni.',
            'price': 0,
            'duration_days': 0,
            'benefits': FREE_BENEFITS,
            'is_active': True,
            'sort_order': 0,
        },
    )


def unseed(apps, schema_editor):
    BuyerPlan = apps.get_model('subscriptions', 'BuyerPlan')
    BuyerPlan.objects.filter(code='buyer-free', requests__isnull=True, subscriptions__isnull=True).delete()


class Migration(migrations.Migration):

    dependencies = [
        ('subscriptions', '0006_buyer_subscriptions'),
    ]

    operations = [
        migrations.RunPython(seed, unseed),
    ]
