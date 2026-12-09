"""Tests for BagsakAni Delivery fare split (delivery_fare + service_fee) and fee_payment."""
from decimal import Decimal
from unittest.mock import patch

from django.test import TestCase

from delivery_link import client, services
from delivery_link.models import DeliveryBooking
from orders.models import Order, OrderItem
from products.models import Category, Product
from sellers.models import SellerProfile
from accounts.models import User


class FareSplitClientTests(TestCase):

    def test_parse_fare_split_with_split_fields(self):
        q, d, s = client.parse_fare_split({
            'quoted_fare': '75.00',
            'delivery_fare': '60.00',
            'service_fee': '15.00',
        })
        self.assertEqual((q, d, s), (Decimal('75.00'), Decimal('60.00'), Decimal('15.00')))

    def test_parse_fare_split_accepts_older_quote_without_split(self):
        q, d, s = client.parse_fare_split({'quoted_fare': '60.00'})
        self.assertEqual((q, d, s), (Decimal('60.00'), Decimal('60.00'), Decimal('0.00')))

    def test_parse_fare_split_reads_nested_money_object(self):
        q, d, s = client.parse_fare_split({
            'money': {'total': '90.00', 'delivery_fare': '75.00', 'service_fee': '15.00'}
        })
        self.assertEqual((q, d, s), (Decimal('90.00'), Decimal('75.00'), Decimal('15.00')))


class DeliveryFeeSplitBookingTests(TestCase):

    def setUp(self):
        self.buyer = User.objects.create_user(email='b-split@test.ph', password='pw', name='Buyer')
        self.seller_user = User.objects.create_user(email='s-split@test.ph', password='pw', name='Seller', role='SELLER')
        self.seller = SellerProfile.objects.create(
            user=self.seller_user, shop_name='Farm Split', latitude=Decimal('10.7'), longitude=Decimal('122.5'),
            address='Iloilo',
        )
        cat = Category.objects.create(name='Vegetables')
        self.product = Product.objects.create(
            seller=self.seller, category=cat, name='Tomato', price=Decimal('50.00'), quantity=Decimal('20.00'),
        )

    def _order(self, payment_method='COD'):
        o = Order.objects.create(
            user=self.buyer,
            payment_method=payment_method,
            transaction_method=Order.TransactionMethod.DELIVERY,
            subtotal=Decimal('100.00'),
            shipping_fee=Decimal('45.00'),
            total_amount=Decimal('145.00'),
            delivery_address='Iloilo City',
            delivery_latitude=Decimal('10.71'),
            delivery_longitude=Decimal('122.51'),
        )
        OrderItem.objects.create(
            order=o, product=self.product, seller=self.seller,
            product_name='Tomato', quantity=Decimal('2.00'), price=Decimal('50.00'), unit='kg',
        )
        return o

    @patch('delivery_link.client.register_requester', return_value={'status': 'approved'})
    @patch('delivery_link.client.quote')
    def test_quote_normalizes_missing_split(self, mock_quote, _mock_req):
        mock_quote.return_value = {'quoted_fare': '60.00', 'riders': []}
        order = self._order(payment_method='COD')
        q = services.quote_for(order, self.seller, DeliveryBooking.Mode.OPEN_RIDER)
        self.assertEqual(q['quoted_fare'], '60.00')
        self.assertEqual(q['delivery_fare'], '60.00')
        self.assertEqual(q['service_fee'], '0.00')
        sent_body = mock_quote.call_args[0][0]
        self.assertEqual(sent_body['fee_payment'], 'cash')

    @patch('delivery_link.client.register_requester', return_value={'status': 'approved'})
    @patch('delivery_link.client.book')
    def test_book_sends_fee_payment_online_and_stores_split(self, mock_book, _mock_req):
        mock_book.return_value = {
            'delivery_id': 901,
            'status': 'requested',
            'quoted_fare': '75.00',
            'delivery_fare': '60.00',
            'service_fee': '15.00',
            'tracking_url': 'https://bagsakani-delivery.smartpathtech.app/t/abc',
            'proof': {'delivery_pin': '1234'},
        }
        order = self._order(payment_method='ONLINE')
        booking, created = services.book_for(order, self.seller, DeliveryBooking.Mode.OPEN_RIDER)
        self.assertTrue(created)
        self.assertEqual(booking.quoted_fare, Decimal('75.00'))
        self.assertEqual(booking.delivery_fare, Decimal('60.00'))
        self.assertEqual(booking.service_fee, Decimal('15.00'))
        self.assertEqual(booking.fee_payment, 'online')
        sent_body = mock_book.call_args[0][0]
        self.assertEqual(sent_body['fee_payment'], 'online')

        # Delivered webhook sets finished_at and preserves split
        services.apply_event({
            'event': 'delivery.status_changed',
            'delivery_id': 901,
            'status': 'delivered',
            'quoted_fare': '75.00',
            'delivery_fare': '60.00',
            'service_fee': '15.00',
            'occurred_at': '2026-12-09T10:00:00+00:00',
        }, notification_id='notif-901-del')
        booking.refresh_from_db()
        self.assertEqual(booking.status, 'delivered')
        self.assertIsNotNone(booking.finished_at)
