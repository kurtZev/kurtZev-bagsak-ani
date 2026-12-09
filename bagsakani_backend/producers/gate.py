"""
Selling limits for PROVISIONAL producers (not yet on the RSBSA / FishR list).

The main gate is SellerProfile.status == APPROVED, which only a producer
decision (producers.services) or a recorded admin approval sets. These checks
add the provisional limits on top. Sellers with no producer case at all
(business sellers, and farmers approved before producer verification existed)
are not limited here.
"""
from decimal import Decimal

from rest_framework import serializers

from .models import ProducerSettings, ProducerVerification as PV


def _provisional_case(user):
    from .services import current_clearance
    level, case = current_clearance(user)
    return case if level == PV.Status.PROVISIONAL else None


def check_provisional_listing_limit(seller_profile, exclude_pk=None):
    if seller_profile is None or _provisional_case(seller_profile.user) is None:
        return
    limit = ProducerSettings.get().provisional_max_listings
    qs = seller_profile.products.filter(is_available=True)
    if exclude_pk is not None:
        qs = qs.exclude(pk=exclude_pk)
    if qs.count() >= limit:
        raise serializers.ValidationError({
            'detail': (
                f'Until you show your RSBSA or FishR number you can have up to {limit} listings. '
                'Hide an old listing, or register at your Municipal Agriculture Office (it is free).'
            ),
            'code': 'PROVISIONAL_LISTING_LIMIT',
        })


def check_provisional_order_value(lines):
    """
    lines: iterable of (product, line_total). Refuses an order whose part for
    one provisional seller is above the limit.
    """
    per_seller = {}
    for product, line_total in lines:
        seller = product.seller
        if seller is None:
            continue
        entry = per_seller.setdefault(seller.pk, [seller, Decimal('0')])
        entry[1] += Decimal(line_total)
    if not per_seller:
        return
    limit = None
    for seller, amount in per_seller.values():
        if _provisional_case(seller.user) is None:
            continue
        if limit is None:
            limit = ProducerSettings.get().provisional_max_order_value
        if amount > limit:
            raise serializers.ValidationError({
                'items': (
                    f'{seller.shop_name} can take orders up to ₱{limit:,.2f} for now. '
                    'Please order less from this farmer.'
                ),
                'code': 'PROVISIONAL_ORDER_LIMIT',
            })
