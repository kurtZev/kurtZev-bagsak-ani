"""Tests for weigh-at-packing: scale weight + photo, auto-refund / lower COD, buyer approval for higher weight."""
import io
from decimal import Decimal

from django.core.files.uploadedfile import SimpleUploadedFile
from PIL import Image

from escrow.models import Payment, Refund
from market.models import MarketSettings
from orders.models import Order, OrderItem

from .tests_purchase_flow import PurchaseFlowTestCase


def _photo(name='scale.jpg'):
    buf = io.BytesIO()
    Image.new('RGB', (40, 40), color=(30, 120, 40)).save(buf, format='JPEG')
    return SimpleUploadedFile(name, buf.getvalue(), content_type='image/jpeg')


class WeighAtPackingTests(PurchaseFlowTestCase):

    def setUp(self):
        super().setUp()
        from market.testing import use_rates_of_2026_11

        use_rates_of_2026_11()

    def _make_order(self, payment_method='COD', qty='2.00', unit='kg', price='100.00'):
        self.plain.unit = unit
        self.plain.price = Decimal(price)
        self.plain.save(update_fields=['unit', 'price'])
        self.as_buyer()
        payload = self.order_payload(
            payment_method=payment_method,
            items=[{'product_id': self.plain.id, 'quantity': qty}],
        )
        r = self.client.post('/api/orders/', payload, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        order = Order.objects.get(pk=r.data['order']['id'])
        if order.status != Order.Status.TO_SHIP:
            order.status = Order.Status.TO_SHIP
            order.save(update_fields=['status'])
        return order, order.items.get()

    def _weigh_url(self, order, item):
        return f'/api/orders/seller/{order.pk}/items/{item.pk}/weigh/'

    def _respond_url(self, order, item):
        return f'/api/orders/{order.pk}/items/{item.pk}/weight-response/'

    def test_lower_weight_cod_reduces_total_and_recalculates_commission(self):
        order, item = self._make_order(payment_method='COD', qty='2.00', price='100.00')
        self.assertEqual(order.total_amount, Decimal('200.00'))
        self.assertEqual(order.commission_amount, Decimal('10.00'))  # 5% of 200

        self.as_seller()
        r = self.client.post(
            self._weigh_url(order, item),
            {'actual_weight': '1.60', 'scale_photo': _photo()},
            format='multipart',
        )
        self.assertEqual(r.status_code, 200, r.data)
        item.refresh_from_db()
        order.refresh_from_db()
        self.assertEqual(item.ordered_quantity, Decimal('2.00'))
        self.assertEqual(item.quantity, Decimal('1.60'))
        self.assertEqual(item.actual_weight, Decimal('1.60'))
        self.assertEqual(item.weight_status, OrderItem.WeightStatus.CONFIRMED)
        self.assertEqual(item.weight_adjustment_amount, Decimal('-40.00'))
        self.assertEqual(order.subtotal, Decimal('160.00'))
        self.assertEqual(order.total_amount, Decimal('160.00'))
        self.assertEqual(order.commission_amount, Decimal('8.00'))  # 5% of 160
        self.assertEqual(order.seller_net, Decimal('152.00'))

    def test_lower_weight_online_automatically_refunds_difference(self):
        order, item = self._make_order(payment_method='COD', qty='2.00', price='100.00')
        order.payment_method = Order.PaymentMethod.ONLINE
        order.save(update_fields=['payment_method'])
        Payment.objects.create(
            reference='BA-WEIGH-TEST-1',
            purpose=Payment.Purpose.ORDER,
            provider=Payment.Provider.MANUAL,
            status=Payment.Status.PAID,
            buyer=self.buyer,
            order=order,
            amount=Decimal('200.00'),
        )

        self.as_seller()
        r = self.client.post(
            self._weigh_url(order, item),
            {'actual_weight': '1.50', 'scale_photo': _photo()},
            format='multipart',
        )
        self.assertEqual(r.status_code, 200, r.data)
        self.assertEqual(r.data['refund_count'], 1)
        order.refresh_from_db()
        self.assertEqual(order.total_amount, Decimal('150.00'))
        self.assertEqual(order.commission_amount, Decimal('7.50'))
        refund = Refund.objects.get(order=order)
        self.assertEqual(refund.amount, Decimal('50.00'))

    def test_higher_weight_within_tolerance_waits_for_buyer_approval(self):
        cfg = MarketSettings.get()
        cfg.weight_over_tolerance_percent = Decimal('10.00')
        cfg.save()
        order, item = self._make_order(payment_method='COD', qty='2.00', price='100.00')

        self.as_seller()
        r = self.client.post(
            self._weigh_url(order, item),
            {'actual_weight': '2.15', 'scale_photo': _photo()},
            format='multipart',
        )
        self.assertEqual(r.status_code, 200, r.data)
        item.refresh_from_db()
        order.refresh_from_db()
        # Never charge silently
        self.assertEqual(item.weight_status, OrderItem.WeightStatus.AWAITING_BUYER)
        self.assertFalse(item.weight_over_tolerance)
        self.assertEqual(item.quantity, Decimal('2.00'))
        self.assertEqual(order.total_amount, Decimal('200.00'))

        # Buyer approves the extra
        self.as_buyer()
        resp = self.client.post(self._respond_url(order, item), {'approve': True}, format='json')
        self.assertEqual(resp.status_code, 200, resp.data)
        item.refresh_from_db()
        order.refresh_from_db()
        self.assertEqual(item.weight_status, OrderItem.WeightStatus.CONFIRMED)
        self.assertEqual(item.quantity, Decimal('2.15'))
        self.assertEqual(order.total_amount, Decimal('215.00'))
        self.assertEqual(order.commission_amount, Decimal('10.75'))  # 5% of 215

    def test_higher_weight_over_tolerance_buyer_can_decline(self):
        order, item = self._make_order(payment_method='COD', qty='2.00', price='100.00')

        self.as_seller()
        r = self.client.post(
            self._weigh_url(order, item),
            {'actual_weight': '2.50', 'scale_photo': _photo()},
            format='multipart',
        )
        self.assertEqual(r.status_code, 200, r.data)
        item.refresh_from_db()
        self.assertTrue(item.weight_over_tolerance)
        self.assertEqual(item.weight_status, OrderItem.WeightStatus.AWAITING_BUYER)

        self.as_buyer()
        resp = self.client.post(self._respond_url(order, item), {'approve': False}, format='json')
        self.assertEqual(resp.status_code, 200, resp.data)
        item.refresh_from_db()
        order.refresh_from_db()
        self.assertEqual(item.weight_status, OrderItem.WeightStatus.BUYER_DECLINED)
        self.assertEqual(item.quantity, Decimal('2.00'))
        self.assertEqual(order.total_amount, Decimal('200.00'))

    def test_validation_requires_photo_and_weight_unit(self):
        order, item = self._make_order(payment_method='COD', qty='2.00', unit='kg')
        self.as_seller()
        r = self.client.post(self._weigh_url(order, item), {'actual_weight': '1.80'}, format='multipart')
        self.assertEqual(r.status_code, 400)
        self.assertEqual(r.data['error_code'], 'photo_required')

        order2, item2 = self._make_order(payment_method='COD', qty='2.00', unit='piece')
        self.as_seller()
        r2 = self.client.post(
            self._weigh_url(order2, item2),
            {'actual_weight': '1.80', 'scale_photo': _photo()},
            format='multipart',
        )
        self.assertEqual(r2.status_code, 400)
        self.assertEqual(r2.data['error_code'], 'not_weighted')
