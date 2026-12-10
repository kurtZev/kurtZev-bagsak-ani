"""
Assisted onboarding: an agriculture office starts a store for a farmer; the
farmer confirms it on their own account before anything goes live.
"""
import secrets
from decimal import Decimal, InvalidOperation
from urllib.parse import quote

from django.db import transaction
from django.utils import timezone

from .models import AssistedStore

ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'
MAX_PRODUCTS = 8


class AssistedError(Exception):
    def __init__(self, message, status=400):
        super().__init__(message)
        self.status = status


def new_code():
    return ''.join(secrets.choice(ALPHABET) for _ in range(8))


def clean_products(rows):
    """[{name, unit, price, quantity, commodity_id}] with plain-word errors."""
    out = []
    for i, row in enumerate(rows[:MAX_PRODUCTS], start=1):
        name = str(row.get('name') or '').strip()
        if not name:
            continue
        try:
            price = Decimal(str(row.get('price'))).quantize(Decimal('0.01'))
            qty = Decimal(str(row.get('quantity') or '0')).quantize(Decimal('0.01'))
        except (InvalidOperation, TypeError):
            raise AssistedError(f'Product {i}: type the price and quantity as numbers.')
        if price <= 0 or qty < 0:
            raise AssistedError(f'Product {i}: the price must be more than zero.')
        out.append({'name': name[:255], 'unit': (str(row.get('unit') or 'kg').strip() or 'kg')[:50],
                    'price': str(price), 'quantity': str(qty),
                    'commodity_id': int(row['commodity_id']) if str(row.get('commodity_id') or '').isdigit() else None})
    return out


def start(town, user, *, farmer_name, shop_name, farmer_phone='', barangay='', products=()):
    if not farmer_name.strip() or not shop_name.strip():
        raise AssistedError("Type the farmer's name and the store name.")
    rows = clean_products(list(products))
    _check_ceilings(rows, town)
    code = new_code()
    while AssistedStore.objects.filter(code=code).exists():
        code = new_code()
    return AssistedStore.objects.create(
        code=code, municipality=town, created_by=user, farmer_name=farmer_name.strip()[:200],
        farmer_phone=farmer_phone.strip()[:20], shop_name=shop_name.strip()[:200], barangay=barangay.strip()[:120],
        products=rows)


def _check_ceilings(rows, town):
    """The same SRP / price-freeze stop a farmer gets when listing."""
    from catalog.models import Commodity
    from prices.areas import resolve_code
    from prices.services import check_listing_price

    area = resolve_code(town.psgc_code) if town.psgc_code else None
    for i, row in enumerate(rows, start=1):
        commodity = Commodity.objects.filter(pk=row['commodity_id']).first() if row['commodity_id'] else None
        if commodity is None:
            continue
        result = check_listing_price(commodity, Decimal(row['price']), row['unit'], area)
        if result.get('ceiling_exceeded'):
            raise AssistedError(f"Product {i}: {result['ceiling_message']}")


def sms_link(store):
    """The office's own phone sends it (no paid SMS)."""
    body = (f'BagsakAni: your agriculture office started your store "{store.shop_name}". '
            f'Open the BagsakAni app, go to Sell, tap "Store started by the MAO" and type code {store.code} '
            'to check and confirm it. Nothing is shown to buyers until you confirm.')
    return f'sms:{store.farmer_phone}?body={quote(body)}'


def preview(store):
    return {'code': store.code, 'status': store.status, 'shop_name': store.shop_name,
            'farmer_name': store.farmer_name, 'town': str(store.municipality), 'barangay': store.barangay,
            'products': store.products, 'started_on': store.created_at.date().isoformat()}


def find(code):
    store = AssistedStore.objects.select_related('municipality').filter(code=str(code or '').strip().upper()).first()
    if store is None or store.status == AssistedStore.Status.CANCELLED:
        raise AssistedError('No store waits under this code. Check the code with your MAO.', status=404)
    return store


def confirm(code, user):
    """The farmer confirms on their own account: the shop (if new) and the products are made under it."""
    from catalog.models import Commodity
    from products.models import Product
    from sellers.models import SellerProfile

    with transaction.atomic():
        store = AssistedStore.objects.select_for_update(of=('self',)).select_related('municipality').filter(
            code=str(code or '').strip().upper()).first()
        if store is None or store.status == AssistedStore.Status.CANCELLED:
            raise AssistedError('No store waits under this code. Check the code with your MAO.', status=404)
        if store.status == AssistedStore.Status.CONFIRMED:
            if store.confirmed_by_id == user.pk:
                return store
            raise AssistedError('This store was already confirmed by another account.', status=409)
        seller = getattr(user, 'seller_profile', None)
        if seller is None:
            # A new shop waits for the usual approval before buyers see it.
            seller = SellerProfile.objects.create(
                user=user, shop_name=store.shop_name, owner_name=store.farmer_name,
                phone=store.farmer_phone, address=', '.join(x for x in (store.barangay, str(store.municipality)) if x),
                status=SellerProfile.Status.PENDING)
        town = store.municipality
        from farmtools.models import StockChange
        from farmtools.stock import log as stock_log

        for row in store.products:
            p = Product.objects.create(
                seller=seller, name=row['name'], unit=row['unit'], price=Decimal(row['price']),
                quantity=Decimal(row['quantity']),
                commodity=Commodity.objects.filter(pk=row.get('commodity_id')).first() if row.get('commodity_id') else None,
                municipality=town.name, province=town.province or '')
            stock_log(p, None, p.quantity, StockChange.Reason.FIRST, by=user,
                      note='Store started with the agriculture office')
        store.status = AssistedStore.Status.CONFIRMED
        store.confirmed_by = user
        store.seller = seller
        store.confirmed_at = timezone.now()
        store.save()
    return store
