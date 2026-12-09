"""Tests for marketplace-side Partner Settlement with BagsakAni Delivery."""
from datetime import datetime
from decimal import Decimal
from unittest.mock import patch
from zoneinfo import ZoneInfo

from django.test import TestCase
from rest_framework.test import APIClient

from accounts.models import User
from delivery_link.models import DeliveryBooking, PartnerSettlement
from market.models import MarketSettings
from orders.models import Order
from sellers.models import SellerProfile

MANILA = ZoneInfo('Asia/Manila')


class PartnerSettlementTests(TestCase):

    def setUp(self):
        self.staff = User.objects.create_superuser(email='staff-settle@test.ph', password='pw', name='Staff')
        self.buyer = User.objects.create_user(email='buyer-settle@test.ph', password='pw', name='Buyer')
        self.seller_user = User.objects.create_user(email='seller-settle@test.ph', password='pw', name='Seller', role='SELLER')
        self.seller = SellerProfile.objects.create(user=self.seller_user, shop_name='Farm Settle')
        self.client = APIClient()
        self.client.force_authenticate(self.staff)

        o1 = Order.objects.create(user=self.buyer, order_number='BSA-S1', payment_method=Order.PaymentMethod.ONLINE)
        o2 = Order.objects.create(user=self.buyer, order_number='BSA-S2', payment_method=Order.PaymentMethod.COD)
        # Online collected job: ₱60 delivery fare + ₱15 service fee = ₱75 collected
        DeliveryBooking.objects.create(
            order=o1, seller=self.seller, mode=DeliveryBooking.Mode.OPEN_RIDER,
            delivery_id=1001, status='delivered',
            quoted_fare=Decimal('75.00'), delivery_fare=Decimal('60.00'), service_fee=Decimal('15.00'),
            fee_payment='online',
            finished_at=datetime(2026, 12, 8, 14, 0, tzinfo=MANILA),
        )
        # Cash job: rider collected directly, so not in marketplace collected_total
        DeliveryBooking.objects.create(
            order=o2, seller=self.seller, mode=DeliveryBooking.Mode.OPEN_RIDER,
            delivery_id=1002, status='delivered',
            quoted_fare=Decimal('55.00'), delivery_fare=Decimal('40.00'), service_fee=Decimal('15.00'),
            fee_payment='cash',
            finished_at=datetime(2026, 12, 8, 16, 0, tzinfo=MANILA),
        )

    def test_settlement_math_matches_delivery_get_settlement(self):
        # Default: referral = 0, payment share = 2.5%
        # collected = 75.00, share = 1.88 (75 * 2.5% = 1.875 -> 1.88), to_remit = 73.12
        r = self.client.get('/api/delivery/settlement/?from=2026-12-07&to=2026-12-13&kind=WEEK')
        self.assertEqual(r.status_code, 200, r.data)
        self.assertEqual(r.data['jobs'], 2)
        self.assertEqual(r.data['delivered'], 2)
        self.assertEqual(r.data['delivery_fares_collected'], '60.00')
        self.assertEqual(r.data['service_fees_collected'], '15.00')
        self.assertEqual(r.data['collected_total'], '75.00')
        self.assertEqual(r.data['referral_fees'], '0.00')
        self.assertEqual(r.data['processing_share_percent'], '2.50')
        self.assertEqual(r.data['processing_share'], '1.88')
        self.assertEqual(r.data['to_remit'], '73.12')
        self.assertIn('on behalf of BagsakAni Delivery', r.data['notice'])

    @patch('delivery_link.client.is_configured', return_value=True)
    @patch('delivery_link.client.settlement', return_value={'to_remit': '73.12'})
    def test_compare_with_remote_delivery_settlement(self, _mock_settle, _mock_cfg):
        r = self.client.get('/api/delivery/settlement/?from=2026-12-07&to=2026-12-13&compare=1')
        self.assertEqual(r.status_code, 200)
        self.assertTrue(r.data['matches_remote'])
        self.assertEqual(r.data['remote_to_remit'], '73.12')

    def test_referral_fees_subtracted_from_remittance(self):
        cfg = MarketSettings.get()
        cfg.delivery_referral_fee_fixed = Decimal('5.00')
        cfg.save()
        # 2 delivered jobs * 5.00 = 10.00 referral fees -> 75.00 - 10.00 - 1.88 = 63.12
        r = self.client.get('/api/delivery/settlement/?from=2026-12-07&to=2026-12-13')
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.data['referral_fees'], '10.00')
        self.assertEqual(r.data['to_remit'], '63.12')

    def test_mark_remitted_and_exports_csv_and_pdf(self):
        r = self.client.post('/api/delivery/settlement/', {
            'from': '2026-12-07', 'to': '2026-12-13', 'kind': 'WEEK',
            'reference': 'INSTAPAY-2026-1209',
        }, format='json')
        self.assertEqual(r.status_code, 200, r.data)
        self.assertEqual(r.data['status'], PartnerSettlement.Status.REMITTED)
        self.assertEqual(r.data['remittance_reference'], 'INSTAPAY-2026-1209')

        csv_resp = self.client.get('/api/delivery/settlement/export/?from=2026-12-07&to=2026-12-13&fmt=csv')
        self.assertEqual(csv_resp.status_code, 200)
        self.assertEqual(csv_resp['Content-Type'], 'text/csv; charset=utf-8')
        self.assertIn('INSTAPAY-2026-1209', csv_resp.content.decode('utf-8'))

        pdf_resp = self.client.get('/api/delivery/settlement/export/?from=2026-12-07&to=2026-12-13&fmt=pdf')
        self.assertEqual(pdf_resp.status_code, 200)
        self.assertEqual(pdf_resp['Content-Type'], 'application/pdf')
        self.assertTrue(pdf_resp.content.startswith(b'%PDF-1.4'))

    def test_admin_settlement_page_renders_and_remits(self):
        self.client.force_login(self.staff)
        res = self.client.get('/admin/delivery_link/partnersettlement/report/?from=2026-12-07&to=2026-12-13')
        self.assertEqual(res.status_code, 200)
        self.assertContains(res, '73.12')
        self.assertContains(res, 'BagsakAni Delivery')

    def test_non_staff_forbidden(self):
        self.client.force_authenticate(self.buyer)
        r = self.client.get('/api/delivery/settlement/?from=2026-12-07&to=2026-12-13')
        self.assertEqual(r.status_code, 403)
