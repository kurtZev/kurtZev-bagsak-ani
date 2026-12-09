"""
The price a buyer pays, decided on the server only.

Cart totals and order creation both call :func:`quote`; the app's own
arithmetic is never trusted. For a quantity of a product the candidate unit
prices are:

    STANDARD        variant price override, else product price
    BAGSAK_PRESYO   the running Bagsak Presyo offer
    SCHEDULED_SALE  a Pro scheduled sale whose window is open now, while the
                    seller still holds an active Pro/Premium plan
    BULK            the highest wholesale tier the quantity reaches

The lowest candidate wins; discounts never stack. Offers are product-level,
so a variant with its own price override is always charged that price.
"""

from dataclasses import dataclass
from decimal import Decimal

from django.utils import timezone

from subscriptions import plans

CENT = Decimal('0.01')


@dataclass(frozen=True)
class PriceQuote:
    standard_price: Decimal
    unit_price: Decimal
    rule: str
    quantity: Decimal

    @property
    def savings_per_unit(self):
        return max(Decimal('0'), self.standard_price - self.unit_price)

    @property
    def line_total(self):
        return (self.quantity * self.unit_price).quantize(CENT)


def seller_has_paid_feature(seller, feature):
    """True while the seller's account holds an active paid plan with ``feature``."""
    from subscriptions.models import SellerSubscription

    user = getattr(seller, 'user', None)
    if user is None:
        return False
    if not plans.seller_plans_enabled():
        # Commission-only: every seller has every seller tool.
        return plans.plan_has_feature(plans.COMMISSION, feature)
    try:
        sub = user.subscription
    except SellerSubscription.DoesNotExist:
        return False
    return sub.is_paid_plan_active and plans.plan_has_feature(str(sub.plan_id), feature)


def running_sale(product, now=None):
    """The scheduled sale applying to ``product`` right now, or None."""
    from products.models import ScheduledSale

    now = now or timezone.now()
    prefetched = getattr(product, 'prefetched_sales', None)
    if prefetched is not None:
        sales = [s for s in prefetched if s.status == ScheduledSale.Status.SCHEDULED and s.starts_at <= now < s.ends_at]
    else:
        sales = list(product.scheduled_sales.filter(
            status=ScheduledSale.Status.SCHEDULED, starts_at__lte=now, ends_at__gt=now,
        ))
    if not sales or not seller_has_paid_feature(product.seller, plans.SCHEDULED_SALE):
        return None
    return min(sales, key=lambda s: s.sale_price)


def bulk_tiers(product):
    prefetched = getattr(product, '_prefetched_objects_cache', {}).get('bulk_prices')
    tiers = list(prefetched) if prefetched is not None else list(product.bulk_prices.all())
    return sorted(tiers, key=lambda t: t.min_quantity)


def quote(product, variant=None, quantity=1, now=None):
    quantity = Decimal(str(quantity))
    if variant is not None and variant.price is not None:
        return PriceQuote(variant.price, variant.price, 'STANDARD', quantity)

    standard = product.price
    candidates = [(standard, 'STANDARD')]

    if product.is_bagsak_currently_active and product.bagsak_price is not None:
        candidates.append((product.bagsak_price, 'BAGSAK_PRESYO'))

    sale = running_sale(product, now=now)
    if sale is not None:
        candidates.append((sale.sale_price, 'SCHEDULED_SALE'))

    reached = [t for t in bulk_tiers(product) if quantity >= t.min_quantity]
    if reached:
        candidates.append((reached[-1].unit_price, 'BULK'))

    # min() keeps the first of equal prices, so STANDARD wins a tie.
    unit, rule = min(candidates, key=lambda c: c[0])
    return PriceQuote(standard, unit, rule, quantity)
