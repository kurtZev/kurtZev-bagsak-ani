"""
Text of Seller Agreement v2.0, seeded by migration 0003.

v1.0 said BagsakAni charged sellers 0% and earned from subscription plans.
From v2.0 BagsakAni charges a fee on each sale instead (no subscription is
needed), holds online payments until the buyer receives the order, and
hides phone numbers in chat until an order is paid.

The fee numbers are filled in from Market settings once, when the version is
seeded; after that the stored text never changes (a published agreement is
frozen, see models.SellerAgreement). A later change of the numbers needs a
new version.
"""
from decimal import Decimal

VERSION = '2.0'
EFFECTIVE_DATE = '2026-12-10'
TITLE = 'BagsakAni Seller Agreement'
SUMMARY = (
    'BagsakAni now charges a fee on each sale ({seller}%, or {suki}% when the buyer is your suki) '
    'instead of subscription plans; online payments are held until the buyer receives the order; '
    'phone numbers in chat show after the first paid order; {own_vehicle_summary}; '
    'open riders pay {rider}% of their fare.'
)

DEFAULTS = {
    'seller': Decimal('5.00'),
    'suki': Decimal('3.00'),
    'suki_orders': 3,
    'rider': Decimal('10.00'),
    'complaint_hours': 24,
    'own_vehicle': Decimal('0.00'),
}


def pct(value):
    return f'{Decimal(str(value)).normalize():f}'


def numbers_from(cfg=None):
    """The numbers in the text, from a MarketSettings row (or the defaults)."""
    if cfg is None:
        return {k: (pct(v) if isinstance(v, Decimal) else v) for k, v in DEFAULTS.items()}
    # getattr: the seeding migration's historical model may predate this field.
    own = getattr(cfg, 'own_vehicle_delivery_commission_percent', None)
    return {
        'own_vehicle': pct(DEFAULTS['own_vehicle'] if own is None else own),
        'seller': pct(cfg.seller_commission_percent),
        'suki': pct(min(cfg.suki_commission_percent, cfg.seller_commission_percent)),
        'suki_orders': cfg.suki_min_completed_orders,
        'rider': pct(cfg.rider_commission_percent),
        'complaint_hours': cfg.complaint_window_hours,
    }


def _intro(replaces):
    if replaces:
        return (f'This version replaces version {replaces}. What changed: the fee numbers were updated. '
                'Please read sections 4 and 5 again.')
    return ('This version replaces version 1.0. What changed: BagsakAni now charges a fee on each sale instead of '
            'subscription plans, online payments are held by BagsakAni until the buyer receives the order, and '
            'phone numbers in chat are hidden until an order is paid.')


def _own_vehicle_free(n):
    return Decimal(n['own_vehicle']) == 0


def own_vehicle_summary(n):
    if _own_vehicle_free(n):
        return 'no fee on the delivery fare when you deliver with your own vehicle (the sale fee still applies)'
    return (f"a {n['own_vehicle']}% fee on the delivery fare when you deliver with your own vehicle "
            '(on top of the sale fee)')


def own_vehicle_line(n):
    if _own_vehicle_free(n):
        return ('- You may deliver with your own vehicle. BagsakAni charges no fee on the delivery fare for '
                'these deliveries. The fee on the sale in section 4 still applies to the goods.')
    return (f"- You may deliver with your own vehicle. BagsakAni charges {n['own_vehicle']}% of the delivery fare "
            'for these deliveries, shown in pesos before you book and listed in your account. '
            'The fee on the sale in section 4 also applies to the goods.')


def summary(numbers):
    text = SUMMARY.format(own_vehicle_summary=own_vehicle_summary(numbers), **numbers)
    if not numbers.get('suki_orders'):
        # One fee for every sale (owner 2026-12-09: keep the money simple).
        text = text.replace(f" ({numbers['seller']}%, or {numbers['suki']}% when the buyer is your suki)",
                            f" ({numbers['seller']}% on every sale)")
    return text


def content(numbers, replaces=None):
    """The full text. ``replaces``: for a 2.x draft made after Market settings changed."""
    n = numbers
    if n['suki_orders']:
        suki_line = (
            f"- When the same buyer has finished {n['suki_orders']} or more orders with you, that buyer is your suki "
            f"and the fee on their next orders is {n['suki']}% instead of {n['seller']}%. BagsakAni counts this for "
            "you; the order shows \"Suki order\" when it applies."
        )
    else:
        suki_line = '- There is no lower suki fee at this time.'
    return f"""This agreement explains what BagsakAni expects from you as a seller and what you can expect from BagsakAni. Please read all of it. You must accept it before you can list products or handle orders.

{_intro(replaces)}

Items marked [FOR ADMIN TO SET] are policies BagsakAni has not decided yet. Until BagsakAni announces them, nothing in those items is charged or enforced.

## 1. Your responsibilities and accurate product information
- Describe every product honestly: name, photos, quantity, unit (for example kg or piece), freshness, and price.
- Use photos of the actual product you are selling.
- Keep your shop name, contact number and address correct and up to date.
- You are responsible for everything you post in your shop.

## 2. Product quality, availability and order fulfilment
- Only list products you actually have, or can harvest by the date you show for a pre-order.
- Mark a product unavailable as soon as it runs out.
- Prepare, hand over or deliver each order the way you agreed with the buyer (meet-up, store pickup or delivery).
- Update the order status in the app honestly (To Ship, To Receive, Completed).

## 3. Pricing, transaction records and accurate sales reporting
- The price shown in the app is the price the buyer pays. Do not ask for more after the order is placed.
- Every sale must go through a BagsakAni order so it is recorded correctly.
- Do not mark an order Completed unless the buyer really received it and paid for it.

## 4. BagsakAni fee, deductions and payouts
- BagsakAni charges a fee of {n['seller']}% of the product price on each sale. It applies to every sale however the goods reach the buyer: pickup, a BagsakAni Delivery rider, or your own vehicle. You do not need a subscription to sell.
{suki_line}
- The fee is fixed on each order when it is made and shown in pesos ("You receive ₱..."). A later change of the fee never changes an order already made.
- The fee is on the product price only. The delivery fee is not part of it.
- Cash sales: the buyer pays you in full, and the fee is added to your BagsakAni balance for you to settle.
- Online payments (QR Ph, GCash, Maya): BagsakAni holds the buyer's money and releases your share, after the fee, when the buyer receives the order, or when {n['complaint_hours']} hours pass without a problem report.
- Every fee and deduction is listed in your Statement of Account.
- Payout schedule and method for money BagsakAni holds for you: [FOR ADMIN TO SET].

## 5. Delivery
{own_vehicle_line(n)}
- If you use a BagsakAni Delivery open rider, the delivery fee goes to the rider, and the rider pays BagsakAni Delivery {n['rider']}% of the fare. This is not taken from your sale.
- Riders take a photo of the goods at pickup and at hand-over. You and the buyer can see these photos on the order.

## 6. Weekly Statement of Account
- Every week runs from Monday 12:00 AM to Sunday 11:59:59 PM, Philippine time.
- After each week ends, BagsakAni automatically prepares a Statement of Account for every seller who had completed sales or adjustments that week.
- Each statement shows its statement number, the week covered, your completed sales, gross sales, the BagsakAni fee and its rate, other deductions (if any), net earnings and its status: Pending, Finalized or Paid.
- You can view every statement and download it as a PDF from Seller Dashboard > Statement of Account.
- If you think a statement is wrong, contact BagsakAni support.

## 7. Refunds, cancellations, disputes and adjustments
- Cancelled, failed or unpaid orders are not counted as sales, and no fee is charged on them.
- If the buyer reports a problem with an online order within {n['complaint_hours']} hours of receiving it, BagsakAni holds the money until the report is decided. If part is refunded, the fee is charged only on what you keep.
- A finalized statement is never changed. If a sale is refunded, cancelled or corrected after its statement was finalized, the change appears as an adjustment in your next statement.
- Disputes that you and the buyer cannot settle can be brought to BagsakAni support. Dispute handling timelines: [FOR ADMIN TO SET].

## 8. Keep deals in the app
- When you meet a buyer through BagsakAni, keep the order, payment and delivery in the app. Deals made outside the app are not protected: BagsakAni cannot hold the payment, help with a dispute, or refund anyone.
- To help with this, phone numbers and email addresses typed in chat are hidden until you and the buyer have one paid order.
- Accounts that repeatedly move BagsakAni deals outside the app to avoid fees may be limited or closed.

## 9. Prohibited products, fraud and account misuse
- Do not list anything in the Prohibited Items section of the BagsakAni Policies, or anything illegal under Philippine law.
- Agricultural products must follow the rules that apply to them, including pesticide and food-safety rules.
- Do not create fake orders, fake reviews, or fake completed sales, including fake orders to become someone's suki.
- Do not use another person's account or let someone else use yours.

## 10. Privacy and customer information
- Use a buyer's name, phone number, address and location only to complete their order.
- Do not share buyer information with anyone, and do not use it for marketing without the buyer's permission.
- Follow the Philippine Data Privacy Act of 2012 (Republic Act No. 10173) and the BagsakAni Privacy Policy.

## 11. Suspension or termination
- BagsakAni may hide listings, suspend selling, or close a seller account that breaks this agreement or the BagsakAni Policies.
- BagsakAni will tell you the reason, unless the law or an investigation prevents it.
- Specific penalties for each type of violation: [FOR ADMIN TO SET].

## 12. Updates to this agreement
- When this agreement changes, BagsakAni will show a new version number and effective date.
- If the change affects your obligations, you will be asked to read and accept the new version in the app before you can continue selling.
- Earlier versions and your earlier acceptances are kept on record.

By ticking "I have read and agree to the BagsakAni Seller Agreement." and tapping Accept, you agree to follow this agreement."""
