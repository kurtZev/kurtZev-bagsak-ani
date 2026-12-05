"""
The periodic sweep for everything time-based in the subscription system.

Run it from a Render Cron Job (e.g. every 15 minutes):

    python manage.py run_subscription_jobs

Access control never depends on this command: plan expiry, trial expiry,
over-limit listings, promotion windows and scheduled-sale prices are all
evaluated from the clock at request time. The sweep only persists lapsed
states and sends the reminders that must go out while nobody has the app open.
"""

import logging

from django.core.management import call_command
from django.core.management.base import BaseCommand

logger = logging.getLogger(__name__)


class Command(BaseCommand):
    help = 'Expire subscriptions, send renewal / low-stock / listing / scheduled-sale notifications.'

    def handle(self, *args, **options):
        from products.models import Product
        from products.services import alerts

        steps = {}

        call_command('check_subscription_renewals', stdout=self.stdout)
        from subscriptions.buyer_services import expire_lapsed_buyer_subscriptions

        steps['buyer_subscriptions_expired'] = expire_lapsed_buyer_subscriptions()
        steps['freshness_expired'] = Product.expire_due_ai_verifications()
        from subscriptions.entitlements import sweep_stale_ai_reservations

        steps['ai_scan_reservations_released'] = sweep_stale_ai_reservations()

        try:
            from statements import services as statement_services
            steps['statement_runs'] = len(statement_services.catch_up(force=True))
        except Exception:
            logger.exception('Weekly statement generation failed')

        try:
            steps['scheduled_sales'] = alerts.notify_scheduled_sales()
        except Exception:
            logger.exception('Scheduled sale notifications failed.')
        try:
            steps['listing_expiration_reminders'] = alerts.notify_listing_expirations()
        except Exception:
            logger.exception('Listing expiration reminders failed.')

        low_stock = 0
        for product in Product.objects.filter(
            is_available=True, is_preorder=False, quantity__lte=alerts.LOW_STOCK_THRESHOLD,
        ).select_related('seller__user'):
            try:
                if alerts.notify_low_stock(product):
                    low_stock += 1
            except Exception:
                logger.exception('Low stock reminder failed for product %s.', product.pk)
        steps['low_stock_reminders'] = low_stock

        self.stdout.write(self.style.SUCCESS(f'Subscription jobs finished: {steps}'))
