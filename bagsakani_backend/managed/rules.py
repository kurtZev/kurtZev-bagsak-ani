"""
What a SmartPath manager may open in a farm that hired us, by plan.

Keyed by URL name. Anything not listed is refused: the farmer's password and
profile, his payout account, payments, the Seller Agreement, money book,
deleting anything, staff pages. A new route is closed until it is added here.
"""
from decimal import Decimal, InvalidOperation

from .models import Plan

READ = frozenset({'GET', 'HEAD'})
EDIT = frozenset({'PATCH', 'PUT'})

# url_name -> (methods, plans)
_POST_AND_RUN = (Plan.POST, Plan.RUN)
_RUN = (Plan.RUN,)

ALLOWED = {
    # His products: list, add (waits for his OK), change (never delete).
    'products_mine': (READ | {'POST'}, _POST_AND_RUN),
    'product_detail': (READ | EDIT, _POST_AND_RUN),
    'product_price_history': (READ, _POST_AND_RUN),
    'activate_bagsak_presyo': ({'POST'}, _POST_AND_RUN),  # a promo: waits for his OK
    # Stock buttons (Add stock, Spoiled, Correct the count) and history.
    'farm-stock': (READ | {'POST'}, _POST_AND_RUN),
    # Run my store: orders, buyer messages, deliveries.
    'seller_orders': (READ, _RUN),
    'seller_order_status_update': ({'PATCH'}, _RUN),
    'seller_order_item_weigh': ({'PATCH', 'POST'}, _RUN),
    'delivery_order': (READ, _RUN),
    'delivery_my_link': (READ | {'POST'}, _RUN),
    'conversation_list_create': (READ, _RUN),
    'conversation_detail': (READ, _RUN),
    'message_list_create': (READ | {'POST'}, _RUN),
    'mark_messages_read': ({'POST'}, _RUN),
}

WRITE_KINDS = {
    'products_mine': 'product_added',
    'product_detail': 'product_changed',
    'activate_bagsak_presyo': 'promo',
    'farm-stock': 'stock',
    'seller_order_status_update': 'order_status',
    'seller_order_item_weigh': 'order_weight',
    'delivery_my_link': 'deliveries_opened',
    'message_list_create': 'message_sent',
    'mark_messages_read': 'messages_read',
}

# Changes the Post for me monthly allowance counts.
COUNTED = {'product_added', 'product_changed', 'stock', 'promo'}

BIG_PRICE_CHANGE = Decimal('0.20')
BIG_STOCK_UNITS = Decimal('10')
BIG_STOCK_SHARE = Decimal('0.5')


def allowed(url_name, method, plan):
    rule = ALLOWED.get(url_name)
    if rule is None:
        return False
    methods, plans = rule
    return method in methods and plan in plans


def dec(value):
    try:
        return Decimal(str(value))
    except (InvalidOperation, TypeError, ValueError):
        return None


def needs_approval(url_name, method, data, kwargs, seller):
    """(kind, summary) when the farmer must say OK first, else None."""
    from .models import ManagedApproval as A

    data = data or {}
    if url_name == 'products_mine' and method == 'POST':
        price = data.get('price')
        return A.Kind.NEW_LISTING, f"Add {data.get('name') or 'a product'} at P{price} per {data.get('unit') or 'kg'}"
    if url_name == 'activate_bagsak_presyo':
        product = _product(seller, kwargs.get('id'))
        name = product.name if product else 'a product'
        return A.Kind.PROMO, f"Start a Bagsak Presyo promo on {name} at P{data.get('bagsak_price', '?')}"
    if url_name == 'product_detail' and method in EDIT and 'price' in data:
        product = _product(seller, kwargs.get('id'))
        new = dec(data.get('price'))
        if product is not None and new is not None and product.price and product.price > 0:
            change = abs(new - product.price) / product.price
            if change > BIG_PRICE_CHANGE:
                return A.Kind.PRICE_CHANGE, (f'Change the price of {product.name} from P{product.price} '
                                             f'to P{new} per {product.unit}')
    if url_name == 'farm-stock' and method == 'POST' and data.get('action') in ('correct', 'spoiled'):
        product = _product(seller, kwargs.get('product_id'))
        q = dec(data.get('quantity'))
        if product is not None and q is not None:
            have = _stock_of(product, data.get('variant_id'))
            new = q if data.get('action') == 'correct' else have - q
            if abs(new - have) > max(BIG_STOCK_UNITS, have * BIG_STOCK_SHARE):
                word = 'Correct the count of' if data.get('action') == 'correct' else 'Take out as spoiled from'
                return A.Kind.STOCK, f'{word} {product.name}: {have:g} -> {new:g} {product.unit}'
    if url_name == 'seller_order_status_update' and str(data.get('status', '')).upper() == 'CANCELLED':
        order = _order(seller, kwargs.get('id'))
        if order is not None and _paid(order):
            return A.Kind.CANCEL_PAID, f'Cancel paid order {order.order_number or order.pk}'
    return None


def _product(seller, pk):
    from products.models import Product

    return Product.objects.filter(pk=pk, seller=seller).first() if pk else None


def _stock_of(product, variant_id):
    if variant_id:
        v = product.variants.filter(pk=variant_id).first()
        if v is not None:
            return Decimal(str(v.stock))
    return Decimal(str(product.quantity))


def _order(seller, pk):
    from orders.models import Order

    if not pk:
        return None
    return Order.objects.filter(pk=pk, items__seller=seller).distinct().first()


def _paid(order):
    from escrow.models import OrderEscrow

    escrow = OrderEscrow.objects.filter(order=order).first()
    return bool(escrow and escrow.amount_paid and escrow.amount_paid > 0
                and escrow.state in (OrderEscrow.State.PAID_HELD, OrderEscrow.State.PARTLY_REFUNDED))
