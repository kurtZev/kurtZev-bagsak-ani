"""
Pay to account (owner 2026-12-09): no PayMongo, every in-app payment goes to
the account in Subscription Payment Settings; staff confirm the receipt.
Also: farmer cash limits, the delivery seat paid in the app, the simple fee
numbers and the AI freshness switch.
"""
from datetime import timedelta
from decimal import Decimal
from io import BytesIO

from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase, override_settings
from django.utils import timezone
from PIL import Image
from rest_framework.test import APIClient

from market.models import DeliverySeatSubscription, MarketSettings, SellerBalanceEntry
from market.testing import commodity, product, relax_trust, seller, user
from orders.models import Order
from subscriptions.models import SubscriptionPaymentAccount

from . import services, transfer
from .models import Payment

OFF = dict(PAYMONGO_SECRET_KEY='', PAYMONGO_WEBHOOK_SECRET='')


def api(u):
    c = APIClient()
    c.force_authenticate(u)
    return c


def receipt(name='receipt.jpg'):
    buf = BytesIO()
    Image.new('RGB', (60, 60), (20, 120, 200)).save(buf, format='JPEG')
    return SimpleUploadedFile(name, buf.getvalue(), content_type='image/jpeg')


def account():
    return SubscriptionPaymentAccount.objects.create(
        account_name='SmartPath Tech', account_number='09171112222', instructions='Use your order number as note.')


@override_settings(**OFF)
class PayToAccountTests(TestCase):

    def setUp(self):
        relax_trust()
        account()
        self.tomato = commodity()
        self.farmer = seller('farm@e.test')
        self.p = product(self.farmer, self.tomato, qty='100', price='100.00')
        self.buyer = user('buyer@e.test', name='Buyer')
        self.staff = user('staff@e.test', name='Staff', is_staff=True)

    def order(self, qty='2', who=None):
        body = {'items': [{'product_id': self.p.pk, 'quantity': qty}], 'transaction_method': 'PICKUP',
                'payment_method': 'ONLINE'}
        r = api(who or self.buyer).post('/api/orders/', body, format='json')
        self.assertEqual(r.status_code, 201, r.content)
        return r

    def proof(self, payment, ref='1234567890123', who=None):
        return api(who or self.buyer).post(f'/api/payments/{payment.pk}/proof/',
                                           {'reference': ref, 'receipt': receipt()}, format='multipart')

    def test_methods_offer_the_account_and_say_who_receives_it(self):
        r = api(self.buyer).get('/api/payments/methods/')
        self.assertTrue(r.data['online_available'])
        channels = [m['channel'] for m in r.data['methods']]
        self.assertIn('transfer', channels)
        self.assertNotIn('gcash', channels)  # no PayMongo channels without PayMongo
        self.assertEqual(r.data['pay_to']['account_number'], '09171112222')
        self.assertIn('for BagsakAni', r.data['pay_to']['collected_by'])

    def test_no_account_means_no_paying_in_the_app(self):
        SubscriptionPaymentAccount.objects.update(is_active=False)
        r = api(self.buyer).post('/api/orders/', {'items': [{'product_id': self.p.pk, 'quantity': '1'}],
                                                  'transaction_method': 'PICKUP', 'payment_method': 'ONLINE'},
                                 format='json')
        self.assertEqual(r.status_code, 400)

    def test_order_waits_for_the_receipt_then_staff_confirm_it(self):
        r = self.order()
        pay = r.data['payment']
        self.assertEqual((pay['provider'], pay['transfer_step']), ('MANUAL', 'send_receipt'))
        self.assertEqual(Decimal(pay['amount']), Payment.objects.get(pk=pay['id']).order.total_amount)
        self.assertEqual(pay['pay_to']['account_name'], 'SmartPath Tech')
        p = Payment.objects.get(pk=pay['id'])
        r = self.proof(p, ref='1234 567 890 123')
        self.assertEqual(r.status_code, 200, r.content)
        self.assertEqual(r.data['payment']['transfer_step'], 'checking')
        p.refresh_from_db()
        self.assertEqual(p.proof_reference, '1234567890123')
        self.assertEqual(p.status, Payment.Status.PENDING)  # the phone never confirms
        self.assertEqual(Order.objects.get(pk=p.order_id).status, Order.Status.TO_PAY)
        services.confirm_manually(p, self.staff)
        p.refresh_from_db()
        self.assertEqual((p.status, p.provider, p.manual_reference), ('PAID', 'MANUAL', '1234567890123'))
        self.assertEqual(Order.objects.get(pk=p.order_id).status, Order.Status.TO_SHIP)

    def test_only_the_payer_sends_the_receipt_and_only_once(self):
        p = Payment.objects.get(pk=self.order().data['payment']['id'])
        other = user('other@e.test')
        self.assertEqual(self.proof(p, who=other).status_code, 404)
        self.assertEqual(self.proof(p).status_code, 200)
        self.assertEqual(self.proof(p, ref='9999999999').status_code, 409)

    def test_a_reference_is_never_used_twice(self):
        p1 = Payment.objects.get(pk=self.order().data['payment']['id'])
        p2 = Payment.objects.get(pk=self.order(qty='1').data['payment']['id'])
        self.assertEqual(self.proof(p1, ref='5555555555').status_code, 200)
        r = self.proof(p2, ref='55555-55555')
        self.assertEqual((r.status_code, r.data['code']), (409, 'reference_used'))

    def test_a_reference_used_for_a_subscription_is_refused(self):
        from subscriptions.models import SubscriptionRequest

        farmer_user = self.farmer.user
        SubscriptionRequest.objects.create(user=farmer_user, plan_id='pro', payment_reference='7777777777',
                                           status=SubscriptionRequest.Status.PENDING,
                                           amount=Decimal('299.00')) if hasattr(SubscriptionRequest, 'amount') \
            else SubscriptionRequest.objects.create(user=farmer_user, plan_id='pro', payment_reference='7777777777',
                                                    status=SubscriptionRequest.Status.PENDING)
        p = Payment.objects.get(pk=self.order().data['payment']['id'])
        self.assertEqual(self.proof(p, ref='7777777777').status_code, 409)

    def test_rejected_receipt_frees_the_reference_and_can_be_sent_again(self):
        p = Payment.objects.get(pk=self.order().data['payment']['id'])
        self.proof(p, ref='4444444444')
        transfer.reject_proof(p, self.staff, 'Not in our GCash history.')
        p.refresh_from_db()
        self.assertEqual((p.proof_reference, p.proof_submitted_at), ('', None))
        self.assertIn('Not in our GCash history', p.note)
        self.assertEqual(self.proof(p, ref='4444444445').status_code, 200)

    def test_bad_reference_or_no_photo_is_refused(self):
        p = Payment.objects.get(pk=self.order().data['payment']['id'])
        self.assertEqual(self.proof(p, ref='12').status_code, 400)
        r = api(self.buyer).post(f'/api/payments/{p.pk}/proof/', {'reference': '1234567890'}, format='multipart')
        self.assertEqual(r.status_code, 400)

    def test_unpaid_without_receipt_is_cancelled_after_the_transfer_window_only(self):
        cfg = MarketSettings.get()
        o = Payment.objects.get(pk=self.order().data['payment']['id']).order
        # The clock runs from when she could pay (payable_since; = placed for an order without confirm-first).
        t = timezone.now() - timedelta(minutes=cfg.online_payment_minutes + 1)
        Order.objects.filter(pk=o.pk).update(created_at=t, payable_since=t)
        self.assertEqual(services.expire_unpaid_orders(), 0)  # 30 min is PayMongo's window, not ours
        t = timezone.now() - timedelta(minutes=cfg.transfer_payment_minutes + 1)
        Order.objects.filter(pk=o.pk).update(created_at=t, payable_since=t)
        self.assertEqual(services.expire_unpaid_orders(), 1)
        self.assertEqual(Order.objects.get(pk=o.pk).status, Order.Status.CANCELLED)

    def test_a_sent_receipt_is_never_cancelled_by_the_clock(self):
        p = Payment.objects.get(pk=self.order().data['payment']['id'])
        self.proof(p)
        Order.objects.filter(pk=p.order_id).update(created_at=timezone.now() - timedelta(days=2))
        self.assertEqual(services.expire_unpaid_orders(), 0)
        self.assertEqual(Order.objects.get(pk=p.order_id).status, Order.Status.TO_PAY)


@override_settings(**OFF)
class SeatAndRemitTests(TestCase):

    def setUp(self):
        relax_trust()
        account()
        self.tomato = commodity()
        self.farmer = seller('farm@e.test')
        self.p = product(self.farmer, self.tomato, qty='500', price='100.00')
        self.buyer = user('buyer@e.test', name='Buyer')
        self.staff = user('staff@e.test', name='Staff', is_staff=True)

    def test_seat_month_paid_in_the_app_starts_after_the_current_one(self):
        from django.contrib.auth.models import Group

        from accounts.roles import SUPPORT_GROUP
        from smartpath_income.models import SmartPathPaymentAccount

        SmartPathPaymentAccount.objects.create(account_name='SmartPath Tech', account_number='09170000001')
        support = user('help@e.test', name='Help', is_staff=True)
        support.groups.add(Group.objects.get_or_create(name=SUPPORT_GROUP)[0])
        now = timezone.now()
        trial = DeliverySeatSubscription.objects.create(
            kind='FARMER_OWN_VEHICLE', seller=self.farmer, vehicle='tricycle', is_trial=True,
            monthly_fee=0, starts_at=now, ends_at=now + timedelta(days=10))
        r = api(self.farmer.user).post('/api/payments/seat/', {'vehicle': 'tricycle'}, format='json')
        self.assertEqual(r.status_code, 200, r.content)
        self.assertEqual(r.data['payment']['amount'], '300.00')
        p = Payment.objects.get(pk=r.data['payment']['id'])
        # Pressing again reuses the open payment.
        again = api(self.farmer.user).post('/api/payments/seat/', {'vehicle': 'tricycle'}, format='json')
        self.assertEqual(again.data['payment']['id'], p.pk)
        api(self.farmer.user).post(f'/api/payments/{p.pk}/proof/', {'reference': '8888888888', 'receipt': receipt()},
                                   format='multipart')
        # SmartPath confirms its own subscription payments (owner 2026-12-10).
        services.confirm_manually(p, support)
        p.refresh_from_db()
        self.assertEqual(p.seat.paid_to, 'smartpath')
        self.assertEqual(p.seat.starts_at, trial.ends_at)
        self.assertEqual(p.seat.ends_at, trial.ends_at + timedelta(days=30))
        self.assertFalse(p.seat.is_trial)

    def test_only_farmers_pay_a_seat(self):
        self.assertEqual(api(self.buyer).post('/api/payments/seat/', {'vehicle': 'tricycle'}).status_code, 403)

    def _cash_sale(self, goods):
        SellerBalanceEntry.objects.create(seller=self.farmer, kind=SellerBalanceEntry.Kind.COMMISSION_DEBIT,
                                          amount=-Decimal(goods) / 10, idempotency_key=f'c:{goods}:{timezone.now()}')

    def cash_order(self):
        return api(self.buyer).post('/api/orders/', {'items': [{'product_id': self.p.pk, 'quantity': '1'}],
                                                     'transaction_method': 'PICKUP', 'payment_method': 'COD'},
                                    format='json')

    def test_over_the_limit_the_farm_takes_no_cash_until_he_pays(self):
        from market import farmer_cod

        self._cash_sale(9000)  # owes 900: under 1,000
        self.assertEqual(self.cash_order().status_code, 201)
        self._cash_sale(2000)  # owes 1,100
        st = farmer_cod.status(self.farmer)
        self.assertEqual((st['owed'], st['blocked']), ('1100.00', True))
        r = self.cash_order()
        self.assertEqual(r.status_code, 400)
        self.assertIn('takes pay-to-account orders only', str(r.data['payment_method']))
        # He pays what he owes in the app; staff confirm; cash is back.
        r = api(self.farmer.user).post('/api/payments/remit/')
        self.assertEqual((r.status_code, r.data['payment']['amount']), (200, '1100.00'))
        p = Payment.objects.get(pk=r.data['payment']['id'])
        api(self.farmer.user).post(f'/api/payments/{p.pk}/proof/', {'reference': '6666666666', 'receipt': receipt()},
                                   format='multipart')
        services.confirm_manually(p, self.staff)
        services.confirm_manually(p, self.staff)  # twice: still one settlement
        self.assertEqual(SellerBalanceEntry.objects.filter(idempotency_key=f'remit:{p.pk}').count(), 1)
        self.assertEqual(farmer_cod.status(self.farmer)['owed'], '0.00')
        self.assertEqual(self.cash_order().status_code, 201)

    def test_owing_longer_than_seven_days_also_stops_cash(self):
        from market import farmer_cod

        self._cash_sale(500)  # owes 50
        SellerBalanceEntry.objects.filter(seller=self.farmer).update(created_at=timezone.now() - timedelta(days=8))
        self.assertTrue(farmer_cod.status(self.farmer)['blocked'])
        self.assertEqual(self.cash_order().status_code, 400)

    def test_online_sales_covering_the_debt_lift_the_block(self):
        from market import farmer_cod

        self._cash_sale(20000)
        SellerBalanceEntry.objects.create(seller=self.farmer, kind=SellerBalanceEntry.Kind.SALE_CREDIT,
                                          amount=Decimal('2500'), idempotency_key='sale:1')
        self.assertFalse(farmer_cod.status(self.farmer)['blocked'])

    def test_nothing_owed_nothing_to_pay(self):
        r = api(self.farmer.user).post('/api/payments/remit/')
        self.assertEqual(r.status_code, 409)
        g = api(self.farmer.user).get('/api/payments/remit/')
        self.assertEqual((g.data['owed'], g.data['blocked'], g.data['max_owed']), ('0.00', False, '1000.00'))


class SimpleMoneyDefaultsTests(TestCase):
    """Owner 2026-12-09: one 10% fee; members 3%, Senior/PWD 5%; ₱30 group drop free from ₱2,000."""

    def test_defaults(self):
        cfg = MarketSettings.get()
        self.assertEqual(cfg.seller_commission_percent, Decimal('10.00'))
        self.assertEqual(cfg.suki_min_completed_orders, 0)
        self.assertEqual({cfg.women_discount_basic_percent, cfg.women_discount_bastante_percent,
                          cfg.women_discount_galante_percent}, {Decimal('3.00')})
        self.assertEqual(cfg.women_discount_senior_percent, Decimal('5.00'))
        self.assertEqual((cfg.women_group_drop_fee, cfg.women_group_free_from), (Decimal('30.00'), Decimal('2000.00')))
        self.assertEqual((cfg.farmer_cod_max_owed, cfg.farmer_cod_max_days), (Decimal('1000.00'), 7))

    def test_one_fee_on_every_sale(self):
        from market.commission import split

        self.assertEqual(split(Decimal('1000')), (Decimal('10.00'), Decimal('100.00'), Decimal('900.00')))

    def test_agreement_summary_says_one_fee(self):
        from agreements import agreement_v2 as v2

        text = v2.summary(v2.numbers_from(MarketSettings.get()))
        self.assertIn('(10% on every sale)', text)
        self.assertNotIn('suki', text.split(';')[0])


class AiFreshnessOffTests(TestCase):

    @override_settings(AI_FRESHNESS_ENABLED=False)
    def test_scan_is_refused_and_nothing_is_charged(self):
        farmer = seller('farm@e.test')
        r = api(farmer.user).post('/api/products/freshness-scan/', {'image': receipt()}, format='multipart')
        self.assertEqual((r.status_code, r.data['code']), (503, 'AI_FRESHNESS_OFF'))
        p = product(farmer, commodity())
        r = api(farmer.user).post(f'/api/products/{p.pk}/freshness-check/')
        self.assertEqual(r.status_code, 503)


class DeliverySeatPerkTests(TestCase):
    """Owner 2026-12-09: farmers with BagsakAni Delivery are shown first in the market."""

    def test_seat_farmer_listed_first(self):
        tomato = commodity()
        plain = seller('plain@e.test')
        delivers = seller('delivers@e.test')
        older = product(delivers, tomato)
        product(plain, tomato)  # newer: would be first by date
        now = timezone.now()
        DeliverySeatSubscription.objects.create(kind='FARMER_OWN_VEHICLE', seller=delivers, vehicle='tricycle',
                                                is_trial=True, monthly_fee=0, starts_at=now,
                                                ends_at=now + timedelta(days=30))
        r = APIClient().get('/api/products/')
        rows = r.data['results'] if isinstance(r.data, dict) else r.data
        self.assertEqual(rows[0]['id'], older.pk)
        DeliverySeatSubscription.objects.update(ends_at=now - timedelta(minutes=1))
        r = APIClient().get('/api/products/')
        rows = r.data['results'] if isinstance(r.data, dict) else r.data
        self.assertNotEqual(rows[0]['id'], older.pk)


@override_settings(**OFF)
class FewerRefundsTests(TestCase):
    """Owner 2026-12-09: buyers review first, fresh goods are picked for them, refunds only for real problems."""

    def setUp(self):
        relax_trust()
        account()
        self.tomato = commodity()
        self.farmer = seller('farm@e.test')
        self.p = product(self.farmer, self.tomato, qty='100', price='100.00', condition_note='Small, some marks')
        self.buyer = user('buyer@e.test', name='Buyer')
        self.staff = user('staff@e.test', name='Staff', is_staff=True)

    def order(self, **extra):
        return api(self.buyer).post('/api/orders/', {'items': [{'product_id': self.p.pk, 'quantity': '1'}],
                                                     'transaction_method': 'PICKUP', 'payment_method': 'ONLINE',
                                                     **extra}, format='json')

    def test_review_is_recorded_and_can_be_required(self):
        r = self.order(reviewed=True)
        self.assertEqual(r.status_code, 201, r.content)
        self.assertIsNotNone(Payment.objects.get(pk=r.data['payment']['id']).order.reviewed_at)
        cfg = MarketSettings.get()
        cfg.require_order_review = True
        cfg.save()
        r = self.order()
        self.assertEqual(r.status_code, 400)
        self.assertIn('I checked my order', str(r.data['reviewed']))

    def test_checkout_preview_lists_freshness_notes_and_rules(self):
        r = api(self.buyer).post('/api/market/delivery-options/',
                                 {'items': [{'product_id': self.p.pk, 'quantity': '1'}]}, format='json')
        self.assertEqual(r.status_code, 200, r.content)
        notes = r.data['before_you_order']
        self.assertEqual(notes['items'][0]['condition_note'], 'Small, some marks')
        self.assertTrue(any('not a reason for a refund' in x for x in notes['rules']))

    def test_paid_order_cancel_only_within_the_window(self):
        r = self.order()
        p = Payment.objects.get(pk=r.data['payment']['id'])
        api(self.buyer).post(f'/api/payments/{p.pk}/proof/', {'reference': '3333333333', 'receipt': receipt()},
                             format='multipart')
        services.confirm_manually(p, self.staff)
        Order.objects.filter(pk=p.order_id).update(created_at=timezone.now() - timedelta(minutes=61))
        r = api(self.buyer).post(f'/api/orders/{p.order_id}/cancel/')
        self.assertEqual((r.status_code, r.data.get('code')), (400, 'CANCEL_WINDOW_OVER'))
        Order.objects.filter(pk=p.order_id).update(created_at=timezone.now() - timedelta(minutes=10))
        self.assertEqual(api(self.buyer).post(f'/api/orders/{p.order_id}/cancel/').status_code, 200)

    def test_other_is_not_a_refund_reason(self):
        from .views import DisputeInput

        s = DisputeInput(data={'reason': 'OTHER', 'photo': receipt()})
        self.assertFalse(s.is_valid())
        self.assertIn('message the farmer', str(s.errors['reason']))


class SeatTrialOncePerPhoneTests(TestCase):

    def test_second_account_same_number_gets_no_free_month(self):
        a = seller('a@e.test')
        b = seller('b@e.test')  # the fixture gives both 09171234567
        self.assertEqual(api(a.user).post('/api/market/delivery-seat/', {'vehicle': 'tricycle'}).status_code, 200)
        r = api(b.user).post('/api/market/delivery-seat/', {'vehicle': 'tricycle'})
        self.assertEqual(r.status_code, 409)
        self.assertIn('mobile number', r.data['error'])
