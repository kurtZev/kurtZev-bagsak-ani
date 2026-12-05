"""
The complete list of backend functions the assistant may call.

Nothing outside this registry is reachable from the model: there is no SQL,
no ORM access and no generic "call any function" path. Each tool has
  * a category (used by the router to check the plan against the intent),
  * a JSON schema; arguments are validated before the call and unknown
    arguments are rejected,
  * an availability check based on the authenticated user (decided here,
    never by the model),
  * a runner that receives the authenticated user from the request and
    enforces permissions again inside the service it calls.
Every runner returns a JSON-safe dict with `ok` and `data_status`.
"""
from __future__ import annotations

import logging
from dataclasses import dataclass
from typing import Callable, Dict, List

from analytics import ai_tools as analytics_tools

from . import data_tools

logger = logging.getLogger(__name__)

RAG = 'rag'
ANALYTICS = 'analytics'
PRODUCT_SEARCH = 'product_search'
SELLER_DISCOVERY = 'seller_discovery'
MY_ORDERS = 'my_orders'
CATEGORIES = (RAG, ANALYTICS, PRODUCT_SEARCH, SELLER_DISCOVERY, MY_ORDERS)


@dataclass
class AssistantTool:
    name: str
    category: str
    description: str
    parameters: Dict
    runner: Callable[[object, Dict], Dict]
    available: Callable[[object], bool] = lambda user: bool(user and user.is_authenticated)

    def declaration(self) -> Dict:
        return {'name': self.name, 'category': self.category, 'description': self.description,
                'parameters': self.parameters}


def _is_approved_seller(user) -> bool:
    profile = getattr(user, 'seller_profile', None) if user is not None and hasattr(user, 'seller_profile') else None
    return bool(user and user.is_authenticated and profile is not None and profile.is_approved)


def _run_validated(func_name, schema):
    def runner(user, arguments):
        try:
            args = analytics_tools.validate_arguments(schema, arguments)
        except analytics_tools.ToolError as exc:
            return {'ok': False, 'error': {'code': exc.code, 'message': exc.message}}
        result = getattr(data_tools, func_name)(user, **args)
        if result.get('data_status') == 'permission_denied':
            return {'ok': False, 'error': {'code': 'PERMISSION_DENIED',
                                           'message': 'That information is not available to your account.'}}
        return dict(result, ok=True)
    return runner


HELP_DOCS_SCHEMA = {
    'type': 'object',
    'properties': {
        'question': {'type': 'string', 'maxLength': 500,
                     'description': 'The documentation question, rephrased to stand alone.'},
        'category': {'type': 'string', 'maxLength': 100},
    },
    'required': ['question'],
}


def _help_docs(user, arguments):
    from knowledge_base.answering import RAGError, answer_for_user

    try:
        args = analytics_tools.validate_arguments(HELP_DOCS_SCHEMA, arguments)
    except analytics_tools.ToolError as exc:
        return {'ok': False, 'error': {'code': exc.code, 'message': exc.message}}
    try:
        result = answer_for_user(user, args['question'], category=args.get('category'))
    except RAGError as exc:
        return {'ok': False, 'error': {'code': exc.code, 'message': exc.user_message}}
    payload = result.to_dict()
    payload['data_status'] = 'complete' if result.status != 'not_found' else 'no_data'
    return dict(payload, ok=True)


def _analytics_runner(name):
    def runner(user, arguments):
        result = analytics_tools.run_tool(name, user, arguments)
        if result.get('ok'):
            result.setdefault('data_status', 'complete')
        return result
    return runner


def _registry() -> Dict[str, AssistantTool]:
    tools = [
        AssistantTool('help_docs', RAG,
                      'BagsakAni help documentation and policies: how the app works, payments, delivery, '
                      'meet-up, cancellations, reviews, subscriptions, seller rules, Bagsak Presyo.',
                      HELP_DOCS_SCHEMA, _help_docs),
        AssistantTool('search_products', PRODUCT_SEARCH,
                      'Find products currently for sale and their current prices, stock, location and '
                      'Bagsak Presyo deals. Use for "where can I buy", "cheapest", "available now".',
                      data_tools.SEARCH_PRODUCTS_SCHEMA,
                      _run_validated('search_products', data_tools.SEARCH_PRODUCTS_SCHEMA)),
        AssistantTool('find_sellers', SELLER_DISCOVERY,
                      'Find approved shops/farmers by name, produce, place, delivery and opening hours, '
                      'with ratings.',
                      data_tools.FIND_SELLERS_SCHEMA,
                      _run_validated('find_sellers', data_tools.FIND_SELLERS_SCHEMA)),
        AssistantTool('my_orders', MY_ORDERS,
                      "The signed-in user's OWN orders as a buyer: status, items, tracking. Never other users.",
                      data_tools.MY_ORDERS_SCHEMA,
                      _run_validated('my_orders', data_tools.MY_ORDERS_SCHEMA)),
        AssistantTool('my_received_orders', MY_ORDERS,
                      "Orders received by the signed-in seller's OWN shop (no buyer details).",
                      data_tools.MY_RECEIVED_ORDERS_SCHEMA,
                      _run_validated('my_received_orders', data_tools.MY_RECEIVED_ORDERS_SCHEMA),
                      available=_is_approved_seller),
    ]
    for tool in analytics_tools.TOOLS.values():
        tools.append(AssistantTool(
            tool.name, ANALYTICS, tool.description, tool.parameters, _analytics_runner(tool.name),
            available=_is_approved_seller if tool.requires_seller else
            (lambda user: bool(user and user.is_authenticated)),
        ))
    return {t.name: t for t in tools}


TOOLS: Dict[str, AssistantTool] = _registry()


def available_tools(user) -> List[AssistantTool]:
    return [t for t in TOOLS.values() if t.available(user)]


def run(name: str, user, arguments: Dict) -> Dict:
    """Runs one approved tool for the authenticated user. Never raises for expected failures."""
    tool = TOOLS.get(name)
    if tool is None:
        return {'ok': False, 'error': {'code': 'UNKNOWN_TOOL', 'message': 'That capability does not exist.'}}
    if not tool.available(user):
        return {'ok': False, 'error': {'code': 'PERMISSION_DENIED',
                                       'message': 'That information is not available to your account.'}}
    if not isinstance(arguments, dict):
        return {'ok': False, 'error': {'code': 'INVALID_ARGUMENT', 'message': 'Arguments must be an object.'}}
    try:
        return tool.runner(user, arguments)
    except Exception:
        logger.exception('Assistant tool %s failed.', name)
        return {'ok': False, 'error': {'code': 'UNAVAILABLE', 'message': 'That information is unavailable right now.'}}
