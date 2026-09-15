"""
Seller and buyer alerts built on the existing notification pipeline.

Every alert goes through NotificationService.send_notification, which stores
the in-app notification, honours the recipient's preferences, de-duplicates by
event_id and pushes through FCM — no second notification system.

    notify_new_harvest(product)        nearby buyers (and shop followers)
    notify_low_stock(product)          the seller, once a day per product
    notify_listing_expirations()       the seller, before an offer / AI
                                       verification / scheduled sale ends
    notify_scheduled_sales()           seller before a sale, buyers when it starts
    notify_preorder_available(product) buyers holding pre-orders for it
"""

import logging
from datetime import timedelta
from decimal import Decimal

from django.conf import settings
from django.utils import timezone

logger = logging.getLogger(__name__)

# Buyers within this distance of a new harvest are candidates for the alert.
NEW_HARVEST_RADIUS_KM = getattr(settings, 'NEW_HARVEST_RADIUS_KM', 10.0)
NEW_HARVEST_MAX_RECIPIENTS = getattr(settings, 'NEW_HARVEST_MAX_RECIPIENTS', 200)
LOW_STOCK_THRESHOLD = Decimal(str(getattr(settings, 'LOW_STOCK_THRESHOLD', 5)))


def _service():
    from notifications.services import NotificationService

    return NotificationService


def _types():
    from notifications.models import Notification

    return Notification.NotificationType


def _price_text(product):
    from products.services.pricing import quote

    return f"₱{quote(product).unit_price:.2f}/{product.unit or 'kg'}"


def notify_new_harvest(product):
    """
    Tells nearby buyers about a listing the seller marked as a new harvest.

    Recipients: buyers resolved within NEW_HARVEST_RADIUS_KM by the existing
    location engine (nearest first), plus the shop's followers — each subject
    to the anti-spam quotas and their product-notification preference. The
    seller never receives their own alert. Returns the number notified.
    """
    from products.services.recommendation_engine import check_anti_spam_and_quotas, rank_buyers_for_product
    from products.services.visibility import is_publicly_listed
    from sellers.models import SellerFollow

    if not product.is_new_harvest or not is_publicly_listed(product):
        return 0

    candidates = {}
    for item in rank_buyers_for_product(product):
        if item['distance_km'] <= NEW_HARVEST_RADIUS_KM:
            candidates.setdefault(item['buyer'].pk, (item['buyer'], item['distance_km']))
    for follow in SellerFollow.objects.filter(seller=product.seller).select_related('follower'):
        if follow.follower.is_active:
            candidates.setdefault(follow.follower.pk, (follow.follower, None))

    shop = product.seller.shop_name
    sent = 0
    for buyer, distance in list(candidates.values())[:NEW_HARVEST_MAX_RECIPIENTS]:
        if buyer.pk == product.seller.user_id:
            continue
        allowed, _ = check_anti_spam_and_quotas(buyer, product)
        if not allowed:
            continue
        where = f' {distance:.1f} km away' if distance is not None else ''
        notification = _service().send_notification(
            recipient=buyer,
            title=f'🌱 New Harvest: {product.name}',
            message=f'{shop} just harvested {product.name}{where} — {_price_text(product)}.',
            notification_type=_types().NEW_HARVEST,
            data={
                'screen': 'product_detail',
                'product_id': product.id,
                'seller_id': product.seller_id,
                'is_new_harvest': True,
            },
            product=product,
            event_id=f'new_harvest_{product.id}',
            distance_km=Decimal(str(round(distance, 2))) if distance is not None else None,
        )
        if notification is not None:
            sent += 1
    return sent


def notify_low_stock(product):
    """Reminds the seller when an available listing drops to the low-stock threshold."""
    if not product.is_available or product.is_preorder or product.quantity > LOW_STOCK_THRESHOLD:
        return None
    seller_user = product.seller.user
    return _service().send_notification(
        recipient=seller_user,
        title='Low stock reminder',
        message=f'Only {product.quantity:.0f} {product.unit or "kg"} of {product.name} left. Restock or update the listing.',
        notification_type=_types().LOW_STOCK_REMINDER,
        data={'screen': 'seller_products', 'product_id': product.id},
        product=product,
        event_id=f'low_stock_{product.id}_{timezone.localdate():%Y%m%d}',
    )


def notify_listing_expirations(now=None):
    """
    Reminds sellers of listings about to lose something buyers see:
    a Bagsak Presyo offer or a scheduled sale ending within 24 hours, or an
    AI freshness verification expiring within 6 hours.
    """
    from products.models import Product, ScheduledSale

    now = now or timezone.now()
    service, types = _service(), _types()
    sent = 0

    def remind(product, what, ends_at, key):
        nonlocal sent
        local = timezone.localtime(ends_at)
        notification = service.send_notification(
            recipient=product.seller.user,
            title='Listing expiring soon',
            message=f'{what} for {product.name} ends {local:%b %d, %I:%M %p}.',
            notification_type=types.LISTING_EXPIRATION_REMINDER,
            data={'screen': 'seller_products', 'product_id': product.id},
            product=product,
            event_id=f'listing_expiry_{key}_{product.id}_{ends_at:%Y%m%d%H%M}',
        )
        if notification is not None:
            sent += 1

    for product in Product.objects.filter(
        is_available=True, bagsak_is_active=True,
        bagsak_expires_at__gt=now, bagsak_expires_at__lte=now + timedelta(hours=24),
    ).select_related('seller__user'):
        remind(product, 'The Bagsak Presyo offer', product.bagsak_expires_at, 'bagsak')

    for product in Product.objects.filter(
        is_available=True, ai_verified=True,
        ai_verification_expires_at__gt=now, ai_verification_expires_at__lte=now + timedelta(hours=6),
    ).select_related('seller__user'):
        remind(product, 'The AI freshness verification', product.ai_verification_expires_at, 'freshness')

    for sale in ScheduledSale.objects.filter(
        status=ScheduledSale.Status.SCHEDULED,
        starts_at__lte=now, ends_at__gt=now, ends_at__lte=now + timedelta(hours=24),
    ).select_related('product__seller__user'):
        remind(sale.product, 'The scheduled sale', sale.ends_at, f'sale{sale.id}')

    return sent


def notify_sale_scheduled(sale):
    """Confirms to the seller that an upcoming sale is scheduled."""
    local = timezone.localtime(sale.starts_at)
    return _service().send_notification(
        recipient=sale.seller.user,
        title='Upcoming sale scheduled',
        message=(
            f'{sale.product.name} goes on sale at ₱{sale.sale_price:.2f} on '
            f'{local:%b %d, %I:%M %p}.'
        ),
        notification_type=_types().SCHEDULED_SALE,
        data={'screen': 'seller_products', 'product_id': sale.product_id, 'sale_id': sale.id},
        product=sale.product,
        event_id=f'sale_scheduled_{sale.id}',
    )


def notify_scheduled_sales(now=None):
    """
    Seller: reminder when a sale starts within 24 hours.
    Buyers: when a sale has started, the shop's followers and nearby buyers
    (within NEW_HARVEST_RADIUS_KM) are told once, subject to anti-spam quotas.
    Sales of sellers whose Pro plan lapsed are not announced.
    """
    from products.models import ScheduledSale
    from products.services.pricing import seller_has_paid_feature
    from products.services.recommendation_engine import check_anti_spam_and_quotas, rank_buyers_for_product
    from products.services.visibility import is_publicly_listed
    from sellers.models import SellerFollow
    from subscriptions import plans

    now = now or timezone.now()
    service, types = _service(), _types()
    counts = {'seller_reminders': 0, 'buyer_alerts': 0}

    upcoming = ScheduledSale.objects.filter(
        status=ScheduledSale.Status.SCHEDULED,
        seller_notified_at__isnull=True,
        starts_at__gt=now, starts_at__lte=now + timedelta(hours=24),
    ).select_related('product__seller__user', 'seller__user')
    for sale in upcoming:
        if not seller_has_paid_feature(sale.seller, plans.SCHEDULED_SALE):
            continue
        local = timezone.localtime(sale.starts_at)
        service.send_notification(
            recipient=sale.seller.user,
            title='Your sale starts soon',
            message=f'{sale.product.name} goes on sale at ₱{sale.sale_price:.2f} at {local:%b %d, %I:%M %p}.',
            notification_type=types.SCHEDULED_SALE,
            data={'screen': 'seller_products', 'product_id': sale.product_id, 'sale_id': sale.id},
            product=sale.product,
            event_id=f'sale_upcoming_{sale.id}',
        )
        ScheduledSale.objects.filter(pk=sale.pk).update(seller_notified_at=now)
        counts['seller_reminders'] += 1

    started = ScheduledSale.objects.filter(
        status=ScheduledSale.Status.SCHEDULED,
        buyers_notified_at__isnull=True,
        starts_at__lte=now, ends_at__gt=now,
    ).select_related('product__seller__user', 'seller__user')
    for sale in started:
        product = sale.product
        ScheduledSale.objects.filter(pk=sale.pk).update(buyers_notified_at=now)
        if not seller_has_paid_feature(sale.seller, plans.SCHEDULED_SALE) or not is_publicly_listed(product):
            continue
        recipients = {}
        for follow in SellerFollow.objects.filter(seller=sale.seller).select_related('follower'):
            recipients.setdefault(follow.follower.pk, follow.follower)
        for item in rank_buyers_for_product(product):
            if item['distance_km'] <= NEW_HARVEST_RADIUS_KM:
                recipients.setdefault(item['buyer'].pk, item['buyer'])
        for buyer in list(recipients.values())[:NEW_HARVEST_MAX_RECIPIENTS]:
            if buyer.pk == sale.seller.user_id or not buyer.is_active:
                continue
            allowed, _ = check_anti_spam_and_quotas(buyer, product)
            if not allowed:
                continue
            if service.send_notification(
                recipient=buyer,
                title=f'🔥 Sale now on: {product.name}',
                message=(
                    f'{sale.seller.shop_name} has {product.name} at ₱{sale.sale_price:.2f} '
                    f'until {timezone.localtime(sale.ends_at):%b %d, %I:%M %p}.'
                ),
                notification_type=types.SCHEDULED_SALE,
                data={'screen': 'product_detail', 'product_id': product.id, 'sale_id': sale.id},
                product=product,
                event_id=f'sale_started_{sale.id}',
            ):
                counts['buyer_alerts'] += 1
    return counts


def notify_preorder_available(product):
    """Tells buyers with open pre-orders for ``product`` that the harvest is in."""
    from orders.models import Order

    orders = Order.objects.filter(
        status=Order.Status.PREORDER, items__product=product,
    ).select_related('user').distinct()
    sent = 0
    for order in orders:
        if _service().send_notification(
            recipient=order.user,
            title='Your pre-order harvest is ready 🌾',
            message=f'{product.name} from {product.seller.shop_name} has been harvested. The seller will prepare order #{order.order_number}.',
            notification_type=_types().PREORDER_AVAILABLE,
            data={'screen': 'order_details', 'order_id': order.id, 'product_id': product.id},
            related_order=order,
            product=product,
            event_id=f'preorder_ready_{order.id}_{product.id}',
        ):
            sent += 1
    return sent
