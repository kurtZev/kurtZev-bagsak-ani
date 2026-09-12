import logging
from datetime import timedelta
from django.core.management.base import BaseCommand
from django.utils import timezone
from subscriptions.models import SellerSubscription
from notifications.services import NotificationService

logger = logging.getLogger(__name__)


class Command(BaseCommand):
    help = 'Check upcoming and expired seller subscriptions and send push reminders'

    def handle(self, *args, **options):
        now = timezone.now()
        self.stdout.write(f"[{now.isoformat()}] Checking subscription renewal reminders...")

        # Paid active subscriptions with an end date
        paid_subs = SellerSubscription.objects.filter(
            status=SellerSubscription.Status.ACTIVE,
            end_date__isnull=False
        ).exclude(plan_id=SellerSubscription.PlanId.FREE).select_related('user')

        reminders_3d = 0
        reminders_1d = 0
        expired_count = 0

        for sub in paid_subs:
            time_until_expiry = sub.end_date - now

            # 1. Check if expired
            if time_until_expiry.total_seconds() <= 0:
                sub.check_and_update_lifecycle()
                NotificationService.notify_subscription_expired(sub)
                expired_count += 1
                continue

            days_remaining = time_until_expiry.days

            # 2. Check 3-day window (2 < days <= 3)
            if 2 < days_remaining <= 3:
                notif = NotificationService.notify_subscription_renewal(sub, days_left=3)
                if notif:
                    reminders_3d += 1

            # 3. Check 1-day window (0 <= days <= 1)
            elif days_remaining <= 1:
                notif = NotificationService.notify_subscription_renewal(sub, days_left=1)
                if notif:
                    reminders_1d += 1

        self.stdout.write(self.style.SUCCESS(
            f"Successfully processed subscriptions: "
            f"{reminders_3d} 3-day reminders, {reminders_1d} 1-day reminders, {expired_count} expired."
        ))
