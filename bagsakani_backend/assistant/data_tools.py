"""
Approved read-only data functions for the assistant: product search, seller
discovery and the caller's own orders.

Each function receives the authenticated Django user from the view -- never
an id from the model -- and enforces its own visibility rules:

* products: only publicly listed products of approved sellers;
* sellers: only approved shops, public fields only (no phone, address,
  owner name, ID or verification data);
* my_orders: only orders whose buyer is the caller;
* my_received_orders: only the caller's own shop, and nothing that
  identifies the buyer.

Results are JSON-safe dicts with a `data_status`.
"""
from decimal import ROUND_HALF_UP, Decimal

from django.db.models import Count, Q
from django.utils import timezone

CENT = Decimal('0.01')


def _money(value):
    return str(Decimal(str(value or 0)).quantize(CENT, rounding=ROUND_HALF_UP))


# ── Products ──────────────────────────────────────────────────────────────

SEARCH_PRODUCTS_SCHEMA = {
    'type': 'object',
    'properties': {
        'query': {'type': 'string', 'maxLength': 100, 'description': 'Product words, e.g. "tomato", "dinorado rice".'},
        'category': {'type': 'string', 'maxLength': 100},
        'min_price': {'type': 'number', 'minimum': 0, 'maximum': 1000000},
        'max_price': {'type': 'number', 'minimum': 0, 'maximum': 1000000},
        'municipality': {'type': 'string', 'maxLength': 100, 'description': 'Town or barangay, e.g. "Dingle".'},
        'bagsak_only': {'type': 'boolean', 'description': 'Only active Bagsak Presyo (surplus discount) deals.'},
        'in_stock_only': {'type': 'boolean'},
        'sort': {'type': 'string', 'enum': ['price_low', 'price_high', 'newest']},
        'limit': {'type': 'integer', 'minimum': 1, 'maximum': 10},
    },
    'required': [],
}


def search_products(user, query=None, category=None, min_price=None, max_price=None, municipality=None,
                    bagsak_only=False, in_stock_only=True, sort='price_low', limit=5):
    from analytics.marketplace import resolve_categories
    from products.models import Product
    from products.services.pricing import quote
    from products.services.visibility import browsable as publicly_listed
    from sellers.models import SellerProfile

    listed = publicly_listed(Product.objects.filter(seller__status=SellerProfile.Status.APPROVED))
    qs = Product.objects.filter(id__in=listed.values('id')).select_related('seller', 'category')
    if query:
        words = [w for w in query.split() if len(w) > 1][:5] or [query]
        for word in words:
            qs = qs.filter(Q(name__icontains=word) | Q(description__icontains=word) | Q(category__name__icontains=word))
    categories = resolve_categories(category)
    if categories is not None:
        qs = qs.filter(category_id__in=[cid for cid, _ in categories])
    if municipality:
        qs = qs.filter(Q(municipality__icontains=municipality) | Q(city__icontains=municipality)
                       | Q(barangay__icontains=municipality) | Q(location_name__icontains=municipality))
    if in_stock_only:
        qs = qs.filter(Q(quantity__gt=0) | Q(is_preorder=True, preorder_quantity__gt=0))
    if bagsak_only:
        qs = qs.filter(is_bagsak_presyo=True, bagsak_is_active=True)
    # Price bounds in SQL; the exact current price (sales, Bagsak) is checked below.
    # The current price is never above the standard price, so price >= min_price
    # is a safe pre-filter -- without it the cheapest rows filled the candidate
    # window and pricier matches were missed (diagnostic BUG-2).
    if min_price is not None:
        qs = qs.filter(price__gte=min_price)
    if max_price is not None:
        qs = qs.filter(Q(price__lte=max_price) | Q(bagsak_price__lte=max_price))
    total = qs.count()

    order = {'price_low': ('price', 'id'), 'price_high': ('-price', 'id'), 'newest': ('-created_at', 'id')}[sort]
    candidates = list(qs.order_by(*order)[:max(limit * 3, 10)])
    now = timezone.now()
    items = []
    for product in candidates:
        if bagsak_only and not product.is_bagsak_currently_active:
            continue
        price = quote(product, now=now)
        if min_price is not None and price.unit_price < Decimal(str(min_price)):
            continue
        if max_price is not None and price.unit_price > Decimal(str(max_price)):
            continue
        items.append({
            'product_id': product.id,
            'name': product.name,
            'shop_name': product.seller.shop_name,
            'seller_id': product.seller_id,
            'category': product.category.name if product.category else None,
            'unit': product.unit,
            'price_now': _money(price.unit_price),
            'standard_price': _money(price.standard_price),
            'price_rule': price.rule,
            'available_quantity': _money(product.preorder_quantity if product.is_preorder else product.quantity),
            'is_preorder': product.is_preorder,
            'location': ', '.join(p for p in (product.barangay, product.municipality or product.city) if p),
            'delivery_available': product.available_for_delivery,
            'freshness_status': product.effective_freshness_status,
        })
    if sort == 'price_low':
        items.sort(key=lambda i: (Decimal(i['price_now']), i['product_id']))
    elif sort == 'price_high':
        items.sort(key=lambda i: (-Decimal(i['price_now']), i['product_id']))
    items = items[:limit]
    return {
        'data_status': 'complete' if items else 'no_data',
        'as_of': timezone.localtime().isoformat(),
        'scope': {'source': 'current public listings', 'query': query, 'matching_listings': total,
                  'categories': [n for _, n in categories] if categories is not None else None,
                  'note': 'Prices are per the listed unit; different units are not comparable.'},
        'items': items,
    }


# ── Sellers ───────────────────────────────────────────────────────────────

FIND_SELLERS_SCHEMA = {
    'type': 'object',
    'properties': {
        'query': {'type': 'string', 'maxLength': 100, 'description': 'Shop name words.'},
        'produce': {'type': 'string', 'maxLength': 100, 'description': 'What they sell, e.g. "mango".'},
        'municipality': {'type': 'string', 'maxLength': 100, 'description': 'Barangay or town text.'},
        'delivers': {'type': 'boolean'},
        'open_now': {'type': 'boolean'},
        'limit': {'type': 'integer', 'minimum': 1, 'maximum': 10},
    },
    'required': [],
}


def find_sellers(user, query=None, produce=None, municipality=None, delivers=None, open_now=False, limit=5):
    from products.models import Product
    from products.services.visibility import browsable as publicly_listed
    from reviews.services import rating_summaries
    from sellers.models import SellerProfile
    from sellers.services import is_store_open

    qs = SellerProfile.objects.filter(status=SellerProfile.Status.APPROVED)
    if query:
        qs = qs.filter(shop_name__icontains=query)
    if municipality:
        qs = qs.filter(Q(barangay__icontains=municipality) | Q(address__icontains=municipality))
    if delivers is not None:
        qs = qs.filter(delivery_enabled=delivers)
    listed_ids = publicly_listed(Product.objects.all()).values('id')
    if produce:
        qs = qs.filter(Q(produce_type__icontains=produce)
                       | Q(products__id__in=Product.objects.filter(id__in=listed_ids, name__icontains=produce)
                           .values('id'))).distinct()

    sellers = list(qs.order_by('shop_name')[:50])
    if open_now:
        sellers = [s for s in sellers if is_store_open(s.opening_time, s.closing_time)]
    sellers = sellers[:limit]
    ids = [s.id for s in sellers]
    listing_counts = dict(Product.objects.filter(id__in=listed_ids, seller_id__in=ids)
                          .values('seller_id').annotate(n=Count('id')).values_list('seller_id', 'n'))
    ratings = rating_summaries(ids)
    items = [{
        'seller_id': s.id,
        'shop_name': s.shop_name,
        'barangay': s.barangay,
        'produce_type': s.produce_type,
        'delivers': s.delivery_enabled,
        'opening_time': s.opening_time.strftime('%H:%M') if s.opening_time else None,
        'closing_time': s.closing_time.strftime('%H:%M') if s.closing_time else None,
        'open_now': is_store_open(s.opening_time, s.closing_time),
        'operating_days': s.operating_days or [],
        'identity_verified': s.identity_verified,
        'average_rating': ratings[s.id]['average_rating'],
        'review_count': ratings[s.id]['review_count'],
        'public_listings': listing_counts.get(s.id, 0),
    } for s in sellers]
    return {
        'data_status': 'complete' if items else 'no_data',
        'as_of': timezone.localtime().isoformat(),
        'scope': {'source': 'approved BagsakAni shops', 'produce': produce, 'municipality': municipality},
        'items': items,
    }


# ── Orders (own only) ─────────────────────────────────────────────────────

ORDER_STATUSES = ['PREORDER', 'TO_PAY', 'TO_SHIP', 'TO_RECEIVE', 'COMPLETED', 'CANCELLED']

MY_ORDERS_SCHEMA = {
    'type': 'object',
    'properties': {
        'status': {'type': 'string', 'enum': ORDER_STATUSES},
        'order_number': {'type': 'string', 'maxLength': 50, 'description': 'e.g. BSA-1A2B3C4D'},
        'limit': {'type': 'integer', 'minimum': 1, 'maximum': 5},
    },
    'required': [],
}


def _order_payload(order, items):
    return {
        'order_id': order.id,
        'order_number': order.order_number,
        'status': order.status,
        'status_label': order.get_status_display(),
        'placed_on': timezone.localtime(order.created_at).date().isoformat(),
        'transaction_method': order.get_transaction_method_display(),
        'payment_method': order.get_payment_method_display(),
        'tracking_number': order.tracking_number or None,
        'items': [{'product_name': i.product_name, 'quantity': _money(i.quantity), 'unit': i.unit,
                   'unit_price': _money(i.price), 'shop_name': i.seller.shop_name if i.seller else None}
                  for i in items],
    }


def my_orders(user, status=None, order_number=None, limit=3):
    """The caller's own orders as a buyer. Other users' orders are indistinguishable from missing ones."""
    from orders.models import Order

    if user is None or not user.is_authenticated:
        return {'data_status': 'permission_denied', 'items': []}
    qs = Order.objects.filter(user=user).prefetch_related('items__seller').order_by('-created_at')
    if status:
        qs = qs.filter(status=status)
    if order_number:
        qs = qs.filter(order_number__iexact=order_number.strip())
    orders = list(qs[:limit])
    payload = [dict(_order_payload(o, o.items.all()), total_amount=_money(o.total_amount),
                    shipping_fee=_money(o.shipping_fee)) for o in orders]
    if order_number and not payload:
        status_value = 'not_found'
    else:
        status_value = 'complete' if payload else 'no_data'
    return {'data_status': status_value, 'as_of': timezone.localtime().isoformat(),
            'scope': {'owner': 'you', 'status': status, 'order_number': order_number}, 'items': payload}


MY_RECEIVED_ORDERS_SCHEMA = {
    'type': 'object',
    'properties': {
        'status': {'type': 'string', 'enum': ORDER_STATUSES},
        'limit': {'type': 'integer', 'minimum': 1, 'maximum': 10},
    },
    'required': [],
}


def my_received_orders(user, status=None, limit=5):
    """Orders containing the caller's own products (approved sellers). No buyer details."""
    from orders.models import Order, OrderItem
    from django.db.models import Prefetch

    profile = getattr(user, 'seller_profile', None) if hasattr(user, 'seller_profile') else None
    if profile is None or not profile.is_approved:
        return {'data_status': 'permission_denied', 'items': []}
    own_items = OrderItem.objects.filter(seller=profile).select_related('seller')
    qs = (Order.objects.filter(items__seller=profile).distinct()
          .prefetch_related(Prefetch('items', queryset=own_items, to_attr='own_items')).order_by('-created_at'))
    if status:
        qs = qs.filter(status=status)
    orders = list(qs[:limit])
    counts = dict(Order.objects.filter(items__seller=profile).values('status')
                  .annotate(n=Count('id', distinct=True)).values_list('status', 'n'))
    return {
        'data_status': 'complete' if orders else 'no_data',
        'as_of': timezone.localtime().isoformat(),
        'scope': {'owner': 'your shop', 'status': status},
        'counts_by_status': {s: counts.get(s, 0) for s in ORDER_STATUSES},
        'items': [_order_payload(o, o.own_items) for o in orders],
    }
