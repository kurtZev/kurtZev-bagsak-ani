"""Shared fixtures for the market / matching / reservations / delivery tests."""
from decimal import Decimal

from django.contrib.auth import get_user_model

from catalog.models import Commodity
from products.models import Category, Product
from sellers.models import SellerProfile

User = get_user_model()
PASSWORD = 'StrongPassword123!'
# Pototan area, Iloilo 4th District.
HERE = (Decimal('10.943000'), Decimal('122.635000'))


def commodity(code='tomato', name='Tomato', unit='kg', **kw):
    defaults = dict(sector=Commodity.Sector.CROPS, group='vegetables', name_en=name, default_unit=unit,
                    allowed_units=[unit], shelf_life_hours=120)
    defaults.update(kw)
    obj, _ = Commodity.objects.get_or_create(code=code, defaults=defaults)
    return obj


def user(email, name='Person', **kw):
    return User.objects.create_user(email=email, password=PASSWORD, name=name, **kw)


def seller(email, lat=None, lng=None, delivery=True, shop=None):
    u = user(email, name='Farmer', role=User.Role.SELLER)
    profile = SellerProfile.objects.create(
        user=u, shop_name=shop or f'Farm {email.split("@")[0]}', status=SellerProfile.Status.PENDING,
        latitude=lat if lat is not None else HERE[0], longitude=lng if lng is not None else HERE[1],
        delivery_enabled=delivery, phone='09171234567', address='Brgy. Cau-ayan, Pototan',
    )
    profile.approve()
    return profile


def product(seller_profile, com, qty='50', price='60.00', unit=None, **kw):
    cat, _ = Category.objects.get_or_create(name='Vegetables')
    return Product.objects.create(
        seller=seller_profile, category=cat, commodity=com, name=com.name_en, price=Decimal(price),
        quantity=Decimal(qty), unit=unit or com.default_unit,
        latitude=seller_profile.latitude, longitude=seller_profile.longitude, **kw,
    )


def relax_trust(level='NEW'):
    """For tests about something else: a new buyer may pay cash for any size and reserve without a deposit."""
    from market.models import TrustLevelRule

    TrustLevelRule.objects.update_or_create(level=level, defaults=dict(
        may_order=True, cod_allowed=True, cod_limit=Decimal('100000'), open_order_limit=50,
        hold_needs_deposit=False, others_need_prepay=False))


# --- The fee numbers older tests were written against ---

# Before 2026-12-09 (owner raised the fee to 10%, one rate, members 3%).
RATES_2026_11 = {
    'seller_commission_percent': Decimal('5.00'),
    'suki_commission_percent': Decimal('3.00'),
    'suki_min_completed_orders': 3,
    'women_discount_basic_percent': Decimal('2.00'),
    'women_discount_bastante_percent': Decimal('4.00'),
    'women_discount_galante_percent': Decimal('6.00'),
    'women_discount_senior_percent': Decimal('5.00'),
    'women_group_drop_fee': Decimal('0.00'),
}


def use_rates_of_2026_11(**override):
    """Pins the old numbers so a test about the mechanics keeps its arithmetic."""
    from .models import MarketSettings

    cfg = MarketSettings.get()
    for k, v in {**RATES_2026_11, **override}.items():
        setattr(cfg, k, v)
    cfg.save()
    return cfg
