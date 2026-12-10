"""
Confirm first, pay, then the rider (owner 2026-12-10; smartpath-delivery
docs/CONFIRM_FIRST.md). BagsakAni Delivery is faked at the HTTP edge
(delivery_link.client._call), so every BagsakAni step runs for real.
"""
from datetime import timedelta
from decimal import Decimal
from unittest import mock

from django.contrib.auth.models import Group
from django.core.cache import cache
from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient

from accounts.roles import SUPPORT_GROUP
from escrow import services as escrow
from escrow.models import Payment, Refund
from escrow.tests_pay_to_account import OFF, account
from market.models import DeliverySeatSubscription
from market.testing import commodity, product, relax_trust, seller, user
from orders.models import Order, OrderEvent

from . import client, flow, services, staff
from .models import DeliveryBooking
from .tests import CONF

BUYER = ('10.900000', '122.560000')


def api(u):
    c = APIClient()
    c.force_authenticate(u)
    return c


class FakeDelivery:
    """The partner API as CONFIRM_FIRST.md describes it."""

    def __init__(self):
        self.calls = []
        self.fare = '120.00'
        self.day = {'fare': '72.00', 'slots': [
            {'from': '2030-01-12T00:00:00+00:00', 'to': '2030-01-12T04:00:00+00:00', 'label': 'Sat 8-12',
             'open': True},
            {'from': '2030-01-19T00:00:00+00:00', 'to': '2030-01-19T04:00:00+00:00', 'label': 'Sat 8-12',
             'open': False, 'full': True}]}
        self.handled_by = {'kind': 'group', 'name': 'Jaro', 'app': 'bagsakani'}
        self.possible = True
        self.confirm_first = True
        self.jobs = {}
        self.next_id = 500

    def __call__(self, method, path, body=None, fleet='farmer'):
        self.calls.append((method, path, body))
        if path == 'requesters':
            return {'ok': True}
        if path.startswith('requesters/') and path.endswith('/login-link'):
            return {'url': 'https://delivery.test/l/one-time', 'expires_at': '2030-01-01T00:10:00Z',
                    'apps': body.get('apps')}
        if path == 'riders/invite':
            return {'code': 'RIDE-4821', 'expires_at': '2030-01-08T00:00:00Z', 'for': body['for'], 'seats': 1,
                    'seats_used': 0}
        if path == 'quote':
            if not self.possible:
                return {'delivery_possible': False, 'handled_by': {'kind': 'none'}, 'reason': (
                    'No delivery group serves this pickup point yet, and the seller has no own-vehicle seat. '
                    'The buyer can pick up.')}
            return {'quoted_fare': self.fare, 'distance_km': 6.2, 'delivery_day': self.day,
                    'handled_by': self.handled_by, 'riders': []}
        if path == 'deliveries':
            self.next_id += 1
            job = {'delivery_id': self.next_id, 'status': 'requested', 'quoted_fare': self.fare,
                   'tracking_url': f'https://delivery.test/t/{self.next_id}', 'body': body}
            if self.confirm_first and body.get('confirm_first'):
                job.update(hold='coordinator', confirm_by=(timezone.now() + timedelta(hours=2)).isoformat())
            self.jobs[self.next_id] = job
            return dict(job)
        did = int(path.split('/')[1])
        job = self.jobs[did]
        if path.endswith('/confirm'):
            if job.get('hold') != 'coordinator':
                raise client.DeliveryError(409, 'Not waiting to be accepted.')
            job.update(hold='payment', confirmed={'at': timezone.now().isoformat(), 'by': 'Area coordinator',
                                                  'window_from': body['scheduled_for'],
                                                  'window_to': body['deliver_by'],
                                                  'rider': {'rider_id': body['rider_id'], 'name': 'Rider Ben'}})
            return dict(job, price_changed=False)
        if path.endswith('/not-available'):
            job.update(status='unavailable', hold=None, unavailable_reason=body.get('reason'))
            return dict(job)
        if path.endswith('/release'):
            if job.get('hold') != 'payment':
                raise client.DeliveryError(409, 'Not waiting for payment.')
            job['hold'] = None
            return dict(job)
        if path.endswith('/cancel'):
            job.update(status='cancelled', hold=None)
            return dict(job)
        if method == 'GET':
            return dict(job)
        raise AssertionError(path)

    def paths(self, end):
        return [c for c in self.calls if c[1].endswith(end)]


def webhook(did, n, **event):
    body = {'event': 'delivery.status_changed', 'delivery_id': did, 'status': 'requested'}
    body.update(event)
    return services.apply_event(body, notification_id=f'n-{did}-{n}')


@override_settings(**CONF, **OFF)
class ConfirmFirstTestCase(TestCase):

    def setUp(self):
        cache.clear()
        relax_trust()
        account()
        self.fake = FakeDelivery()
        p = mock.patch('delivery_link.client._call', side_effect=self.fake)
        p.start()
        self.addCleanup(p.stop)
        self.tomato = commodity()
        self.farmer = seller('farm@cf.test')
        self.p = product(self.farmer, self.tomato, qty='100', price='100.00')
        self.buyer = user('buyer@cf.test', name='Ana', phone='09170001111')
        self.staff_user = user('staff@cf.test', name='Staff', is_staff=True)

    def checkout(self, choice='deliver', payment='ONLINE', slot=None, qty='3'):
        body = {'items': [{'product_id': self.p.pk, 'quantity': qty}], 'payment_method': payment,
                'recipient_name': 'Ana', 'recipient_phone': '09170001111', 'delivery_address': 'Purok 2, Jaro',
                'delivery_latitude': BUYER[0], 'delivery_longitude': BUYER[1],
                'farm_delivery': {str(self.farmer.pk): choice}}
        if slot:
            body['farm_slot'] = {str(self.farmer.pk): slot}
        with self.captureOnCommitCallbacks(execute=True):
            r = api(self.buyer).post('/api/orders/', body, format='json')
        return r

    def placed(self, **kw):
        r = self.checkout(**kw)
        self.assertEqual(r.status_code, 201, r.content)
        return Order.objects.get(pk=r.data['order']['id']), r

    def accept(self, order, n=1):
        b = DeliveryBooking.objects.get(order=order)
        start = timezone.now() + timedelta(hours=3)
        self.fake.jobs[b.delivery_id].update(hold='payment', confirmed={
            'at': timezone.now().isoformat(), 'by': 'Area coordinator', 'window_from': start.isoformat(),
            'window_to': (start + timedelta(hours=1)).isoformat(), 'rider': {'rider_id': 7, 'name': 'Rider Ben'}})
        with self.captureOnCommitCallbacks(execute=True):
            webhook(b.delivery_id, n, hold='payment', confirmed=self.fake.jobs[b.delivery_id]['confirmed'],
                    rider={'rider_id': 7, 'name': 'Rider Ben', 'phone': '09179990000'})
        order.refresh_from_db()
        return b

    def pay(self, order):
        with self.captureOnCommitCallbacks(execute=True):
            p = escrow.ensure_order_checkout(order)
            escrow.confirm_manually(p, self.staff_user, '9988776655')
        order.refresh_from_db()


class CheckoutPriceTests(ConfirmFirstTestCase):

    def options(self):
        return api(self.buyer).post('/api/market/delivery-options/', {
            'items': [{'product_id': self.p.pk, 'quantity': '3'}], 'lat': BUYER[0], 'lng': BUYER[1]},
            format='json').data['farms'][0]['options']

    def test_pickup_free_deliver_has_two_computed_prices_and_who_delivers(self):
        o = self.options()
        self.assertEqual(o['pickup'], {'available': True, 'fee': '0.00'})
        self.assertTrue(o['deliver']['available'])
        self.assertEqual(o['deliver']['fee'], '120.00')
        self.assertEqual(o['deliver']['day']['fee'], '72.00')
        self.assertEqual([s['from'] for s in o['deliver']['day']['slots']], ['2030-01-12T00:00:00+00:00'],
                         'a full day is not offered')
        self.assertEqual(o['deliver']['delivered_by'], {'kind': 'group', 'name': 'Jaro'})
        self.assertFalse(o['group']['available'])

    def test_nobody_can_deliver_means_pick_up_only(self):
        self.fake.possible = False
        o = self.options()
        self.assertFalse(o['deliver']['available'])
        self.assertEqual(o['deliver']['reason'], 'no_rider')
        self.assertTrue(o['deliver']['message'].startswith('No delivery group serves this pickup point'))
        r = self.checkout()
        self.assertEqual(r.status_code, 400)
        self.assertEqual(Order.objects.count(), 0)

    def test_a_delivery_is_never_free(self):
        for fare in ('0', '0.00', None, ''):
            cache.clear()
            self.fake.fare = fare
            o = self.options()
            self.assertFalse(o['deliver']['available'], fare)
            self.assertEqual(o['deliver']['reason'], 'no_price')
            r = self.checkout()
            self.assertEqual(r.status_code, 400, fare)
        self.assertEqual(Order.objects.count(), 0)

    def test_delivery_day_price_and_a_full_day_is_refused(self):
        order, _ = self.placed(slot='2030-01-12T00:00:00+00:00')
        c = order.delivery_choices[0]
        self.assertEqual((c['fee'], c['service'], c['slot']), ('72.00', 'run', '2030-01-12T00:00:00+00:00'))
        self.assertEqual(self.fake.paths('deliveries')[-1][2]['run_slot'], '2030-01-12T00:00:00+00:00')
        r = self.checkout(slot='2030-01-19T00:00:00+00:00')
        self.assertEqual(r.status_code, 400)
        self.assertIn('full or closed', str(r.data))

    def test_group_rider_never_carries_cash(self):
        r = self.checkout(payment='COD')
        self.assertEqual(r.status_code, 400)
        self.assertIn('paid in the app', str(r.data))


class NotPayableUntilDecidedTests(ConfirmFirstTestCase):

    def test_order_waits_for_the_delivery_then_she_pays_and_the_rider_goes(self):
        order, r = self.placed()
        self.assertEqual(r.data['payment']['status'], 'WAITING_DELIVERY')
        self.assertTrue(order.awaiting_delivery)
        self.assertEqual(order.shipping_fee, Decimal('120.00'))
        self.assertEqual(order.total_amount, Decimal('420.00'))
        b = DeliveryBooking.objects.get(order=order)
        self.assertEqual((b.confirm_first, b.hold, b.mode), (True, 'coordinator', DeliveryBooking.Mode.OPEN_RIDER))
        body = self.fake.paths('deliveries')[0][2]
        self.assertTrue(body['confirm_first'])
        self.assertNotIn('rider_id', body, 'Delivery routes the job itself')
        # Not payable before the delivery is decided.
        with self.assertRaises(escrow.EscrowError):
            escrow.ensure_order_checkout(order)
        r = api(self.buyer).post(f'/api/payments/orders/{order.pk}/checkout/')
        self.assertGreaterEqual(r.status_code, 400)
        self.assertFalse(Payment.objects.filter(order=order).exists())
        data = api(self.buyer).get(f'/api/orders/{order.pk}/').data
        self.assertFalse(data['payable'])
        self.assertIsNotNone(data['waiting_delivery_until'])
        self.assertEqual(data['delivery_farms'][0]['delivered_by'], {'kind': 'group', 'name': 'Jaro'})
        # The coordinator accepts: now she can pay; the clock starts now.
        self.accept(order)
        self.assertFalse(order.awaiting_delivery)
        self.assertEqual(order.delivery_choices[0]['state'], 'confirmed')
        self.assertEqual(order.delivery_choices[0]['rider_name'], 'Rider Ben')
        data = api(self.buyer).get(f'/api/orders/{order.pk}/').data
        self.assertTrue(data['payable'])
        self.assertIsNotNone(data['pay_by'])
        self.assertEqual(self.fake.paths('/release'), [], 'no rider before she pays')
        self.pay(order)
        self.assertEqual(order.status, Order.Status.TO_SHIP)
        self.assertEqual(len(self.fake.paths('/release')), 1)
        b.refresh_from_db()
        self.assertEqual((b.hold, order.delivery_choices[0]['state']), ('', 'released'))
        kinds = list(OrderEvent.objects.filter(order=order).values_list('kind', flat=True))
        for k in ('placed', 'delivery_booked', 'delivery_accepted', 'pay_open', 'paid', 'released'):
            self.assertIn(k, kinds)

    def test_after_release_the_buyer_sees_the_hand_over_pin_and_where_the_rider_is(self):
        order, _ = self.placed()
        b = self.accept(order)
        self.pay(order)
        b.refresh_from_db()
        b.delivery_pin, b.status = '4821', 'picked_up'
        b.save(update_fields=['delivery_pin', 'status'])
        farm = api(self.buyer).get(f'/api/orders/{order.pk}/').data['delivery_farms'][0]
        self.assertEqual((farm['pin'], farm['pin_for'], farm['booking_status']), ('4821', 'buyer', 'picked_up'))
        # The farmer's view of the same order never carries the buyer's code.
        seen = api(self.farmer.user).get(f'/api/orders/{order.pk}/').data['delivery_farms'][0]
        self.assertIsNone(seen.get('pin'))

    def test_delivered_says_so_until_she_taps_received(self):
        order, _ = self.placed()
        b = self.accept(order)
        self.pay(order)
        with self.captureOnCommitCallbacks(execute=True):
            webhook(b.delivery_id, 3, status='picked_up')
        seen = api(self.buyer).get(f'/api/orders/{order.pk}/').data
        self.assertEqual((seen['status'], seen['goods_delivered']), ('TO_RECEIVE', False))
        with self.captureOnCommitCallbacks(execute=True):
            webhook(b.delivery_id, 4, status='delivered')
        seen = api(self.buyer).get(f'/api/orders/{order.pk}/').data
        self.assertEqual((seen['status'], seen['goods_delivered']), ('TO_RECEIVE', True))

    def test_not_available_turns_the_farm_into_pick_up_and_she_pays_goods_only(self):
        order, _ = self.placed()
        b = DeliveryBooking.objects.get(order=order)
        with self.captureOnCommitCallbacks(execute=True):
            webhook(b.delivery_id, 1, status='unavailable', hold=None,
                    unavailable_reason='The coordinator did not answer in time.')
        order.refresh_from_db()
        self.assertFalse(order.awaiting_delivery)
        self.assertEqual((order.shipping_fee, order.total_amount), (Decimal('0.00'), Decimal('300.00')))
        self.assertEqual(order.transaction_method, Order.TransactionMethod.PICKUP)
        c = order.delivery_choices[0]
        self.assertEqual((c['method'], c['state'], c['was_fee']), ('pickup', 'pickup', '120.00'))
        p = escrow.ensure_order_checkout(order)
        self.assertEqual(p.amount, Decimal('300.00'))
        self.assertFalse(Refund.objects.exists(), 'nothing was paid, nothing to refund')

    def test_she_chooses_pick_up_after_accept_the_job_is_cancelled_and_the_payment_follows(self):
        order, _ = self.placed()
        b = self.accept(order)
        p = escrow.ensure_order_checkout(order)
        self.assertEqual(p.amount, Decimal('420.00'))
        r = api(self.buyer).post(f'/api/delivery/orders/{order.pk}/pickup-instead/',
                                 {'seller_id': self.farmer.pk}, format='json')
        self.assertEqual(r.status_code, 200, r.content)
        self.assertEqual(r.data['total_amount'], '300.00')
        self.assertEqual(len(self.fake.paths('/cancel')), 1)
        b.refresh_from_db()
        self.assertEqual(b.status, 'cancelled')
        p2 = escrow.ensure_order_checkout(Order.objects.get(pk=order.pk))
        self.assertEqual(p2.amount, Decimal('300.00'))
        self.assertNotEqual(p.pk, p2.pk)
        # Someone else's order: no.
        other = user('other@cf.test')
        r = api(other).post(f'/api/delivery/orders/{order.pk}/pickup-instead/', {'seller_id': self.farmer.pk},
                            format='json')
        self.assertEqual(r.status_code, 404)

    def test_not_paid_in_time_cancels_the_order_and_its_job(self):
        order, _ = self.placed()
        self.accept(order)
        later = timezone.now() + timedelta(minutes=181)
        with self.captureOnCommitCallbacks(execute=True):
            self.assertEqual(escrow.expire_unpaid_orders(now=later), 1)
        order.refresh_from_db()
        self.assertEqual(order.status, Order.Status.CANCELLED)
        self.assertEqual(DeliveryBooking.objects.get(order=order).status, 'cancelled')
        self.assertEqual(len(self.fake.paths('/cancel')), 1)

    def test_waiting_order_is_never_cancelled_by_the_pay_clock(self):
        order, _ = self.placed()
        Order.objects.filter(pk=order.pk).update(created_at=timezone.now() - timedelta(hours=5))
        self.assertEqual(escrow.expire_unpaid_orders(), 0)

    def test_rider_fails_after_payment_fee_back_goods_wait_for_pick_up(self):
        order, _ = self.placed()
        b = self.accept(order)
        self.pay(order)
        with self.captureOnCommitCallbacks(execute=True):
            webhook(b.delivery_id, 3, status='accepted')
            webhook(b.delivery_id, 4, status='failed', failure_reason='Rider motorbike broke down')
        order.refresh_from_db()
        self.assertEqual(order.delivery_choices[0]['state'], 'pickup')
        refund = Refund.objects.get()
        self.assertEqual(refund.amount, Decimal('120.00'))
        self.assertIn('Delivery fee back', refund.reason)

    def test_old_delivery_server_without_confirm_first_falls_back(self):
        self.fake.confirm_first = False
        order, _ = self.placed()
        order.refresh_from_db()
        self.assertFalse(order.awaiting_delivery, 'payable at once, as before')
        self.assertEqual(order.delivery_choices[0]['state'], 'legacy')
        self.assertEqual(len(self.fake.paths('/cancel')), 1, 'the job booked without a hold is taken back')
        self.assertEqual(DeliveryBooking.objects.count(), 0)


class FarmerOwnVehicleTests(ConfirmFirstTestCase):

    def setUp(self):
        super().setUp()
        now = timezone.now()
        DeliverySeatSubscription.objects.create(
            kind=DeliverySeatSubscription.SeatKind.FARMER_OWN_VEHICLE, seller=self.farmer,
            starts_at=now - timedelta(days=1), ends_at=now + timedelta(days=29), vehicle='tricycle')
        self.fake.handled_by = {'kind': 'own_vehicle', 'name': 'Farm farm'}

    def test_cash_on_delivery_is_released_right_after_he_accepts(self):
        order, _ = self.placed(payment='COD')
        b = DeliveryBooking.objects.get(order=order)
        self.assertEqual(b.mode, DeliveryBooking.Mode.OWN_VEHICLE)
        self.assertEqual(order.delivery_choices[0]['delivered_by'], {'kind': 'farmer', 'name': ''})
        self.accept(order)
        b.refresh_from_db()
        self.assertEqual(b.hold, '')
        self.assertEqual(len(self.fake.paths('/release')), 1)

    def test_seat_goes_to_delivery_and_open_my_deliveries_gives_a_one_time_link(self):
        services.ensure_requester(self.farmer)
        reg = self.fake.paths('requesters')[-1][2]
        self.assertIs(reg['own_vehicle_seat'], True)
        r = api(self.farmer.user).get('/api/delivery/my-deliveries-link/')
        self.assertTrue(r.data['available'])
        r = api(self.farmer.user).post('/api/delivery/my-deliveries-link/')
        self.assertEqual(r.status_code, 200, r.content)
        self.assertEqual(r.data['url'], 'https://delivery.test/l/one-time')
        self.assertEqual(self.fake.paths('/login-link')[-1][2], {'apps': ['bagsakani']})
        r = api(self.farmer.user).post('/api/delivery/rider-invite/')
        self.assertEqual(r.data['code'], 'RIDE-4821')
        self.assertEqual(self.fake.paths('riders/invite')[-1][2]['for'], 'own_vehicle')
        other = seller('noseat@cf.test')
        r = api(other.user).post('/api/delivery/my-deliveries-link/')
        self.assertEqual(r.status_code, 403)
        self.assertEqual(api(other.user).post('/api/delivery/rider-invite/').status_code, 403)
        services.ensure_requester(other)
        self.assertIs(self.fake.paths('requesters')[-1][2]['own_vehicle_seat'], False)

    def test_delivery_fee_is_not_part_of_the_sale_fee(self):
        order, _ = self.placed(payment='COD')
        item = order.items.get()
        if item.commission_amount is not None:
            self.assertEqual(item.commission_amount,
                             (item.total_price * item.commission_rate / 100).quantize(Decimal('0.01')))
        self.assertEqual(order.subtotal + order.shipping_fee, order.total_amount + order.member_discount_amount
                         - order.buyer_platform_fee)


class StaffTests(ConfirmFirstTestCase):

    def setUp(self):
        super().setUp()
        self.boss = user('boss@cf.test', name='Owner', is_staff=True, is_superuser=True)
        self.support = user('help@cf.test', name='Help', is_staff=True)
        self.support.groups.add(Group.objects.get_or_create(name=SUPPORT_GROUP)[0])

    def test_support_reads_history_and_stuck_but_cannot_override(self):
        order, _ = self.placed()
        r = api(self.support).get(f'/api/admin/orders/{order.pk}/history/')
        self.assertEqual(r.status_code, 200)
        self.assertIn('delivery_booked', [e['kind'] for e in r.data['events']])
        self.assertEqual(api(self.support).get('/api/admin/orders/stuck/').status_code, 200)
        r = api(self.support).post(f'/api/admin/orders/{order.pk}/override/',
                                   {'action': 'not_available', 'seller_id': self.farmer.pk, 'reason': 'No rider today'},
                                   format='json')
        self.assertEqual(r.status_code, 403)
        r = api(self.staff_user).post(f'/api/admin/orders/{order.pk}/override/',
                                      {'action': 'cancel', 'reason': 'Buyer asked by phone'}, format='json')
        self.assertEqual(r.status_code, 403, 'only a super admin')
        self.assertEqual(api(self.buyer).get(f'/api/admin/orders/{order.pk}/history/').status_code, 403)
        self.assertTrue(Order.objects.get(pk=order.pk).awaiting_delivery)

    def test_super_admin_accepts_on_behalf_with_a_reason(self):
        order, _ = self.placed()
        start = (timezone.now() + timedelta(hours=2)).isoformat()
        end = (timezone.now() + timedelta(hours=3)).isoformat()
        r = api(self.boss).post(f'/api/admin/orders/{order.pk}/override/',
                                {'action': 'accept', 'seller_id': self.farmer.pk, 'reason': 'ok'}, format='json')
        self.assertEqual(r.status_code, 400, 'a real reason is required')
        r = api(self.boss).post(f'/api/admin/orders/{order.pk}/override/',
                                {'action': 'accept', 'seller_id': self.farmer.pk, 'window_from': start,
                                 'window_to': end, 'rider_id': 7, 'reason': 'Coordinator is sick today'},
                                format='json')
        self.assertEqual(r.status_code, 200, r.content)
        self.assertEqual(self.fake.paths('/confirm')[0][2]['rider_id'], 7)
        order.refresh_from_db()
        self.assertFalse(order.awaiting_delivery)
        ev = OrderEvent.objects.get(order=order, kind='override')
        self.assertEqual((ev.by_user, ev.reason), (self.boss, 'Coordinator is sick today'))
        self.assertTrue(OrderEvent.objects.filter(order=order, kind='delivery_accepted', by_user=self.boss).exists())

    def test_super_admin_confirms_payment_and_refunds_the_fee_once(self):
        order, _ = self.placed()
        self.accept(order)
        with self.captureOnCommitCallbacks(execute=True):
            r = api(self.boss).post(f'/api/admin/orders/{order.pk}/override/',
                                    {'action': 'confirm_payment', 'reference': '5566778899',
                                     'reason': 'Checked the GCash history'}, format='json')
        self.assertEqual(r.status_code, 200, r.content)
        self.assertEqual(len(self.fake.paths('/release')), 1)
        body = {'action': 'refund_delivery_fee', 'seller_id': self.farmer.pk, 'reason': 'Rider came 2 days late'}
        self.assertEqual(api(self.boss).post(f'/api/admin/orders/{order.pk}/override/', body,
                                             format='json').status_code, 200)
        self.assertEqual(api(self.boss).post(f'/api/admin/orders/{order.pk}/override/', body,
                                             format='json').status_code, 409, 'once')
        self.assertEqual(Refund.objects.get().amount, Decimal('120.00'))

    def test_stuck_lists_old_steps_with_call_and_text_links(self):
        order, _ = self.placed()
        self.assertEqual(staff.stuck(), [], 'not yet 10 minutes')
        DeliveryBooking.objects.filter(order=order).update(created_at=timezone.now() - timedelta(minutes=12))
        rows = staff.stuck()
        self.assertEqual([r['step'] for r in rows], ['waiting_accept'])
        self.assertEqual(rows[0]['minutes'], 12)
        self.assertEqual(rows[0]['contacts']['buyer']['call'], 'tel:09170001111')
        self.assertTrue(rows[0]['contacts']['farmer']['text'].startswith('sms:09171234567?body='))
        self.accept(order)
        Order.objects.filter(pk=order.pk).update(payable_since=timezone.now() - timedelta(minutes=15))
        self.assertEqual([r['step'] for r in staff.stuck()], ['waiting_payment'])
        self.pay(order)
        DeliveryBooking.objects.filter(order=order).update(released_at=timezone.now() - timedelta(minutes=11))
        self.assertEqual([r['step'] for r in staff.stuck()], ['released_no_rider'])

    def test_admin_pages_open(self):
        order, _ = self.placed()
        for u in (self.boss, self.support):
            c = APIClient()
            c.force_login(u)
            self.assertEqual(c.get('/admin/orders/order/stuck/').status_code, 200)
        c = APIClient()
        c.force_login(self.boss)
        self.assertEqual(c.get(f'/admin/orders/order/{order.pk}/override/').status_code, 200)
        c.force_login(self.support)
        self.assertEqual(c.get(f'/admin/orders/order/{order.pk}/override/').status_code, 302)

    def test_staff_pages_have_the_how_it_works_panel(self):
        order, _ = self.placed()
        c = APIClient()
        c.force_login(self.boss)
        page = c.get('/admin/orders/order/stuck/').content.decode()
        self.assertIn('bk-guide-data', page)
        self.assertIn('New here? Show me how (2 minutes)', page)
        self.assertIn("As super admin you can do a step for someone", page)
        page = c.get(f'/admin/orders/order/{order.pk}/change/').content.decode()
        self.assertIn('Order history is at the bottom', page)
        self.assertIn('#events-group', page)
        self.assertIn('id="events-group"', page, 'the step points at the real history table')
        c.force_login(self.support)
        page = c.get('/admin/orders/order/stuck/').content.decode()
        self.assertIn('Only a BagsakAni super admin can do a step or move money.', page)
        self.assertNotIn('As super admin you can do a step', page)
