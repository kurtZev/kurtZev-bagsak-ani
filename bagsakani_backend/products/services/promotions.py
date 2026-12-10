"""
Promote and Feature — Pro/Premium placements that really change ranking.

A placement is a ProductPromotion row with a time window. It influences
listings only while the window is open *and* the seller still holds an active
paid plan (checked in SQL), so a lapsed subscription stops every placement at
once without touching the rows.

Ranking (see rank_placement_key) never overrides distance: within the same
distance tier a featured product comes first, then promoted, then products
from sellers with priority listing (active Pro/Premium), then everything else
in the existing order.
"""

from datetime import timedelta

from django.db import transaction
from django.db.models import BooleanField, Case, Exists, OuterRef, Value, When
from django.utils import timezone
from rest_framework.exceptions import ValidationError

from subscriptions import errors, plans
from subscriptions.entitlements import credit_usage, get_subscription, require_approved_seller, require_feature
from subscriptions.errors import SubscriptionDenied
from subscriptions.models import SellerSubscription
from subscriptions.services import active_pro_subscription_filter


def _running(kind, now):
    from products.models import ProductPromotion

    return ProductPromotion.objects.filter(
        product=OuterRef('pk'),
        kind=kind,
        cancelled_at__isnull=True,
        starts_at__lte=now,
        ends_at__gt=now,
    )


def _delivery_seat_now(now):
    """The farmer pays for his SmartPath Delivery subscription (or is in its free month) - owner 2026-12-09 perk."""
    from market.models import DeliverySeatSubscription

    return DeliverySeatSubscription.objects.filter(
        seller=OuterRef('seller'), kind=DeliverySeatSubscription.SeatKind.FARMER_OWN_VEHICLE,
        is_active=True, starts_at__lte=now, ends_at__gte=now)


def _managed_now(now):
    """Managed by SmartPath: the farm hired us, consent on, this month paid (owner 2026-12-10 perk)."""
    from managed.models import ManagedStore, ManagedStoreCharge
    from managed.services import month_start

    paid = ManagedStoreCharge.objects.filter(
        seller=OuterRef('seller'), month=month_start(timezone.localdate(now)),
        status__in=[ManagedStoreCharge.Status.PAID, ManagedStoreCharge.Status.WAIVED])
    return ManagedStore.objects.filter(seller=OuterRef('seller'), consent_on=True).filter(Exists(paid))


def with_placement_flags(queryset):
    """Annotates is_featured_now / is_promoted_now / is_priority_seller on products.
    Priority seller: an active Pro/Premium plan, a SmartPath Delivery subscription (seat)
    (farmers who deliver are shown first within the same distance), or a farm
    on Managed by SmartPath while that service is switched on."""
    from managed.services import enabled as managed_enabled
    from products.models import ProductPromotion

    now = timezone.now()
    managed = Exists(_managed_now(now)) if managed_enabled() else Value(False)
    return queryset.annotate(
        has_featured_window=Exists(_running(ProductPromotion.Kind.FEATURED, now)),
        has_promoted_window=Exists(_running(ProductPromotion.Kind.PROMOTED, now)),
        has_delivery_seat=Exists(_delivery_seat_now(now)),
        has_managed_plan=managed,
    ).annotate(
        is_priority_seller=Case(
            When(active_pro_subscription_filter('seller__user'), then=Value(True)),
            When(has_delivery_seat=True, then=Value(True)),
            When(has_managed_plan=True, then=Value(True)),
            default=Value(False),
            output_field=BooleanField(),
        ),
    )


def with_placement_rank(queryset):
    """
    Adds ``placement_rank`` (0 featured, 1 promoted, 2 priority seller, 3 other)
    to a queryset already annotated by :func:`with_placement_flags`.
    """
    from django.db.models import IntegerField, Q

    return queryset.annotate(
        placement_rank=Case(
            When(Q(is_priority_seller=True, has_featured_window=True), then=Value(0)),
            When(Q(is_priority_seller=True, has_promoted_window=True), then=Value(1)),
            When(is_priority_seller=True, then=Value(2)),
            default=Value(3),
            output_field=IntegerField(),
        )
    )


def placement_state(product):
    """``(is_featured, is_promoted, is_priority_seller)`` for one product."""
    if hasattr(product, 'is_priority_seller'):
        priority = bool(product.is_priority_seller)
        return (
            priority and bool(product.has_featured_window),
            priority and bool(product.has_promoted_window),
            priority,
        )
    from products.models import Product

    annotated = with_placement_flags(Product.objects.filter(pk=product.pk)).first()
    if annotated is None:
        return False, False, False
    return placement_state(annotated)


def rank_placement_key(product):
    """Lower sorts first: featured 0, promoted 1, priority seller 2, others 3."""
    featured, promoted, priority = placement_state(product)
    if featured:
        return 0
    if promoted:
        return 1
    if priority:
        return 2
    return 3


def start_placement(user, product, kind):
    """
    Starts a PROMOTED or FEATURED window for ``product``, charging one credit
    of the current 30-day cycle. Idempotent while a window of the same kind is
    already running. Raises SubscriptionDenied when the plan does not allow it.
    """
    from products.models import ProductPromotion
    from products.services.visibility import is_publicly_listed

    is_featured = kind == ProductPromotion.Kind.FEATURED
    feature = plans.FEATURED if is_featured else plans.PROMOTE
    seller = require_approved_seller(user)
    if product.seller_id != seller.id:
        raise SubscriptionDenied(errors.SELLER_NOT_APPROVED, 'You can only promote your own products.')

    get_subscription(user)
    with transaction.atomic():
        SellerSubscription.objects.select_for_update().get(user=user)
        ent = require_feature(user, feature)

        if not is_publicly_listed(product):
            raise ValidationError({
                'product': 'Only products that are currently listed publicly can be promoted or featured.',
            })

        now = timezone.now()
        running = ProductPromotion.objects.filter(
            product=product, kind=kind, cancelled_at__isnull=True, starts_at__lte=now, ends_at__gt=now,
        ).first()
        if running is not None:
            return running, False

        usage = credit_usage(user, kind, ent)
        if usage['remaining'] <= 0:
            raise SubscriptionDenied(
                errors.FEATURED_LIMIT_REACHED if is_featured else errors.PROMOTION_LIMIT_REACHED,
                limit=usage['limit'],
                used=usage['used'],
                current_plan=ent.plan_id,
                period_end=usage['period_end'].isoformat() if usage['period_end'] else None,
            )

        days = plans.FEATURED_DAYS if is_featured else plans.PROMOTION_DAYS
        placement = ProductPromotion.objects.create(
            product=product,
            seller=seller,
            kind=kind,
            starts_at=now,
            ends_at=now + timedelta(days=days),
            created_at=now,
        )
    return placement, True


def stop_placement(user, product, kind):
    """Ends a running window early. The used credit is not refunded."""
    from products.models import ProductPromotion

    now = timezone.now()
    return ProductPromotion.objects.filter(
        product=product, seller__user=user, kind=kind, cancelled_at__isnull=True, ends_at__gt=now,
    ).update(cancelled_at=now)
