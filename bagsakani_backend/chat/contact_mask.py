"""
Phone numbers, email addresses and chat-app contacts (Facebook / Messenger,
WhatsApp, Viber, Telegram, Instagram, TikTok links and "FB: ..." handles, and
numbers written out in words) in chat stay hidden until the two people have
one paid order together.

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


CONTACT_HIDDEN = '[contact hidden until an order is paid]'

# Links to chat apps and social profiles: facebook.com/juan, m.me/juan,
# wa.me/63917..., t.me/juan, viber invite links, instagram, tiktok.
_SOCIAL_LINK_RE = re.compile(
    r'(?:https?://)?(?:www\.|web\.|m\.)?'
    r'(?:facebook\.com|fb\.com|fb\.me|m\.me|messenger\.com|wa\.me|(?:api|chat)\.whatsapp\.com|whatsapp\.com'
    r'|(?:invite\.)?viber\.com|vb\.me|t\.me|telegram\.me|instagram\.com|instagr\.am|(?:vm\.)?tiktok\.com)'
    r'(?:/[^\s]*)?',
    re.IGNORECASE,
)
# "FB: Juan Dela Cruz", "IG - juan.farm", "Viber=0917...", "GCash: Juan D."
_APPS = (r'(?:fb|facebook|messenger|ig|insta|instagram|viber|whats\s?app|wa|telegram|tg|tiktok|tik\s?tok'
         r'|gcash|g-cash|maya|paymaya|e-?mail)')
_HANDLE_RE = re.compile(
    r'\b' + _APPS + r'\s*(?:acc(?:oun)?t|name|id|no\.?|number)?\s*[:=]\s*'
    r'@?[\w.\-]+(?:[ \t]+(?![\d])[A-Za-z][\w.\-]*){0,2}',
    re.IGNORECASE,
)
# @juan.farm (not "@ 5pm", not an email: those go first).
_AT_HANDLE_RE = re.compile(r'(?<![\w@])@(?=[\w.]*[A-Za-z])[A-Za-z0-9_.]{3,30}\b')

# Numbers said in words, English, Filipino and Hiligaynon:
# "zero nine one seven one two three ...", "sero siyam isa pito ...".
_DIGIT_WORDS = {
    'zero': 1, 'oh': 1, 'one': 1, 'two': 1, 'three': 1, 'four': 1, 'five': 1, 'six': 1, 'seven': 1,
    'eight': 1, 'nine': 1,
    'sero': 1, 'isa': 1, 'dalawa': 1, 'tatlo': 1, 'apat': 1, 'lima': 1, 'anim': 1, 'pito': 1, 'walo': 1,
    'siyam': 1, 'syam': 1,
    'duha': 1, 'anom': 1,
}
_WORD = r'(?:' + '|'.join(sorted(_DIGIT_WORDS, key=len, reverse=True)) + r')'
_NUMBER_WORDS_RE = re.compile(
    r'\b(?:' + _WORD + r'|\d+)(?:[\s,\-]+(?:' + _WORD + r'|\d+)){3,}\b', re.IGNORECASE)


def _number_words(match):
    tokens = re.findall(r'[A-Za-z]+|\d+', match.group(0))
    words = sum(1 for t in tokens if not t.isdigit())
    digits = sum(len(t) if t.isdigit() else 1 for t in tokens)
    # Seven or more digits, at least three said as words (plain digits are the phone rule's job).
    return CONTACT_HIDDEN if digits >= 7 and words >= 3 else match.group(0)


def find_kinds(text):
    """Which kinds of contact detail ``text`` holds: a subset of phone, email, social, number_words."""
    kinds = set()
    if not text:
        return kinds
    if _EMAIL_RE.search(text):
        kinds.add('email')
    rest = _EMAIL_RE.sub(' ', text)
    if _SOCIAL_LINK_RE.search(rest) or _HANDLE_RE.search(rest) or _AT_HANDLE_RE.search(rest):
        kinds.add('social')
    rest = _AT_HANDLE_RE.sub(' ', _HANDLE_RE.sub(' ', _SOCIAL_LINK_RE.sub(' ', rest)))
    if _PHONE_RE.search(rest):
        kinds.add('phone')
    if _NUMBER_WORDS_RE.sub(_number_words, rest) != rest:
        kinds.add('number_words')
    return kinds


def mask_contacts(text):
    """The text with every phone number, email and chat-app contact replaced by a short notice."""
    if not text:
        return text
    text = _EMAIL_RE.sub(EMAIL_HIDDEN, text)
    text = _SOCIAL_LINK_RE.sub(CONTACT_HIDDEN, text)
    text = _HANDLE_RE.sub(CONTACT_HIDDEN, text)
    text = _AT_HANDLE_RE.sub(CONTACT_HIDDEN, text)
    text = _PHONE_RE.sub(PHONE_HIDDEN, text)
    return _NUMBER_WORDS_RE.sub(_number_words, text)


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


CONTACT_WARNING = 'For your safety, contact details show after the first paid order.'


def record_attempts(message):
    """
    After a message is saved: if it holds contact details the other person
    cannot see yet, keep one ContactShareAttempt per kind (no text) and return
    the warning for the sender; else ''. Never blocks the message.
    """
    from .models import ContactShareAttempt

    kinds = find_kinds(message.content)
    if not kinds or contacts_visible(message.conversation):
        return ''
    ContactShareAttempt.objects.bulk_create([
        ContactShareAttempt(user_id=message.sender_id, conversation_id=message.conversation_id, kind=k)
        for k in sorted(kinds)
    ])
    return CONTACT_WARNING


def shown_text(message, viewer=None, cache=None):
    """What ``viewer`` sees of ``message.content``."""
    text = message.content
    if not text or (viewer is not None and getattr(viewer, 'is_staff', False)):
        return text
    if contacts_visible(message.conversation, cache):
        return text
    return mask_contacts(text)
