"""
Notification text in the recipient's app language (English, Filipino or
Hiligaynon).

The Flutter app saves the language chosen in Settings → Language to
``NotificationPreference.language``. Every template below has an English
version, which is used for any user who never chose a language (older app
versions) and as the fallback for a missing translation.

Usage::

    title, body = notification_text(user, 'order_cancelled', number='BA-1001')
"""

ENGLISH = 'en'
SUPPORTED = ('en', 'fil', 'hil')

# key -> language -> (title, body). Bodies use str.format placeholders.
TEMPLATES = {
    'new_order': {
        'en': ('New Order Received! 🌾', 'New order #{number} received for {items}.'),
        'fil': ('May Bagong Order! 🌾', 'Bagong order #{number} para sa {items}.'),
        'hil': ('May Bag-o nga Order! 🌾', 'Bag-o nga order #{number} para sa {items}.'),
    },
    'more_items': {
        'en': ('', '{items} and {count} more items'),
        'fil': ('', '{items} at {count} pang item'),
        'hil': ('', '{items} kag {count} pa ka item'),
    },
    'order_preorder': {
        'en': ('Pre-order Placed 🌱', "Your pre-order #{number} for {product} is reserved. We'll let you know when it is harvested."),
        'fil': ('Nailagay ang Pre-order 🌱', 'Nakareserba ang iyong pre-order #{number} para sa {product}. Aabisuhan ka namin kapag naani na ito.'),
        'hil': ('Nabutang ang Pre-order 🌱', 'Nakareserba ang imo pre-order #{number} para sa {product}. Pahibaloon ka namon kon naani na ini.'),
    },
    'order_to_pay': {
        'en': ('Order Awaiting Payment', 'Your order #{number} is awaiting payment.'),
        'fil': ('Naghihintay ng Bayad ang Order', 'Naghihintay ng bayad ang iyong order #{number}.'),
        'hil': ('Nagahulat sang Bayad ang Order', 'Nagahulat sang bayad ang imo order #{number}.'),
    },
    'order_confirmed': {
        'en': ('Order Confirmed! 🛒', 'Farmer has confirmed your order #{number} for {product}!'),
        'fil': ('Kumpirmado ang Order! 🛒', 'Kinumpirma ng magsasaka ang iyong order #{number} para sa {product}!'),
        'hil': ('Kumpirmado ang Order! 🛒', 'Ginkumpirma sang mangunguma ang imo order #{number} para sa {product}!'),
    },
    'order_harvested': {
        'en': ('Produce Harvested! 🌾', 'Your fresh {product} has been harvested!'),
        'fil': ('Naani na! 🌾', 'Naani na ang iyong sariwang {product}!'),
        'hil': ('Naani na! 🌾', 'Naani na ang imo presko nga {product}!'),
    },
    'order_shipped': {
        'en': ('Order Shipped! 🚚', 'Your fresh {product} from order #{number} has been shipped and is on the way!'),
        'fil': ('Naipadala na ang Order! 🚚', 'Naipadala na ang iyong sariwang {product} mula sa order #{number} at papunta na!'),
        'hil': ('Napadala na ang Order! 🚚', 'Napadala na ang imo presko nga {product} halin sa order #{number} kag padulong na!'),
    },
    'order_delivered': {
        'en': ('Order Delivered! 📦', 'Your order #{number} has been delivered. Thank you for supporting local farmers!'),
        'fil': ('Naihatid na ang Order! 📦', 'Naihatid na ang iyong order #{number}. Salamat sa pagsuporta sa mga lokal na magsasaka!'),
        'hil': ('Naihatod na ang Order! 📦', 'Naihatod na ang imo order #{number}. Salamat sa pagsuporta sa mga lokal nga mangunguma!'),
    },
    'order_cancelled': {
        'en': ('Order Cancelled', 'Order #{number} has been cancelled.'),
        'fil': ('Kinansela ang Order', 'Kinansela ang order #{number}.'),
        'hil': ('Gin-kansela ang Order', 'Gin-kansela ang order #{number}.'),
    },
    'chat_message': {
        'en': ('{sender}', 'New message: {snippet}'),
        'fil': ('{sender}', 'Bagong mensahe: {snippet}'),
        'hil': ('{sender}', 'Bag-o nga mensahe: {snippet}'),
    },
    'chat_attachment': {
        'en': ('', 'Sent an attachment'),
        'fil': ('', 'Nagpadala ng attachment'),
        'hil': ('', 'Nagpadala sang attachment'),
    },
    'subscription_renews_tomorrow': {
        'en': ('Subscription Renews Tomorrow! ⏳', 'Your {plan} subscription renews tomorrow.'),
        'fil': ('Magre-renew Bukas ang Subscription! ⏳', 'Magre-renew bukas ang iyong {plan} subscription.'),
        'hil': ('Mag-renew Buwas ang Subscription! ⏳', 'Mag-renew buwas ang imo {plan} subscription.'),
    },
    'subscription_renews_in_days': {
        'en': ('Subscription Renews in {days} Days', 'Your {plan} subscription renews in {days} days.'),
        'fil': ('Magre-renew ang Subscription sa {days} Araw', 'Magre-renew ang iyong {plan} subscription sa loob ng {days} araw.'),
        'hil': ('Mag-renew ang Subscription sa {days} ka Adlaw', 'Mag-renew ang imo {plan} subscription sa sulod sang {days} ka adlaw.'),
    },
    'subscription_expired': {
        'en': ('Subscription Expired', 'Your {plan} subscription has expired. Upgrade to keep premium seller benefits.'),
        'fil': ('Nag-expire ang Subscription', 'Nag-expire na ang iyong {plan} subscription. Mag-upgrade para mapanatili ang mga premium na benepisyo ng nagtitinda.'),
        'hil': ('Nag-expire ang Subscription', 'Nag-expire na ang imo {plan} subscription. Mag-upgrade para mapabilin ang mga premium nga benepisyo sang manugbaligya.'),
    },
    'new_review': {
        'en': ('New Buyer Review', 'You received a {rating}-star review from a buyer. {stars}'),
        'fil': ('Bagong Review mula sa Mamimili', 'Nakatanggap ka ng {rating}-star na review mula sa isang mamimili. {stars}'),
        'hil': ('Bag-o nga Review halin sa Manugbakal', 'Nakabaton ka sang {rating}-star nga review halin sa isa ka manugbakal. {stars}'),
    },
}


def user_language(user) -> str:
    """The recipient's saved app language, or English."""
    try:
        pref = getattr(user, 'notification_preference', None)
        lang = getattr(pref, 'language', None) or ENGLISH
    except Exception:  # A missing preference row must never block a notification.
        lang = ENGLISH
    return lang if lang in SUPPORTED else ENGLISH


def notification_text(user, key: str, **values):
    """``(title, body)`` for template ``key`` in ``user``'s language."""
    versions = TEMPLATES[key]
    title, body = versions.get(user_language(user)) or versions[ENGLISH]
    try:
        return title.format(**values), body.format(**values)
    except (KeyError, IndexError):
        title, body = versions[ENGLISH]
        return title.format(**values), body.format(**values)
