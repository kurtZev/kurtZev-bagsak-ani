"""
Held money (escrow), buyer trust levels, no-shows, disputes and abuse
signals. PayMongo is never called: the client is mocked, and webhooks are
signed here with the test secret exactly as PayMongo signs them.
"""
import hashlib
import hmac
import json
import time
from datetime import timedelta
from decimal import Decimal
from io import BytesIO
from unittest import mock

from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase, override_settings
from django.utils import timezone
from PIL import Image
from rest_framework.test import APIClient

from market.models import (
    AbuseSignal, BuyerProfile, DeviceSighting, MarketSettings, NoShowEvent, ReliabilityEvent, SellerBalanceEntry,
    SellerPause,
)
from market.testing import HERE, commodity, product, seller, user
from orders.models import Order

from . import client as pm
from . import services
from .models import Dispute, OrderEscrow, Payment, Refund, WebhookEvent

SECRET = 'whsk_test_secret'
ONLINE = dict(PAYMONGO_SECRET_KEY='sk_test_123', PAYMONGO_WEBHOOK_SECRET=SECRET)


def api(u):
    c = APIClient()
    c.force_authenticate(u)
    return c


def photo():
    buf = BytesIO()
    Image.new('RGB', (40, 40), (200, 30, 30)).save(buf, format='JPEG')
    return SimpleUploadedFile('bad.jpg', buf.getvalue(), content_type='image/jpeg')


def sign(raw, secret=SECRET, t=None):
    t = t or int(time.time())
    sig = hmac.new(secret.encode(), f'{t}.{raw}'.encode(), hashlib.sha256).hexdigest()
    return f't={t},te={sig},li='


def paid_event(payment, event_id='evt_1', amount=None):
    resource = {'id': payment.checkout_id, 'type': 'checkout_session', 'attributes': {
        'reference_number': payment.reference, 'payment_method_used': 'gcash',
        'metadata': {'payment_ref': payment.reference},
        'payments': [{'id': f'pay_{payment.pk}', 'attributes': {
            'status': 'paid', 'amount': amount if amount is not None else pm.centavos(payment.amount),
            'source': {'type': 'gcash'}}}],
    }}
    return {'data': {'id': event_id, 'type': 'event', 'attributes': {
        'type': 'checkout_session.payment.paid', 'livemode': False, 'data': resource}}}


class FakePayMongo:
    def __init__(self):
        self.sessions = 0
        self.refunds = []

    def create_checkout(self, **kw):
        self.sessions += 1
        return {'id': f'cs_{self.sessions}', 'checkout_url': f'https://checkout.paymongo.com/cs_{self.sessions}'}

    def refund(self, **kw):
        self.refunds.append(kw)
        return {'id': f'ref_{len(self.refunds)}', 'attributes': {'status': 'pending'}}

    def get_checkout(self, checkout_id):
        return {'id': checkout_id, 'attributes': {'payments': []}}


class Base(TestCase):

    def setUp(self):
        from market.testing import use_rates_of_2026_11

        use_rates_of_2026_11()
        self.tomato = commodity()
        self.farmer = seller('farm@e.test')
        self.p = product(self.farmer, self.tomato, qty='100', price='100.00')
        self.buyer = user('buyer@e.test', name='Buyer')
        self.fake = FakePayMongo()
        for name in ('create_checkout', 'refund', 'get_checkout'):
            patcher = mock.patch.object(pm, name, getattr(self.fake, name))
            patcher.start()
            self.addCleanup(patcher.stop)

    def order(self, qty='2', method='ONLINE', who=None, **extra):
        body = {'items': [{'product_id': self.p.pk, 'quantity': qty}], 'transaction_method': 'PICKUP',
                'payment_method': method, **extra}
        return api(who or self.buyer).post('/api/orders/', body, format='json')

    def webhook(self, body, header=None):
        raw = json.dumps(body)
        return self.client.post('/api/payments/webhook/', data=raw, content_type='application/json',
                                HTTP_PAYMONGO_SIGNATURE=header if header is not None else sign(raw))

    def pay(self, order_id, event_id='evt_1'):
        p = Payment.objects.get(order_id=order_id, purpose=Payment.Purpose.ORDER)
        r = self.webhook(paid_event(p, event_id))
        self.assertEqual(r.status_code, 200, r.content)
        return p


@override_settings(PAYMONGO_SECRET_KEY='', PAYMONGO_WEBHOOK_SECRET='')
class OnlineOffTests(Base):

    def test_methods_say_not_available_and_online_orders_are_refused(self):
        r = api(self.buyer).get('/api/payments/methods/')
        self.assertEqual(r.status_code, 200)
        self.assertFalse(r.data['online_available'])
        self.assertEqual([m['code'] for m in r.data['methods']], ['COD'])
        self.assertEqual(r.data['online_message'], 'Online payment is not available yet.')
        r = self.order(method='ONLINE')
        self.assertEqual(r.status_code, 400)
        self.assertIn('not available yet', str(r.data['payment_method']))

    def test_old_gcash_flag_is_still_refused(self):
        self.assertEqual(self.order(method='GCASH').status_code, 400)

    def test_webhook_without_secret_is_refused(self):
        self.assertEqual(self.webhook({'data': {}}, header='t=1,te=x').status_code, 401)


@override_settings(**ONLINE)
class EscrowFlowTests(Base):

    def test_online_order_waits_for_paymongo_then_is_held_and_released_on_receipt(self):
        r = self.order(qty='2')
        self.assertEqual(r.status_code, 201, r.data)
        order = Order.objects.get(pk=r.data['order']['id'])
        self.assertEqual(order.status, Order.Status.TO_PAY)
        self.assertTrue(r.data['payment']['checkout_url'].startswith('https://checkout.paymongo.com/'))
        self.assertEqual(r.data['order']['money']['state'], 'PENDING')
        self.assertEqual(r.data['order']['money']['amount_due'], '200.00')
        # Nothing the phone or the farmer sends marks it paid.
        r2 = api(self.farmer.user).patch(f'/api/orders/seller/{order.pk}/status/', {'status': 'TO_SHIP'}, format='json')
        self.assertEqual(r2.status_code, 400)
        self.assertEqual(api(self.buyer).post(f'/api/orders/{order.pk}/receive/').status_code, 400)

        p = self.pay(order.pk)
        order.refresh_from_db()
        self.assertEqual(order.status, Order.Status.TO_SHIP)
        escrow = order.escrow
        self.assertEqual((escrow.state, escrow.amount_paid), ('PAID_HELD', Decimal('200.00')))
        p.refresh_from_db()
        self.assertEqual((p.status, p.provider_payment_id, p.method_used), ('PAID', f'pay_{p.pk}', 'gcash'))
        # The same event again (PayMongo retries) changes nothing.
        r = self.webhook(paid_event(p, 'evt_1'))
        self.assertEqual(r.data['result'], 'duplicate')
        self.assertEqual(WebhookEvent.objects.count(), 1)

        # The farmer may hand it over but not complete it (the buyer confirms).
        c = api(self.farmer.user)
        self.assertEqual(c.patch(f'/api/orders/seller/{order.pk}/status/', {'status': 'COMPLETED'},
                                 format='json').status_code, 400)
        self.assertEqual(c.patch(f'/api/orders/seller/{order.pk}/status/', {'status': 'TO_RECEIVE'},
                                 format='json').status_code, 200)
        escrow.refresh_from_db()
        self.assertIsNotNone(escrow.release_after)
        self.assertEqual(SellerBalanceEntry.objects.filter(seller=self.farmer).count(), 0)
        bal = c.get('/api/market/balance/').data
        self.assertEqual(bal['held'], '190.00')

        self.assertEqual(api(self.buyer).post(f'/api/orders/{order.pk}/receive/').status_code, 200)
        escrow.refresh_from_db()
        self.assertEqual((escrow.state, escrow.released_amount, escrow.commission_amount),
                         ('RELEASED', Decimal('190.00'), Decimal('10.00')))
        entry = SellerBalanceEntry.objects.get(seller=self.farmer)
        self.assertEqual((entry.kind, entry.amount), ('SALE_CREDIT', Decimal('190.00')))
        # No cash commission debit for an online sale.
        self.assertFalse(SellerBalanceEntry.objects.filter(kind='COMMISSION_DEBIT').exists())

    def test_bad_signature_and_wrong_amount_never_confirm(self):
        order_id = self.order().data['order']['id']
        p = Payment.objects.get(order_id=order_id)
        body = paid_event(p)
        raw = json.dumps(body)
        self.assertEqual(self.webhook(body, header=sign(raw, secret='wrong')).status_code, 401)
        self.assertEqual(self.webhook(body, header=sign(raw, t=int(time.time()) - 7200)).status_code, 401)
        r = self.webhook(paid_event(p, 'evt_cheap', amount=100))
        self.assertEqual(r.data['result'], 'amount_mismatch')
        p.refresh_from_db()
        self.assertEqual(p.status, 'PENDING')
        self.assertEqual(Order.objects.get(pk=order_id).status, Order.Status.TO_PAY)

    def test_auto_release_after_the_complaint_window(self):
        order_id = self.order().data['order']['id']
        self.pay(order_id)
        api(self.farmer.user).patch(f'/api/orders/seller/{order_id}/status/', {'status': 'TO_RECEIVE'}, format='json')
        escrow = OrderEscrow.objects.get(order_id=order_id)
        self.assertEqual(services.release_due(now=timezone.now()), 0)
        later = escrow.release_after + timedelta(minutes=1)
        self.assertEqual(services.release_due(now=later), 1)
        order = Order.objects.get(pk=order_id)
        self.assertEqual(order.status, Order.Status.COMPLETED)
        self.assertEqual(OrderEscrow.objects.get(order_id=order_id).state, 'RELEASED')

    def test_unpaid_orders_expire_and_the_stock_comes_back_late_payment_is_refunded(self):
        order_id = self.order(qty='5').data['order']['id']
        self.p.refresh_from_db()
        self.assertEqual(self.p.quantity, Decimal('95.00'))
        cfg = MarketSettings.get()
        later = timezone.now() + timedelta(minutes=cfg.online_payment_minutes + 1)
        self.assertEqual(services.expire_unpaid_orders(now=later), 1)
        order = Order.objects.get(pk=order_id)
        self.assertEqual((order.status, order.cancelled_by), ('CANCELLED', 'SYSTEM'))
        self.p.refresh_from_db()
        self.assertEqual(self.p.quantity, Decimal('100.00'))
        p = Payment.objects.get(order_id=order_id)
        self.assertEqual(p.status, 'EXPIRED')
        # The buyer pays anyway: it all goes back.
        with self.captureOnCommitCallbacks(execute=True):
            self.webhook(paid_event(p, 'evt_late'))
        self.assertEqual(self.fake.refunds[0]['amount'], Decimal('500.00'))
        self.assertEqual(Refund.objects.get().status, 'REQUESTED')
        self.assertEqual(Order.objects.get(pk=order_id).status, 'CANCELLED')

    def test_buyer_cancel_after_paying_refunds_everything_and_restocks(self):
        order_id = self.order(qty='3').data['order']['id']
        self.pay(order_id)
        with self.captureOnCommitCallbacks(execute=True):
            r = api(self.buyer).post(f'/api/orders/{order_id}/cancel/')
        self.assertEqual(r.status_code, 200)
        self.assertEqual(OrderEscrow.objects.get(order_id=order_id).state, 'REFUNDED')
        self.assertEqual(self.fake.refunds[0]['payment_id'], f'pay_{Payment.objects.get().pk}')
        self.p.refresh_from_db()
        self.assertEqual(self.p.quantity, Decimal('100.00'))

    def test_seller_cancel_refunds_and_counts_against_the_farmer(self):
        order_id = self.order().data['order']['id']
        self.pay(order_id)
        with self.captureOnCommitCallbacks(execute=True):
            r = api(self.farmer.user).patch(f'/api/orders/seller/{order_id}/status/', {'status': 'CANCELLED'},
                                            format='json')
        self.assertEqual(r.status_code, 200, r.data)
        order = Order.objects.get(pk=order_id)
        self.assertEqual(order.cancelled_by, 'SELLER')
        self.assertEqual(OrderEscrow.objects.get(order_id=order_id).state, 'REFUNDED')
        self.assertTrue(ReliabilityEvent.objects.filter(seller=self.farmer, kind='ORDER_CANCELLED').exists())

    def test_manual_confirmation_is_staff_only_fallback(self):
        order_id = self.order().data['order']['id']
        p = Payment.objects.get(order_id=order_id)
        staff = user('staff@e.test', is_staff=True)
        with self.assertRaises(services.EscrowError):
            services.confirm_manually(p, staff, '')
        self.assertEqual(services.confirm_manually(p, staff, '1234567890123'), 'paid')
        p.refresh_from_db()
        self.assertEqual((p.provider, p.confirmed_by_id, p.manual_reference), ('MANUAL', staff.pk, '1234567890123'))
        self.assertEqual(Order.objects.get(pk=order_id).status, Order.Status.TO_SHIP)

    def test_server_asks_paymongo_when_the_buyer_comes_back(self):
        order_id = self.order().data['order']['id']
        p = Payment.objects.get(order_id=order_id)
        paid = paid_event(p)['data']['attributes']['data']
        with mock.patch.object(pm, 'get_checkout', return_value=paid):
            r = api(self.buyer).get(f'/api/payments/{p.pk}/')
        self.assertEqual(r.data['status'], 'PAID')
        self.assertEqual(Order.objects.get(pk=order_id).status, Order.Status.TO_SHIP)

    def test_checkout_can_be_reopened_and_is_reused(self):
        order_id = self.order().data['order']['id']
        r = api(self.buyer).post(f'/api/payments/orders/{order_id}/checkout/')
        self.assertEqual(r.status_code, 200)
        self.assertEqual(self.fake.sessions, 1)
        self.assertEqual(Payment.objects.count(), 1)
        self.assertEqual(api(user('x@e.test')).post(f'/api/payments/orders/{order_id}/checkout/').status_code, 404)


@override_settings(**ONLINE)
class DisputeTests(Base):

    def paid_and_handed_over(self, qty='2'):
        order_id = self.order(qty=qty).data['order']['id']
        self.pay(order_id, f'evt_{order_id}')
        api(self.farmer.user).patch(f'/api/orders/seller/{order_id}/status/', {'status': 'TO_RECEIVE'}, format='json')
        return order_id

    def dispute(self, order_id):
        return api(self.buyer).post(f'/api/payments/orders/{order_id}/dispute/',
                                    {'reason': 'NOT_FRESH', 'details': 'Soft and smelly', 'photo': photo()},
                                    format='multipart')

    def test_a_report_with_a_photo_freezes_the_payout_until_staff_decide(self):
        order_id = self.paid_and_handed_over()
        self.assertEqual(api(self.buyer).post(f'/api/payments/orders/{order_id}/dispute/', {'reason': 'NOT_FRESH'},
                                              format='multipart').status_code, 400)
        r = self.dispute(order_id)
        self.assertEqual(r.status_code, 201, r.data)
        self.assertEqual(self.dispute(order_id).status_code, 409)
        # Receiving or the timer does not pay the farmer now.
        api(self.buyer).post(f'/api/orders/{order_id}/receive/')
        escrow = OrderEscrow.objects.get(order_id=order_id)
        self.assertEqual(escrow.state, 'PAID_HELD')
        self.assertEqual(services.release_due(now=timezone.now() + timedelta(days=3)), 0)
        staff = user('staff@e.test', is_staff=True)
        with self.captureOnCommitCallbacks(execute=True):
            services.resolve_dispute(Dispute.objects.get(), staff, upheld=True, refund_amount=Decimal('100'))
        escrow.refresh_from_db()
        self.assertEqual((escrow.state, escrow.refunded_amount), ('PARTLY_REFUNDED', Decimal('100.00')))
        self.assertEqual(self.fake.refunds[0]['amount'], Decimal('100.00'))
        credit = SellerBalanceEntry.objects.get(seller=self.farmer)
        self.assertEqual((credit.kind, credit.amount), ('SALE_CREDIT', Decimal('95.00')))
        self.assertTrue(ReliabilityEvent.objects.filter(seller=self.farmer, kind='COMPLAINT_UPHELD').exists())

    def test_not_upheld_pays_the_farmer(self):
        order_id = self.paid_and_handed_over()
        self.dispute(order_id)
        services.resolve_dispute(Dispute.objects.get(), user('s@e.test', is_staff=True), upheld=False)
        self.assertEqual(OrderEscrow.objects.get(order_id=order_id).state, 'RELEASED')
        self.assertEqual(Order.objects.get(pk=order_id).status, Order.Status.COMPLETED)

    def test_too_late_to_report(self):
        order_id = self.paid_and_handed_over()
        OrderEscrow.objects.filter(order_id=order_id).update(arrived_at=timezone.now() - timedelta(hours=25))
        r = self.dispute(order_id)
        self.assertEqual(r.status_code, 409)
        self.assertIn('within 24 hours', r.data['detail'])

    def test_repeated_upheld_complaints_pause_the_farmers_listings(self):
        staff = user('staff@e.test', is_staff=True)
        for _ in range(3):
            order_id = self.paid_and_handed_over(qty='1')
            self.dispute(order_id)
            services.resolve_dispute(Dispute.objects.get(order_id=order_id), staff, upheld=True)
        self.assertTrue(SellerPause.objects.get(seller=self.farmer).active)
        self.assertTrue(api(self.farmer.user).get('/api/market/balance/').data['listings_paused'])
        r = self.order(qty='1', method='COD')
        self.assertEqual(r.status_code, 400)  # no longer listed
        from market.sellers import lift_pause

        lift_pause(SellerPause.objects.get(), staff)
        self.assertEqual(self.order(qty='1', method='COD').status_code, 201)


@override_settings(PAYMONGO_SECRET_KEY='', PAYMONGO_WEBHOOK_SECRET='')
class TrustTests(Base):

    def test_new_buyer_limits_in_plain_words(self):
        r = api(self.buyer).get('/api/market/trust/')
        self.assertEqual(r.status_code, 200)
        self.assertEqual({k: r.data[k] for k in ('level', 'label', 'cod_limit', 'open_order_limit')},
                         {'level': 'NEW', 'label': 'New buyer', 'cod_limit': '500.00', 'open_order_limit': 2})
        self.assertIn('Pay online first for orders above ₱500.', r.data['needs_prepay_reasons'])
        self.assertIn('Finish 3 more orders', r.data['next_level_hint'])

    def test_cod_limit_open_orders_and_ordering_for_someone_else(self):
        r = self.order(qty='6', method='COD')  # ₱600
        self.assertEqual((r.status_code, r.data['code'], r.data['reason']), (402, 'PAY_FIRST', 'cod_limit'))
        r = self.order(qty='1', method='COD', for_someone_else=True, recipient_name='Lola')
        self.assertEqual(r.status_code, 400)
        self.assertIn('recipient_phone', r.data)
        r = self.order(qty='1', method='COD', for_someone_else=True, recipient_name='Lola',
                       recipient_phone='09171234567')
        self.assertEqual((r.status_code, r.data['reason']), (402, 'for_someone_else'))
        self.assertEqual(self.order(qty='1', method='COD').status_code, 201)
        self.assertEqual(self.order(qty='1', method='COD').status_code, 201)
        r = self.order(qty='1', method='COD')
        self.assertEqual((r.status_code, r.data['code'], r.data['reason']), (409, 'NOT_ALLOWED', 'open_order_limit'))

    def test_levels_move_with_completed_orders_and_no_shows(self):
        from market import trust

        for _ in range(3):
            o = Order.objects.create(user=self.buyer, order_number=f'T{_}', status=Order.Status.COMPLETED)
        self.assertEqual(trust.trust_for(self.buyer).level, 'REGULAR')
        self.assertEqual(trust.summary(self.buyer)['cod_limit'], '2000.00')
        for i in range(7):
            Order.objects.create(user=self.buyer, order_number=f'U{i}', status=Order.Status.COMPLETED)
        self.assertEqual(trust.trust_for(self.buyer).level, 'TRUSTED')
        trust.record_no_show(self.buyer, NoShowEvent.Kind.PICKUP_NO_SHOW, 'k1', order=o)
        # Regular and trusted both need no missed order in the window.
        self.assertEqual(trust.trust_for(self.buyer).level, 'NEW')
        trust.record_no_show(self.buyer, NoShowEvent.Kind.PICKUP_NO_SHOW, 'k2')
        self.assertEqual(trust.trust_for(self.buyer).level, 'RESTRICTED')
        r = self.order(qty='1', method='COD')
        self.assertEqual((r.status_code, r.data['reason']), (402, 'cod_not_allowed'))
        trust.record_no_show(self.buyer, NoShowEvent.Kind.PICKUP_NO_SHOW, 'k2')  # same key: not twice
        self.assertEqual(trust.trust_for(self.buyer).level, 'RESTRICTED')
        trust.record_no_show(self.buyer, NoShowEvent.Kind.PICKUP_NO_SHOW, 'k3')
        self.assertEqual(trust.trust_for(self.buyer).level, 'BLOCKED')
        self.assertEqual(self.order(qty='1', method='COD').status_code, 409)
        # Staff review: unblocked, old no-shows stop counting.
        trust.unblock(BuyerProfile.for_user(self.buyer), user('s@e.test', is_staff=True))
        self.assertEqual(trust.trust_for(self.buyer).level, 'TRUSTED')

    def test_verified_business_can_get_a_staff_set_level(self):
        from market import trust

        BuyerProfile.objects.update_or_create(user=self.buyer, defaults={'business_verified': True,
                                                                          'trust_override': 'TRUSTED'})
        self.assertEqual(trust.trust_for(self.buyer).level, 'TRUSTED')
        self.assertEqual(self.order(qty='40', method='COD').status_code, 201)  # ₱4,000 cash


@override_settings(**ONLINE)
class NoShowTests(Base):

    def test_pickup_no_show_cancels_restocks_counts_and_keeps_the_fee(self):
        order_id = self.order(qty='4').data['order']['id']  # ₱400 online
        self.pay(order_id)
        self.p.refresh_from_db()
        self.assertEqual(self.p.quantity, Decimal('96.00'))
        self.assertEqual(api(user('x@e.test')).post(f'/api/market/orders/{order_id}/no-show/').status_code, 404)
        with self.captureOnCommitCallbacks(execute=True):
            r = api(self.farmer.user).post(f'/api/market/orders/{order_id}/no-show/')
        self.assertEqual(r.status_code, 200, r.data)
        order = Order.objects.get(pk=order_id)
        self.assertEqual((order.status, order.cancelled_by), ('CANCELLED', 'NO_SHOW'))
        self.p.refresh_from_db()
        self.assertEqual(self.p.quantity, Decimal('100.00'))
        self.assertEqual(NoShowEvent.objects.get().kind, 'PICKUP_NO_SHOW')
        fee = SellerBalanceEntry.objects.get(seller=self.farmer)
        self.assertEqual((fee.kind, fee.amount), ('NO_SHOW_FEE', Decimal('80.00')))  # 20% of ₱400
        self.assertEqual(self.fake.refunds[0]['amount'], Decimal('320.00'))
        self.assertEqual(OrderEscrow.objects.get(order_id=order_id).state, 'PARTLY_REFUNDED')
        from notifications.models import Notification

        n = Notification.objects.filter(recipient=self.farmer.user, event_id=f'noshow-{order_id}-{self.farmer.pk}')
        self.assertIn('Bagsak Presyo', n.get().message)
        self.assertTrue(AbuseSignal.objects.filter(kind='NO_SHOW', user=self.buyer).exists())
        # It does not count against the farmer.
        from matching.services.matcher import seller_reliability

        self.assertEqual(seller_reliability(self.farmer)[1], 'New farmer')

    def test_failed_delivery_blaming_the_buyer_keeps_the_riders_fee(self):
        from delivery_link.models import DeliveryBooking
        from delivery_link.services import apply_event

        r = self.order(qty='2', transaction_method='DELIVERY', delivery_address='Jaro', recipient_name='Ana',
                       delivery_latitude=str(HERE[0]), delivery_longitude=str(HERE[1]))
        self.assertEqual(r.status_code, 201, r.data)
        order = Order.objects.get(pk=r.data['order']['id'])
        self.pay(order.pk)
        DeliveryBooking.objects.create(order=order, seller=self.farmer, mode='OPEN_RIDER', delivery_id=77,
                                       status='picked_up', delivery_pin='4321')
        with self.captureOnCommitCallbacks(execute=True):
            apply_event({'event': 'delivery.status_changed', 'delivery_id': 77, 'status': 'failed',
                         'failure_reason': 'Recipient refused'}, 'n-1')
        order.refresh_from_db()
        self.assertEqual(order.cancelled_by, 'NO_SHOW')
        escrow = order.escrow
        self.assertEqual((escrow.farmer_fee_amount, escrow.rider_amount, escrow.refunded_amount),
                         (Decimal('40.00'), Decimal('45.00'), Decimal('160.00')))
        self.assertEqual(NoShowEvent.objects.get().kind, 'DELIVERY_FAILED')

    def test_a_damaged_parcel_is_not_the_buyers_no_show(self):
        from market.noshow import is_buyer_no_show_reason

        self.assertFalse(is_buyer_no_show_reason('Goods damaged'))
        self.assertFalse(is_buyer_no_show_reason('review: rider says refused'))
        self.assertTrue(is_buyer_no_show_reason('Hindi makontak ang tatanggap'))


@override_settings(**ONLINE)
class ForSomeoneElseTests(Base):

    def test_pin_goes_to_the_recipient_by_the_buyers_own_text(self):
        from delivery_link.models import DeliveryBooking

        r = self.order(qty='1', transaction_method='DELIVERY', delivery_address='Jaro', recipient_name='Lola',
                       recipient_phone='09170000001', for_someone_else=True,
                       delivery_latitude=str(HERE[0]), delivery_longitude=str(HERE[1]))
        self.assertEqual(r.status_code, 201, r.data)
        self.assertTrue(r.data['order']['for_someone_else'])
        order = Order.objects.get(pk=r.data['order']['id'])
        DeliveryBooking.objects.create(order=order, seller=self.farmer, mode='OPEN_RIDER', delivery_id=5,
                                       status='accepted', delivery_pin='1234')
        b = api(self.buyer).get(f'/api/delivery/orders/{order.pk}/').data[0]
        self.assertIsNone(b['pin'])
        self.assertEqual(b['pin_for'], 'recipient')
        self.assertTrue(b['pin_sms_link'].startswith('sms:09170000001?body='))
        self.assertIn('1234', b['pin_sms_link'])
        seller_view = api(self.farmer.user).get(f'/api/delivery/orders/{order.pk}/').data[0]
        self.assertNotIn('pin', seller_view)


@override_settings(**ONLINE)
class DepositTests(Base):

    def test_new_buyer_reserves_with_an_online_deposit_and_a_no_show_keeps_the_fee(self):
        from reservations import services as rs
        from reservations.models import Hold

        r = api(self.buyer).post('/api/reservations/holds/', {'product_id': self.p.pk, 'quantity': '5'}, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        self.assertEqual((r.data['status'], r.data['deposit_amount']), ('AWAITING_DEPOSIT', '100.00'))
        self.assertTrue(r.data['payment']['checkout_url'])
        hold = Hold.objects.get()
        self.assertRaises(rs.ReservationError, rs.mark_no_show, hold)
        p = Payment.objects.get(hold=hold)
        self.webhook(paid_event(p, 'evt_hold'))
        hold.refresh_from_db()
        self.assertEqual(hold.status, 'ACTIVE')
        with self.captureOnCommitCallbacks(execute=True):
            rs.mark_no_show(hold)
        fee = SellerBalanceEntry.objects.get(seller=self.farmer)
        self.assertEqual((fee.kind, fee.amount), ('NO_SHOW_FEE', Decimal('100.00')))  # 20% of ₱500 = whole deposit
        self.assertEqual(self.fake.refunds, [])
        self.assertEqual(NoShowEvent.objects.get().kind, 'HOLD_NO_SHOW')

    def test_unpaid_deposit_hold_just_ends_without_a_no_show(self):
        from reservations import services as rs
        from reservations.models import Hold

        api(self.buyer).post('/api/reservations/holds/', {'product_id': self.p.pk, 'quantity': '5'}, format='json')
        hold = Hold.objects.get()
        self.assertEqual(rs.release_expired_holds(now=hold.hold_until + timedelta(seconds=1)), 1)
        hold.refresh_from_db()
        self.assertEqual(hold.status, 'EXPIRED')
        self.assertFalse(NoShowEvent.objects.exists())
        self.assertEqual(Payment.objects.get().status, 'CANCELLED')

    def test_paid_deposit_counts_toward_the_order_and_goes_to_the_farmer(self):
        from reservations import services as rs
        from reservations.models import Hold

        api(self.buyer).post('/api/reservations/holds/', {'product_id': self.p.pk, 'quantity': '3'}, format='json')
        hold = Hold.objects.get()
        self.webhook(paid_event(Payment.objects.get(hold=hold), 'evt_h'))
        hold.refresh_from_db()
        hold = rs.seller_picked_up(hold)  # cash for the rest at pickup
        escrow = OrderEscrow.objects.get(order_id=hold.order_id)
        self.assertEqual((escrow.deposit_applied, escrow.state), (Decimal('60.00'), 'RELEASED'))
        kinds = dict(SellerBalanceEntry.objects.filter(seller=self.farmer).values_list('kind', 'amount'))
        self.assertEqual(kinds, {'DEPOSIT_CREDIT': Decimal('60.00'), 'COMMISSION_DEBIT': Decimal('-15.00')})

    def test_preorder_deposit_online_and_refunded_when_the_harvest_fails(self):
        from reservations import services as rs
        from reservations.models import PreOrder

        self.p.is_preorder = True
        self.p.preorder_quantity = Decimal('50')
        self.p.expected_harvest_date = timezone.localdate() + timedelta(days=10)
        self.p.save()
        r = api(self.buyer).post('/api/reservations/preorders/', {'product_id': self.p.pk, 'quantity': '10'},
                                 format='json')
        self.assertEqual(r.status_code, 201, r.data)
        self.assertTrue(r.data['payment']['checkout_url'])
        pre = PreOrder.objects.get()
        self.webhook(paid_event(Payment.objects.get(preorder=pre), 'evt_pre'))
        pre.refresh_from_db()
        self.assertEqual(pre.status, 'HELD')
        with self.captureOnCommitCallbacks(execute=True):
            rs.farmer_cannot_deliver(self.p)
        self.assertEqual(self.fake.refunds[0]['amount'], Decimal('200.00'))


@override_settings(PAYMONGO_SECRET_KEY='', PAYMONGO_WEBHOOK_SECRET='')
class AbuseSignalTests(Base):

    def test_many_accounts_on_one_phone(self):
        for i in range(3):
            u = user(f'acct{i}@e.test')
            api(u).get('/api/market/trust/', HTTP_X_DEVICE_ID='phone-abc')
        self.assertEqual(DeviceSighting.objects.count(), 3)
        sig = AbuseSignal.objects.get(kind='SHARED_DEVICE')
        self.assertEqual(sig.detail['accounts'], 3)

    def test_far_first_order_and_many_cancels(self):
        from market.testing import relax_trust

        relax_trust()
        BuyerProfile.objects.create(user=self.buyer, latitude=HERE[0], longitude=HERE[1])
        with self.captureOnCommitCallbacks(execute=True):
            r = self.order(qty='1', method='COD', transaction_method='DELIVERY', delivery_address='Far away',
                           recipient_name='X', delivery_latitude=str(HERE[0] + Decimal('1.0')),
                           delivery_longitude=str(HERE[1]))
        self.assertEqual(r.status_code, 201, r.data)
        self.assertTrue(AbuseSignal.objects.filter(kind='FAR_FIRST_ORDER', user=self.buyer).exists())
        for _ in range(3):
            oid = self.order(qty='1', method='COD').data['order']['id']
            api(self.buyer).post(f'/api/orders/{oid}/cancel/')
        self.assertTrue(AbuseSignal.objects.filter(kind='MANY_CANCELS', user=self.buyer).exists())
        # Signals never block by themselves.
        self.assertEqual(self.order(qty='1', method='COD').status_code, 201)


@override_settings(**ONLINE)
class AdminTests(Base):

    def test_staff_pages_open_and_confirm_by_hand_asks_for_the_reference(self):
        from django.contrib.auth import get_user_model

        admin_user = get_user_model().objects.create_superuser(email='root@e.test', password='StrongPass!23',
                                                               name='Root')
        self.client.force_login(admin_user)
        order_id = self.order().data['order']['id']
        for path in ('escrow/payment', 'escrow/orderescrow', 'escrow/refund', 'escrow/dispute', 'escrow/webhookevent',
                     'market/abusesignal', 'market/noshowevent', 'market/sellerpause', 'market/trustlevelrule',
                     'market/devicesighting', 'market/buyerprofile', 'market/marketsettings'):
            self.assertEqual(self.client.get(f'/admin/{path}/').status_code, 200, path)
        p = Payment.objects.get(order_id=order_id)
        r = self.client.post('/admin/escrow/payment/', {'action': 'confirm_by_hand', '_selected_action': [p.pk]})
        self.assertEqual(r.status_code, 200)
        self.assertContains(r, 'GCash / bank reference')
        r = self.client.post('/admin/escrow/payment/', {'action': 'confirm_by_hand', '_selected_action': [p.pk],
                                                        'apply': '1', 'reference': '9876543210'})
        self.assertEqual(r.status_code, 302)
        p.refresh_from_db()
        self.assertEqual((p.status, p.provider), ('PAID', 'MANUAL'))
