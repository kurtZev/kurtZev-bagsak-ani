import hashlib
import hmac
import json
import time
from decimal import Decimal
from unittest import mock

from django.test import TestCase, override_settings
from rest_framework.test import APIClient

from market.testing import HERE, commodity, product, relax_trust, seller, user
from orders.models import Order

from .models import DeliveryBooking

CONF = dict(BAGSAKANI_DELIVERY_URL='https://delivery.test/functions/v1/partner',
            BAGSAKANI_DELIVERY_KEY='spd_test_key', BAGSAKANI_DELIVERY_WEBHOOK_SECRET='whsec_test')


def api(u):
    c = APIClient()
    c.force_authenticate(u)
    return c


class FakeDelivery:
    """Stands in for the partner API; records every call."""

    def __init__(self, riders=None):
        self.calls = []
        self.riders = riders or [{'rider_id': 7, 'name': 'Jose', 'vehicle_class': 'motorcycle'}]

    def __call__(self, method, url, json=None, timeout=None, headers=None):
        path = url.rsplit('/partner/', 1)[1]
        self.calls.append((method, path, json, headers))
        resp = mock.Mock()
        if path == 'requesters':
            resp.status_code, body = 200, {'requester_id': 1, 'status': 'approved'}
        elif path == 'quote':
            resp.status_code, body = 200, {'quoted_fare': '120.00', 'riders': self.riders, 'riders_available': 1}
        elif path == 'deliveries':
            resp.status_code, body = 201, {'delivery_id': 512, 'status': 'requested', 'quoted_fare': '120.00',
                                           'tracking_url': 'https://delivery.test/t/#abc'}
        else:
            resp.status_code, body = 200, {'ok': True}
        resp.json.return_value = body
        return resp

    def bodies(self, path):
        return [c[2] for c in self.calls if c[1] == path]


class DeliveryBase(TestCase):

    def setUp(self):
        relax_trust()
        self.fish = commodity('bangus', 'Bangus', needs_cold_chain=True, sector='FISHERIES', group='fish')
        self.farmer = seller('fisher@d.test')
        self.p = product(self.farmer, self.fish, qty='30', price='180.00')
        self.buyer = user('buyer@d.test')
        r = api(self.buyer).post('/api/orders/', {
            'items': [{'product_id': self.p.pk, 'quantity': '5'}], 'transaction_method': 'DELIVERY',
            'delivery_address': 'Jaro, Iloilo City', 'recipient_name': 'Ana',
            'delivery_latitude': str(HERE[0] + Decimal('0.02')), 'delivery_longitude': str(HERE[1]),
        }, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        self.order = Order.objects.get(pk=r.data['order']['id'])


class NotConfiguredTests(DeliveryBase):

    def test_says_not_available_and_breaks_nothing(self):
        self.assertFalse(APIClient().get('/api/delivery/status/').data['available'])
        r = api(self.farmer.user).post(f'/api/delivery/orders/{self.order.pk}/book/', {'mode': 'OPEN_RIDER'})
        self.assertEqual((r.status_code, r.data['error_code']), (503, 'DELIVERY_NOT_AVAILABLE'))


@override_settings(**CONF)
class BookingTests(DeliveryBase):

    def test_open_rider_booking_with_cold_box_and_cod(self):
        fake = FakeDelivery()
        with mock.patch('delivery_link.client.requests.request', fake):
            r = api(self.farmer.user).post(f'/api/delivery/orders/{self.order.pk}/book/', {'mode': 'OPEN_RIDER'})
            self.assertEqual(r.status_code, 201, r.data)
            again = api(self.farmer.user).post(f'/api/delivery/orders/{self.order.pk}/book/', {'mode': 'OPEN_RIDER'})
        self.assertEqual(again.status_code, 200)
        self.assertEqual(len(fake.bodies('deliveries')), 1)
        req = fake.bodies('requesters')[0]
        self.assertEqual(req['group_ref'], f'bagsakani-farmer:{self.farmer.pk}')
        body = fake.bodies('deliveries')[0]
        self.assertTrue(body['requirements']['cold_box'])
        self.assertEqual(body['cod_amount'], float(Decimal('900.00') + self.order.shipping_fee))

    def test_cash_on_delivery_is_the_order_total_after_discount_and_buyer_fee(self):
        # A Senior member's 5% and the buyer fee: the rider collects what her order says.
        self.order.member_discount_amount = Decimal('45.00')
        self.order.buyer_platform_fee = Decimal('10.00')
        self.order.total_amount = self.order.subtotal - Decimal('45.00') + self.order.shipping_fee + Decimal('10.00')
        self.order.save()
        fake = FakeDelivery()
        with mock.patch('delivery_link.client.requests.request', fake):
            r = api(self.farmer.user).post(f'/api/delivery/orders/{self.order.pk}/book/', {'mode': 'OPEN_RIDER'})
            self.assertEqual(r.status_code, 201, r.data)
        body = fake.bodies('deliveries')[0]
        self.assertEqual(Decimal(str(body['cod_amount'])), self.order.total_amount)
        self.assertEqual(body['requested_by'], f'bagsakani-user-{self.farmer.user_id}')
        self.assertNotIn('rider_id', body)
        self.assertEqual(fake.calls[0][3]['X-Partner-Key'], 'spd_test_key')
        self.assertEqual(r.data['tracking_url'], 'https://delivery.test/t/#abc')

    def test_own_vehicle_needs_a_registered_own_vehicle(self):
        with mock.patch('delivery_link.client.requests.request', FakeDelivery()):
            r = api(self.farmer.user).post(f'/api/delivery/orders/{self.order.pk}/book/', {'mode': 'OWN_VEHICLE'})
        self.assertEqual(r.status_code, 409)
        self.assertIn('own vehicle', r.data['detail'])
        fake = FakeDelivery(riders=[{'rider_id': 3, 'own': False}, {'rider_id': 9, 'own': True}])
        with mock.patch('delivery_link.client.requests.request', fake):
            r = api(self.farmer.user).post(f'/api/delivery/orders/{self.order.pk}/book/', {'mode': 'OWN_VEHICLE'})
        self.assertEqual(r.status_code, 201, r.data)
        body = fake.bodies('deliveries')[0]
        self.assertEqual((body['rider_id'], body['self_delivery']), (9, True))

    def test_own_vehicle_fee_on_the_fare_follows_the_setting_and_is_charged_once_delivered(self):
        from market.models import MarketSettings, SellerBalanceEntry

        own = FakeDelivery(riders=[{'rider_id': 9, 'own': True}])
        with mock.patch('delivery_link.client.requests.request', own):
            q = api(self.farmer.user).post(f'/api/delivery/orders/{self.order.pk}/quote/', {'mode': 'OWN_VEHICLE'})
        self.assertEqual(q.status_code, 200, q.data)
        self.assertEqual((q.data['own_vehicle_fee_rate'], q.data['own_vehicle_fee']), ('0.00', '0.00'))
        cfg = MarketSettings.get()
        cfg.own_vehicle_delivery_commission_percent = Decimal('5.00')
        cfg.save()
        with mock.patch('delivery_link.client.requests.request', own):
            q = api(self.farmer.user).post(f'/api/delivery/orders/{self.order.pk}/quote/', {'mode': 'OWN_VEHICLE'})
            r = api(self.farmer.user).post(f'/api/delivery/orders/{self.order.pk}/book/', {'mode': 'OWN_VEHICLE'})
        self.assertEqual(q.data['own_vehicle_fee'], '6.00')  # 5% of the ₱120 fare
        self.assertEqual(r.data['own_vehicle_fee'], '6.00')
        b = DeliveryBooking.objects.get(pk=r.data['id'])
        # The rate is frozen at booking; the final fare sets the pesos.
        cfg.own_vehicle_delivery_commission_percent = Decimal('9.00')
        cfg.save()
        from .services import apply_event

        ev = {'event': 'delivery.status_changed', 'delivery_id': b.delivery_id, 'status': 'delivered',
              'fare_amount': '100.00', 'occurred_at': '2026-12-09T09:15:02+00:00'}
        apply_event(ev, 'own-1')
        apply_event(dict(ev, status='delivered'), 'own-2')
        rows = SellerBalanceEntry.objects.filter(seller=self.farmer, kind=SellerBalanceEntry.Kind.OWN_VEHICLE_FEE)
        self.assertEqual([r.amount for r in rows], [Decimal('-5.00')])
        self.assertIn('delivery fare (own vehicle)', rows[0].note)

    def test_open_rider_and_zero_rate_charge_nothing_on_the_fare(self):
        from market.models import SellerBalanceEntry

        with mock.patch('delivery_link.client.requests.request', FakeDelivery()):
            r = api(self.farmer.user).post(f'/api/delivery/orders/{self.order.pk}/book/', {'mode': 'OPEN_RIDER'})
        self.assertIsNone(r.data['own_vehicle_fee'])
        from .services import apply_event

        apply_event({'event': 'delivery.status_changed', 'delivery_id': 512, 'status': 'delivered',
                     'fare_amount': '120.00'}, 'or-1')
        self.assertFalse(SellerBalanceEntry.objects.filter(kind=SellerBalanceEntry.Kind.OWN_VEHICLE_FEE).exists())

    def test_only_this_orders_farmer_can_book(self):
        other = seller('other@d.test')
        r = api(other.user).post(f'/api/delivery/orders/{self.order.pk}/book/', {'mode': 'OPEN_RIDER'})
        self.assertEqual(r.status_code, 404)

    def test_pickup_order_cannot_be_booked(self):
        self.order.transaction_method = Order.TransactionMethod.PICKUP
        self.order.save()
        with mock.patch('delivery_link.client.requests.request', FakeDelivery()):
            r = api(self.farmer.user).post(f'/api/delivery/orders/{self.order.pk}/book/', {'mode': 'OPEN_RIDER'})
        self.assertEqual(r.status_code, 409)


@override_settings(**CONF)
class WebhookTests(DeliveryBase):

    def setUp(self):
        super().setUp()
        self.booking = DeliveryBooking.objects.create(order=self.order, seller=self.farmer, mode='OPEN_RIDER',
                                                      delivery_id=512)

    def push(self, event, nid, t=None, secret='whsec_test'):
        raw = json.dumps(event).encode()
        t = int(t if t is not None else time.time())
        sig = hmac.new(secret.encode(), f'{t}.'.encode() + raw, hashlib.sha256).hexdigest()
        return APIClient().post('/api/delivery/webhook/', data=raw, content_type='application/json',
                                HTTP_X_SMARTPATH_SIGNATURE=f't={t},v1={sig}', HTTP_X_SMARTPATH_NOTIFICATION_ID=nid)

    def ev(self, status):
        return {'event': 'delivery.status_changed', 'delivery_id': 512, 'status': status,
                'rider': {'name': 'Jose'}, 'fare_amount': '120.00', 'occurred_at': '2026-12-09T09:15:02+00:00'}

    def test_signed_push_moves_the_order_and_is_idempotent(self):
        r = self.push(self.ev('picked_up'), 'n1')
        self.assertEqual((r.status_code, r.data['result']), (200, 'ok'))
        self.order.refresh_from_db()
        self.booking.refresh_from_db()
        self.assertEqual((self.order.status, self.booking.status), (Order.Status.TO_RECEIVE, 'picked_up'))
        self.assertEqual(self.push(self.ev('picked_up'), 'n1').data['result'], 'duplicate')
        # An older status arriving late never moves it back.
        self.assertEqual(self.push(self.ev('accepted'), 'n0').data['result'], 'ignored')
        self.booking.refresh_from_db()
        self.assertEqual(self.booking.status, 'picked_up')

    def test_bad_or_stale_signature_is_refused(self):
        self.assertEqual(self.push(self.ev('delivered'), 'x1', secret='wrong').status_code, 401)
        self.assertEqual(self.push(self.ev('delivered'), 'x2', t=time.time() - 600).status_code, 401)
        self.booking.refresh_from_db()
        self.assertEqual(self.booking.status, 'requested')

    def test_ping(self):
        self.assertTrue(self.push({'event': 'ping'}, 'p1').data['pong'])


@override_settings(**CONF)
class GoodsPhotosTests(DeliveryBase):
    """The rider's photos of the goods, shown to the buyer, that farmer and staff only."""

    URL_PICK = 'https://delivery.test/storage/v1/object/sign/pod/512/pickup-1.jpg?token=a'
    URL_HAND = 'https://delivery.test/storage/v1/object/sign/pod/512/handover-1.jpg?token=b'

    def setUp(self):
        super().setUp()
        from django.core.cache import cache

        cache.clear()
        self.booking = DeliveryBooking.objects.create(order=self.order, seller=self.farmer, mode='OPEN_RIDER',
                                                      delivery_id=512, status='picked_up')
        self.url = f'/api/delivery/orders/{self.order.pk}/goods-photos/'

    def photos(self, handover=True):
        return {'pickup': {'url': self.URL_PICK, 'at': '2026-12-09T06:14:00Z'},
                'handover': {'url': self.URL_HAND, 'at': '2026-12-09T07:02:00Z'} if handover else None,
                'expires_in': 600}

    def test_buyer_and_farmer_see_both_photos_with_times(self):
        with mock.patch('delivery_link.client.goods_photos', return_value=self.photos()) as call:
            for who in (self.buyer, self.farmer.user):
                r = api(who).get(self.url)
                self.assertEqual(r.status_code, 200, r.data)
                d = r.data['deliveries'][0]
                self.assertEqual((d['pickup']['url'], d['pickup']['at']), (self.URL_PICK, '2026-12-09T06:14:00Z'))
                self.assertEqual(d['handover']['url'], self.URL_HAND)
                self.assertTrue(d['expires_at'] and d['available'])
        call.assert_called_once_with(512)  # second read came from the short cache

    def test_staff_see_it_and_strangers_do_not(self):
        staff = user('staff@d.test', is_staff=True)
        stranger = user('stranger@d.test')
        other_farm = seller('other@d.test')
        with mock.patch('delivery_link.client.goods_photos', return_value=self.photos()):
            self.assertEqual(api(staff).get(self.url).status_code, 200)
            self.assertEqual(api(stranger).get(self.url).status_code, 404)
            self.assertEqual(api(other_farm.user).get(self.url).status_code, 404)
            self.assertEqual(APIClient().get(self.url).status_code, 401)

    def test_link_is_not_cached_past_its_expiry_nor_while_a_photo_is_missing(self):
        with mock.patch('delivery_link.client.goods_photos', return_value=self.photos(handover=False)) as call:
            r1 = api(self.buyer).get(self.url).data['deliveries'][0]
            api(self.buyer).get(self.url)
        self.assertIsNone(r1['handover'])
        self.assertEqual(call.call_count, 2)  # hand-over photo may come any minute
        short = dict(self.photos(), expires_in=60)  # shorter than the safety margin
        with mock.patch('delivery_link.client.goods_photos', return_value=short) as call:
            api(self.buyer).get(self.url)
            api(self.buyer).get(self.url)
        self.assertEqual(call.call_count, 2)

    def test_no_delivery_or_too_early_or_service_down_is_graceful(self):
        from . import client

        self.booking.status = 'accepted'
        self.booking.save()
        with mock.patch('delivery_link.client.goods_photos') as call:
            d = api(self.buyer).get(self.url).data['deliveries'][0]
        call.assert_not_called()
        self.assertEqual((d['pickup'], d['handover'], d['available']), (None, None, True))
        self.booking.status = 'delivered'
        self.booking.save()
        with mock.patch('delivery_link.client.goods_photos', side_effect=client.DeliveryError(502, 'down')):
            d = api(self.buyer).get(self.url).data['deliveries'][0]
        self.assertEqual((d['pickup'], d['available']), (None, False))
        self.booking.status = 'cancelled'
        self.booking.save()
        self.assertEqual(api(self.buyer).get(self.url).data['deliveries'], [])

    def test_client_calls_the_partner_route(self):
        fake = FakeDelivery()
        with mock.patch('delivery_link.client.requests.request', fake):
            from . import client

            client.goods_photos(512)
        self.assertEqual(fake.calls[0][:2], ('GET', 'deliveries/512/goods-photos'))
