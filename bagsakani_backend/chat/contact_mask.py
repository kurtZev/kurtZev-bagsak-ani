"""
Phone numbers and email addresses in chat stay hidden until the two people
have one paid order together.

Why: a buyer and a farmer who swap numbers before any order is paid can
take the deal outside BagsakAni, where nobody protects the buyer's money or
the farmer's goods (Terms, "Keep deals in the app").

The message is stored exactly as typed. Only what is SHOWN is masked, on
every read path: the REST message list, the conversation list preview, the
WebSocket broadcast and the push notification. Staff in the Django admin see
the original.

Paid order between the two (either one the buyer, the other the farm):
  * an online order whose money reached BagsakAni (escrow PAID_HELD,
    RELEASED or PARTLY_REFUNDED), or
  * any order that was completed (a cash order is paid at hand-over).
A fully refunded order does not unlock.
"""
import re

PHONE_HIDDEN = '[number hidden until an order is paid]'
EMAIL_HIDDEN = '[email hidden until an order is paid]'

# Between two digits of a number people put spaces, dots, dashes, slashes or
# brackets: "0917 123 4567", "0917-123-4567", "(033) 320 1234", "0 9 1 7 ...".
_SEP = r'[\s.\-/()]{0,3}'
_D = r'\d'


def _digits(n):
    return ''.join([_D if i == 0 else _SEP + _D for i in range(n)])


# Mobile with its 0 / 63 / +63 in front: 09XX XXX XXXX, +63 9XX XXX XXXX,
# 639XXXXXXXXX, (+63) 917-..., even one digit at a time "0 9 1 7 ...".
_MOBILE = r'(?:\(\s*)?(?:\+\s*)?(?:63|0)\s*\)?' + _SEP + r'9' + _SEP + _digits(9)
# Mobile without the 0: only the usual shapes 9171234567 / 917 123 4567, so a
# list of quantities ("9000 1500 200") is not taken for a number.
_MOBILE_BARE = r'9\d{2}[\s.\-]?\d{3}[\s.\-]?\d{4}'
# Landline with area code: (033) 320 1234, 033-320-1234, +63 33 320 1234,
# 02 8123 4567 (Metro Manila has eight digits after the area code). A bare
# seven-digit local number (320-1234) is NOT masked: it looks the same as a
# price range "250-1000".
_LANDLINE = (
    r'(?:\(\s*)?(?:\+\s*63|0)' + _SEP + r'[2-8]\d?\s*\)?' + _SEP + r'(?:' + _digits(8) + r'|' + _digits(7) + r')'
)

_PHONE_RE = re.compile(
    r'(?<![\d₱,])(?<!\d\.)(?:' + _MOBILE + r'|' + _MOBILE_BARE + r'|' + _LANDLINE + r')(?!\d|[.,]\d)'
)

_PROVIDERS = r'(?:gmail|yahoo|ymail|outlook|hotmail|icloud|live)'
_EMAIL_RE = re.compile(
    # juan.dela.cruz@gmail.com
    r'[\w.%+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}'
    # juan (at) gmail (dot) com, juan [at] gmail.com
    r'|[\w.%+\-]+\s*[(\[]\s*at\s*[)\]]\s*[A-Za-z0-9\-]+(?:\s*(?:\.|[(\[]\s*dot\s*[)\]])\s*[A-Za-z]{2,})+'
    # juan at gmail dot com, juan at gmail.com
    r'|[\w.%+\-]+\s+at\s+' + _PROVIDERS + r'\s*(?:\.|\s+dot\s+)\s*com\b',
    re.IGNORECASE,
)


def mask_contacts(text):
    """The text with every phone number and email replaced by a short notice."""
    if not text:
        return text
    text = _EMAIL_RE.sub(EMAIL_HIDDEN, text)
    return _PHONE_RE.sub(PHONE_HIDDEN, text)


def has_contacts(text):
    return bool(text) and mask_contacts(text) != text


def paid_order_between(user_a_id, user_b_id):
    """True once these two people have one paid order together, in either direction."""
    from django.db.models import Q

    from orders.models import Order

    if not user_a_id or not user_b_id:
        return False
    paid = Q(status=Order.Status.COMPLETED) | Q(escrow__state__in=('PAID_HELD', 'RELEASED', 'PARTLY_REFUNDED'))
    pair = (Q(user_id=user_a_id, items__seller__user_id=user_b_id)
            | Q(user_id=user_b_id, items__seller__user_id=user_a_id))
    return (Order.objects.filter(pair).filter(paid)
            .exclude(escrow__state='REFUNDED').exists())


def contacts_visible(conversation, cache=None):
    """Whether numbers show in this conversation. ``cache`` is a dict reused within one request."""
    key = (conversation.buyer_id, conversation.farmer_id)
    if cache is not None and key in cache:
        return cache[key]
    visible = paid_order_between(conversation.buyer_id, conversation.farmer_id)
    if cache is not None:
        cache[key] = visible
    return visible


def shown_text(message, viewer=None, cache=None):
    """What ``viewer`` sees of ``message.content``."""
    text = message.content
    if not text or (viewer is not None and getattr(viewer, 'is_staff', False)):
        return text
    if contacts_visible(message.conversation, cache):
        return text
    return mask_contacts(text)
