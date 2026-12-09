"""
Profit lever services:
- Pay-per-result onboarding agents (PHP 50 first sale + 1% of farmer's sales for 3 months)
- Pickup points (sari-sari store / barangay hall earns PHP 5/parcel)
- Featured store boosts
"""
from datetime import timedelta
from decimal import ROUND_HALF_UP, Decimal

from django.db import transaction
from django.utils import timezone

from .models import (
    AgentEarning,
    AgentFarmerLink,
    OnboardingAgent,
    PickupPoint,
    PickupPointParcel,
    StoreBoost,
)

CENT = Decimal('0.01')
ZERO = Decimal('0.00')


def _q(val):
    return Decimal(str(val)).quantize(CENT, rounding=ROUND_HALF_UP)


def link_farmer_to_agent(seller, agent_code, now=None):
    """Links a seller to an active OnboardingAgent for `share_months` months."""
    agent = OnboardingAgent.objects.filter(code__iexact=(agent_code or '').strip(), is_active=True).first()
    if agent is None:
        return None
    now = now or timezone.now()
    expires = now + timedelta(days=int(agent.share_months) * 30)
    link, _ = AgentFarmerLink.objects.get_or_create(
        seller=seller,
        defaults={'agent': agent, 'expires_at': expires},
    )
    return link


@transaction.atomic
def record_agent_earnings_for_order(order, now=None):
    """
    Awards pay-per-result onboarding agent earnings on a completed order:
    - First sale bonus (default PHP 50) once per linked farmer
    - Sales share (default 1% of goods) while within the farmer's 3-month window
    Idempotent per (order, seller, kind).
    """
    now = now or timezone.now()
    per_seller = {}
    for item in order.items.select_related('seller'):
        if item.seller_id is None:
            continue
        per_seller.setdefault(item.seller, ZERO)
        per_seller[item.seller] += _q(item.price * item.quantity)

    created = []
    for seller, goods_total in per_seller.items():
        if goods_total <= ZERO:
            continue
        link = AgentFarmerLink.objects.select_for_update(of=('self',)).select_related('agent').filter(seller=seller).first()
        if link is None or not link.agent.is_active:
            continue
        agent = link.agent

        if not link.first_sale_paid and agent.first_sale_bonus > ZERO:
            row, was_new = AgentEarning.objects.get_or_create(
                idempotency_key=f'agent:first_sale:seller:{seller.pk}',
                defaults={
                    'agent': agent,
                    'seller': seller,
                    'order': order,
                    'kind': AgentEarning.Kind.FIRST_SALE,
                    'amount': _q(agent.first_sale_bonus),
                },
            )
            link.first_sale_paid = True
            link.save(update_fields=['first_sale_paid'])
            if was_new:
                created.append(row)

        if now <= link.expires_at and agent.sales_share_percent > ZERO:
            share = _q(goods_total * agent.sales_share_percent / Decimal('100'))
            if share > ZERO:
                row, was_new = AgentEarning.objects.get_or_create(
                    idempotency_key=f'agent:share:order:{order.pk}:seller:{seller.pk}',
                    defaults={
                        'agent': agent,
                        'seller': seller,
                        'order': order,
                        'kind': AgentEarning.Kind.SALES_SHARE,
                        'amount': share,
                    },
                )
                if was_new:
                    created.append(row)
    return created


def assign_order_to_pickup_point(order, pickup_point):
    """Assigns an order to a pickup point, locking its fee_per_parcel (default PHP 5)."""
    parcel, _ = PickupPointParcel.objects.get_or_create(
        order=order,
        defaults={
            'pickup_point': pickup_point,
            'fee_earned': _q(pickup_point.fee_per_parcel),
        },
    )
    return parcel


def active_featured_boosts(now=None):
    now = now or timezone.now()
    return (
        StoreBoost.objects.filter(is_active=True, starts_at__lte=now, ends_at__gte=now)
        .select_related('seller')
        .order_by('-priority', '-starts_at')
    )
