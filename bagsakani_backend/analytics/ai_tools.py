"""
Controlled analytics tools for the BagsakAni AI assistant.

The assistant never queries the database itself. It may only call the tools
registered here, by name, with arguments that are validated against each
tool's schema (unknown arguments are rejected, so a model cannot slip in a
`seller_id` or `buyer_id`). Each call returns a JSON-safe envelope:

    {"tool", "ok": true, "access", "as_of", "data_status", "definitions",
     "notes", "result"}
    {"tool", "ok": false, "error": {"code", "message"}}

Access
------
* marketplace_*   any signed-in user. Privacy rules below apply.
* seller_*        any signed-in user, about one approved shop. Privacy rules apply
                  unless the caller owns the shop or is an admin.
* my_store_*      approved sellers only; the shop is ALWAYS the caller's own
                  (request.user.seller_profile), never an argument. Full figures.
* my_purchases    any signed-in user; ALWAYS the caller's own orders.

Privacy rules (non-admin callers, data about other sellers)
-----------------------------------------------------------
* Per-product sales figures of other sellers' products are removed from
  rankings when AI_ANALYTICS_PUBLIC_PRODUCT_FIGURES == "rank_only" (default):
  rank, product, shop, category and unit stay.
* Group aggregates (order counts, category transaction prices, trend
  periods and totals) are suppressed when fewer than AI_ANALYTICS_MIN_SELLERS
  distinct sellers contributed.
* Lowest-sales-activity rankings of other sellers' products are admin-only.
* Product-level transaction prices of other sellers are admin-only.
* Nothing about buyers is ever returned: no names, ids, addresses, phone
  numbers or order numbers. my_purchases returns only the caller's own data.
"""
from __future__ import annotations

import logging
from dataclasses import dataclass
from datetime import date
from typing import Any, Callable, Dict, List, Optional

from django.conf import settings
from django.utils import timezone

from . import marketplace as mk

logger = logging.getLogger(__name__)

DEFINITIONS = {
    'completed_sale': 'Order line of an order in COMPLETED status. Pending (PREORDER, TO_PAY, TO_SHIP, '
                      'TO_RECEIVE) and CANCELLED orders are never counted as sales.',
    'returns_refunds': 'BagsakAni records no returns or refunds; completed orders stay counted.',
    'payment': 'Orders have no payment status; COMPLETED is not a payment confirmation.',
    'date_basis': 'Date the order was placed, in Asia/Manila time.',
    'quantity': 'Summed per unit only; different units are never combined or converted.',
    'revenue': 'Price charged x quantity on completed lines, after discounts; shipping excluded.',
    'transaction_price': 'Quantity-weighted average price actually charged per unit.',
    'listed_price': 'Standard price of products currently visible to buyers (no Bagsak/sale/bulk prices).',
    'category': "The product's current category.",
}

# Every per-product sales figure. Anything added to product rows in
# analytics.marketplace that reveals sales must be listed here, or it would be
# shown for other sellers' products (diagnostic BUG-1: quantity_by_unit was missing).
_FIGURE_FIELDS = ('quantity_sold', 'quantity_by_unit', 'completed_orders', 'revenue', 'avg_transaction_price',
                  'min_transaction_price', 'max_transaction_price')


class ToolError(Exception):
    def __init__(self, code: str, message: str):
        super().__init__(message)
        self.code = code
        self.message = message


# ── Caller ────────────────────────────────────────────────────────────────


@dataclass
class Caller:
    user: Any
    is_admin: bool
    seller_id: Optional[int]  # approved seller profile of the caller, if any
    buyer_id: int


def caller_for(user) -> Caller:
    if user is None or not getattr(user, 'is_authenticated', False):
        raise ToolError('PERMISSION_DENIED', 'Please sign in to use marketplace statistics.')
    profile = getattr(user, 'seller_profile', None) if hasattr(user, 'seller_profile') else None
    seller_id = profile.id if profile is not None and profile.is_approved else None
    return Caller(user=user, is_admin=bool(getattr(user, 'is_admin_user', False)), seller_id=seller_id,
                  buyer_id=user.pk)


# ── Argument schema & validation ──────────────────────────────────────────

DATE = {'type': 'string', 'format': 'date', 'description': 'Inclusive date, YYYY-MM-DD (Asia/Manila).'}
START, END = dict(DATE), dict(DATE)
METRIC = {'type': 'string', 'enum': list(mk.METRICS),
          'description': 'quantity = units sold (ranked within each unit); orders = completed orders '
                         'containing the product; revenue = pesos charged.'}
LIMIT = {'type': 'integer', 'minimum': 1, 'maximum': 50}
CATEGORY = {'type': 'string', 'maxLength': 100,
            'description': 'Category name or part of it, e.g. "Vegetables" or "vegetable".'}
TERM = {'type': 'string', 'maxLength': 100, 'description': 'Product name text, e.g. "tomato".'}
GRANULARITY = {'type': 'string', 'enum': list(mk.GRANULARITIES)}


def _validate(schema: Dict, arguments: Optional[Dict]) -> Dict:
    arguments = dict(arguments or {})
    properties = schema.get('properties', {})
    unknown = sorted(set(arguments) - set(properties))
    if unknown:
        raise ToolError('INVALID_ARGUMENT', f'Unknown argument(s): {", ".join(unknown)}.')
    for name in schema.get('required', []):
        if arguments.get(name) in (None, ''):
            raise ToolError('INVALID_ARGUMENT', f'"{name}" is required.')
    clean = {}
    for name, value in arguments.items():
        if value is None or value == '':
            continue
        spec = properties[name]
        kind = spec.get('type')
        if kind == 'integer':
            if isinstance(value, bool) or not isinstance(value, (int, str)) or not str(value).lstrip('-').isdigit():
                raise ToolError('INVALID_ARGUMENT', f'"{name}" must be a whole number.')
            value = int(value)
            if value < spec.get('minimum', value) or value > spec.get('maximum', value):
                raise ToolError('INVALID_ARGUMENT',
                                f'"{name}" must be between {spec.get("minimum")} and {spec.get("maximum")}.')
        elif kind == 'number':
            if isinstance(value, bool):
                raise ToolError('INVALID_ARGUMENT', f'"{name}" must be a number.')
            try:
                value = float(value)
            except (TypeError, ValueError):
                raise ToolError('INVALID_ARGUMENT', f'"{name}" must be a number.')
            if value != value or value in (float('inf'), float('-inf')):
                raise ToolError('INVALID_ARGUMENT', f'"{name}" must be a number.')
            if value < spec.get('minimum', value) or value > spec.get('maximum', value):
                raise ToolError('INVALID_ARGUMENT',
                                f'"{name}" must be between {spec.get("minimum")} and {spec.get("maximum")}.')
        elif kind == 'boolean':
            if isinstance(value, str) and value.lower() in ('true', 'false'):
                value = value.lower() == 'true'
            if not isinstance(value, bool):
                raise ToolError('INVALID_ARGUMENT', f'"{name}" must be true or false.')
        elif kind == 'string':
            if not isinstance(value, str):
                raise ToolError('INVALID_ARGUMENT', f'"{name}" must be text.')
            value = value.strip()[:spec.get('maxLength', 200)]
            if 'enum' in spec and value not in spec['enum']:
                raise ToolError('INVALID_ARGUMENT', f'"{name}" must be one of: {", ".join(spec["enum"])}.')
            if spec.get('format') == 'date':
                try:
                    date.fromisoformat(value)
                except ValueError:
                    raise ToolError('INVALID_ARGUMENT', f'"{name}" must be a date like 2026-01-31.')
        clean[name] = value
    return clean


validate_arguments = _validate  # shared by the assistant's other tools


# ── Privacy helpers ───────────────────────────────────────────────────────


def _min_sellers() -> int:
    return max(1, int(getattr(settings, 'AI_ANALYTICS_MIN_SELLERS', 3)))


def _hide_other_sellers_figures(items: List[Dict], caller: Caller, notes: List[str]) -> None:
    if caller.is_admin or getattr(settings, 'AI_ANALYTICS_PUBLIC_PRODUCT_FIGURES', 'rank_only') == 'full':
        return
    hidden = 0
    for item in items:
        if caller.seller_id is not None and item.get('seller_id') == caller.seller_id:
            continue
        for field in _FIGURE_FIELDS:
            if field in item:
                item.pop(field)
        item['figures_hidden'] = True
        hidden += 1
    if hidden:
        notes.append("Sales figures of other sellers' products are private; only their ranking is shown.")


def _suppress_group(group: Dict, fields, caller: Caller) -> bool:
    if caller.is_admin:
        return False
    sellers = group.get('sellers', 0) or 0
    if 0 < sellers < _min_sellers():
        for field in fields:
            group[field] = None
        group['suppressed'] = f'fewer than {_min_sellers()} sellers'
        return True
    return False


def _rank_items(result: Dict) -> List[Dict]:
    if 'by_unit' in result:
        return [item for group in result['by_unit'] for item in group['items']]
    if 'categories' in result:
        return [item for group in result['categories'] for item in group['items']]
    return result.get('items', [])


def _status_for_items(result: Dict) -> str:
    return 'complete' if _rank_items(result) else 'no_data'


# ── Handlers ──────────────────────────────────────────────────────────────


def _marketplace_top_products(caller, notes, **args):
    result = mk.top_products(**args)
    _hide_other_sellers_figures(_rank_items(result), caller, notes)
    return result, _status_for_items(result)


def _marketplace_top_by_category(caller, notes, **args):
    result = mk.top_products_by_category(**args)
    _hide_other_sellers_figures(_rank_items(result), caller, notes)
    return result, _status_for_items(result)


def _marketplace_order_counts(caller, notes, **args):
    result = mk.order_counts(**args)
    group = {'sellers': result['sellers_with_completed_orders']}
    if _suppress_group(group, (), caller):
        for key in ('completed_orders', 'pending_orders', 'cancelled_orders'):
            result[key] = None
        result['suppressed'] = group['suppressed']
        notes.append('Too few sellers in this scope to share order counts without revealing one store.')
        return result, 'insufficient'
    return result, 'complete' if result['completed_orders'] else 'no_data'


def _marketplace_listed_prices(caller, notes, **args):
    result = mk.average_listed_prices(**args)
    if any(g['listings'] < 2 for g in result['groups']):
        notes.append('Some averages are based on a single listing.')
    return result, 'complete' if result['groups'] else 'no_data'


def _marketplace_transaction_prices(caller, notes, group_by='category', **args):
    if group_by == 'product' and not caller.is_admin:
        raise ToolError('PERMISSION_DENIED',
                        "Actual sale prices of individual sellers' products are private. "
                        'Use group_by "category", or my_store_transaction_prices for your own shop.')
    result = mk.average_transaction_prices(group_by=group_by, **args)
    suppressed = sum(_suppress_group(g, ('quantity_sold', 'completed_orders', 'avg_transaction_price',
                                         'min_transaction_price', 'max_transaction_price'), caller)
                     for g in result['groups'])
    if suppressed:
        notes.append(f'{suppressed} group(s) hidden because fewer than {_min_sellers()} sellers sold them.')
    if not result['groups']:
        return result, 'no_data'
    return result, 'insufficient' if suppressed == len(result['groups']) else 'complete'


def _marketplace_sales_activity(caller, notes, direction='highest', **args):
    if direction == 'lowest' and not caller.is_admin:
        raise ToolError('PERMISSION_DENIED',
                        "Other sellers' slowest-selling products are private. "
                        'Sellers can use my_store_sales_activity for their own products.')
    result = mk.sales_activity(direction=direction, **args)
    _hide_other_sellers_figures(result['items'], caller, notes)
    return result, _status_for_items(result)


def _marketplace_sales_trend(caller, notes, **args):
    result = mk.sales_trend(**args)
    if not result['series']:
        return result, 'no_data'
    hidden = sum(_suppress_group(p, ('completed_orders', 'revenue', 'quantity_by_unit'), caller)
                 for p in result['series'])
    for key in ('totals', 'previous_period'):
        if result[key]:
            _suppress_group(result[key], ('completed_orders', 'revenue'), caller)
    if hidden:
        notes.append(f'{hidden} period(s) hidden because fewer than {_min_sellers()} sellers sold in them.')
    if not result['totals']['completed_orders'] and not result['totals'].get('suppressed'):
        return result, 'no_data'
    return result, 'insufficient' if result['totals'].get('suppressed') else 'complete'


def _seller_top_products(caller, notes, seller_id, **args):
    from sellers.models import SellerProfile

    if not SellerProfile.objects.filter(id=seller_id, status=SellerProfile.Status.APPROVED).exists():
        raise ToolError('NOT_FOUND', 'That shop was not found.')
    result = mk.top_products(seller_id=seller_id, **args)
    _hide_other_sellers_figures(_rank_items(result), caller, notes)
    return result, _status_for_items(result)


def _require_seller(caller):
    if caller.seller_id is None:
        raise ToolError('PERMISSION_DENIED', 'Store statistics are available to approved sellers only.')
    return caller.seller_id


def _my_store_top_products(caller, notes, **args):
    result = mk.top_products(seller_id=_require_seller(caller), **args)
    return result, _status_for_items(result)


def _my_store_sales_activity(caller, notes, **args):
    result = mk.sales_activity(seller_id=_require_seller(caller), **args)
    return result, _status_for_items(result)


def _my_store_order_counts(caller, notes, **args):
    result = mk.order_counts(seller_id=_require_seller(caller), **args)
    return result, 'complete' if result['completed_orders'] else 'no_data'


def _my_store_transaction_prices(caller, notes, **args):
    result = mk.average_transaction_prices(seller_id=_require_seller(caller), group_by='product', **args)
    return result, 'complete' if result['groups'] else 'no_data'


def _my_store_sales_trend(caller, notes, **args):
    result = mk.sales_trend(seller_id=_require_seller(caller), **args)
    return result, 'complete' if result['totals'] and result['totals']['completed_orders'] else 'no_data'


def _my_purchases(caller, notes, **args):
    counts_args = {k: args[k] for k in ('start_date', 'end_date') if k in args}
    top = mk.top_products(buyer_id=caller.buyer_id, **args)
    counts = mk.order_counts(buyer_id=caller.buyer_id, **counts_args)
    counts.pop('sellers_with_completed_orders', None)
    return {'top_products': top, 'orders': counts}, 'complete' if counts['completed_orders'] else 'no_data'


# ── Registry ──────────────────────────────────────────────────────────────


@dataclass
class Tool:
    name: str
    description: str
    parameters: Dict
    handler: Callable
    access: str  # marketplace | seller_shop | own_store | own_purchases
    requires_seller: bool = False

    def declaration(self) -> Dict:
        return {'name': self.name, 'description': self.description, 'parameters': self.parameters}


def _obj(properties, required=()):
    return {'type': 'object', 'properties': properties, 'required': list(required)}


TOOLS: Dict[str, Tool] = {t.name: t for t in [
    Tool('marketplace_top_products',
         'Best-selling products on BagsakAni from completed orders. Use for "top 10 most sold", '
         '"most sold vegetable" (category="vegetable", limit=1), "best sellers last month" (dates).',
         _obj({'metric': METRIC, 'limit': LIMIT, 'start_date': START, 'end_date': END,
               'category': CATEGORY, 'product_term': TERM}),
         _marketplace_top_products, 'marketplace'),
    Tool('marketplace_top_products_by_category',
         'Best-selling products inside each category.',
         _obj({'metric': METRIC, 'limit_per_category': {'type': 'integer', 'minimum': 1, 'maximum': 10},
               'start_date': START, 'end_date': END}),
         _marketplace_top_by_category, 'marketplace'),
    Tool('marketplace_order_counts',
         'Number of completed orders (and pending/cancelled separately) on BagsakAni.',
         _obj({'start_date': START, 'end_date': END, 'category': CATEGORY}),
         _marketplace_order_counts, 'marketplace'),
    Tool('marketplace_listed_prices',
         'Average, min and max CURRENT listing prices per category or product name, per unit.',
         _obj({'product_term': TERM, 'category': CATEGORY,
               'group_by': {'type': 'string', 'enum': ['category', 'product_name']}}),
         _marketplace_listed_prices, 'marketplace'),
    Tool('marketplace_transaction_prices',
         'Average prices buyers actually paid on completed orders, per category and unit.',
         _obj({'product_term': TERM, 'category': CATEGORY, 'start_date': START, 'end_date': END,
               'group_by': {'type': 'string', 'enum': ['category', 'product']}}),
         _marketplace_transaction_prices, 'marketplace'),
    Tool('marketplace_sales_activity',
         'Currently listed products ranked by number of completed orders (highest activity).',
         _obj({'direction': {'type': 'string', 'enum': ['highest', 'lowest']}, 'limit': LIMIT,
               'start_date': START, 'end_date': END, 'category': CATEGORY}),
         _marketplace_sales_activity, 'marketplace'),
    Tool('marketplace_sales_trend',
         'Completed orders and revenue per day/week/month, with the previous period for comparison.',
         _obj({'granularity': GRANULARITY, 'start_date': START, 'end_date': END,
               'category': CATEGORY, 'product_term': TERM}),
         _marketplace_sales_trend, 'marketplace'),
    Tool('seller_top_products',
         "A shop's best-selling products (ranking only, unless it is the caller's own shop).",
         _obj({'seller_id': {'type': 'integer', 'minimum': 1, 'maximum': 2 ** 31 - 1}, 'metric': METRIC,
               'limit': LIMIT, 'start_date': START, 'end_date': END}, required=['seller_id']),
         _seller_top_products, 'seller_shop'),
    Tool('my_store_top_products',
         "The signed-in seller's own best-selling products with exact figures.",
         _obj({'metric': METRIC, 'limit': LIMIT, 'start_date': START, 'end_date': END,
               'category': CATEGORY, 'product_term': TERM}),
         _my_store_top_products, 'own_store', requires_seller=True),
    Tool('my_store_sales_activity',
         "The signed-in seller's products with the highest or lowest number of completed orders.",
         _obj({'direction': {'type': 'string', 'enum': ['highest', 'lowest']}, 'limit': LIMIT,
               'start_date': START, 'end_date': END, 'category': CATEGORY,
               'min_listing_age_days': {'type': 'integer', 'minimum': 0, 'maximum': 365}}),
         _my_store_sales_activity, 'own_store', requires_seller=True),
    Tool('my_store_order_counts',
         "Completed, pending and cancelled orders for the signed-in seller's shop.",
         _obj({'start_date': START, 'end_date': END}),
         _my_store_order_counts, 'own_store', requires_seller=True),
    Tool('my_store_transaction_prices',
         "Prices buyers actually paid for the signed-in seller's own products.",
         _obj({'product_term': TERM, 'start_date': START, 'end_date': END}),
         _my_store_transaction_prices, 'own_store', requires_seller=True),
    Tool('my_store_sales_trend',
         "The signed-in seller's completed orders and revenue over time.",
         _obj({'granularity': GRANULARITY, 'start_date': START, 'end_date': END, 'product_term': TERM}),
         _my_store_sales_trend, 'own_store', requires_seller=True),
    Tool('my_purchases',
         "The signed-in user's own completed purchases: order counts and most bought products.",
         _obj({'metric': METRIC, 'limit': LIMIT, 'start_date': START, 'end_date': END}),
         _my_purchases, 'own_purchases'),
]}


def tool_declarations(user) -> List[Dict]:
    """Function declarations the LLM may use for this user (seller tools only for approved sellers)."""
    try:
        caller = caller_for(user)
    except ToolError:
        return []
    return [t.declaration() for t in TOOLS.values() if not t.requires_seller or caller.seller_id is not None]


def run_tool(name: str, user, arguments: Optional[Dict] = None) -> Dict:
    """Validates, authorizes and runs one tool. Never raises for expected failures."""
    started = timezone.now()
    try:
        tool = TOOLS.get(name)
        if tool is None:
            raise ToolError('UNKNOWN_TOOL', f'There is no analytics tool named "{name}".')
        caller = caller_for(user)
        if tool.requires_seller and caller.seller_id is None:
            raise ToolError('PERMISSION_DENIED', 'Store statistics are available to approved sellers only.')
        args = _validate(tool.parameters, arguments)
        notes: List[str] = []
        result, data_status = tool.handler(caller, notes, **args)
    except ToolError as exc:
        logger.info('Analytics tool %s refused: %s', name, exc.code)
        return {'tool': name, 'ok': False, 'error': {'code': exc.code, 'message': exc.message}}
    except mk.AnalyticsInputError as exc:
        return {'tool': name, 'ok': False, 'error': {'code': 'INVALID_ARGUMENT', 'message': str(exc)}}
    except Exception:
        logger.exception('Analytics tool %s failed.', name)
        return {'tool': name, 'ok': False,
                'error': {'code': 'UNAVAILABLE', 'message': 'Marketplace statistics are unavailable right now.'}}

    access = 'admin' if caller.is_admin and tool.access in ('marketplace', 'seller_shop') else tool.access
    logger.info('Analytics tool %s ok: user=%s access=%s status=%s %sms', name, caller.user.pk, access,
                data_status, int((timezone.now() - started).total_seconds() * 1000))
    return {
        'tool': name,
        'ok': True,
        'access': access,
        'as_of': timezone.localtime().isoformat(),
        'data_status': data_status,
        'definitions': DEFINITIONS,
        'notes': notes,
        'result': result,
    }
