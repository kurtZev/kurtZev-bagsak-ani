"""Tests for BIR RR 16-2023 withholding (OFF by default), seller tax profile, and quarterly BIR 2307 export."""
from datetime import datetime
from decimal import Decimal
from zoneinfo import ZoneInfo

from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase
from rest_framework.test import APIClient

from accounts.models import User
from escrow.models import OrderEscrow
from escrow.services import release_order
from market.models import MarketSettings, SellerBalanceEntry, SellerTaxProfile
from market.withholding import compute_withholding
from orders.models import Order, OrderItem
from products.models import Category, Product
from sellers.models import SellerProfile

MANILA = ZoneInfo('Asia/Manila')


class BirWithholdingTests(TestCase):

    def setUp(self):
        self.staff = User.objects.create_superuser(email='staff-bir@test.ph', password='pw', name='Staff')
        self.buyer = User.objects.create_user(email='buyer-bir@test.ph', password='pw', name='Buyer')
        self.seller_user = User.objects.create_user(email='seller-bir@test.ph', password='pw', name='Seller', role='SELLER')
        self.seller = SellerProfile.objects.create(user=self.seller_user, shop_name='Farm BIR', owner_name='Mang Juan')
        cat = Category.objects.create(name='Vegetables')
        self.product = Product.objects.create(
            seller=self.seller, category=cat, name='Rice', price=Decimal('100.00'), quantity=Decimal('50.00'),
        )
        self.client = APIClient()

    def _release_online_order(self, order_number='BSA-BIR-1', qty='10.00', shipping='45.00', at=None):
        # Gross goods = 10 * 100 = 1000.00; shipping = 45.00 (never withheld!)
        order = Order.objects.create(
            user=self.buyer,
            order_number=order_number,
            payment_method=Order.PaymentMethod.ONLINE,
            transaction_method=Order.TransactionMethod.DELIVERY,
            subtotal=Decimal('1000.00'),
            shipping_fee=Decimal(shipping),
            total_amount=Decimal('1000.00') + Decimal(shipping),
            status=Order.Status.COMPLETED,
        )
        OrderItem.objects.create(
            order=order, product=self.product, seller=self.seller,
            product_name='Rice', quantity=Decimal(qty), price=Decimal('100.00'),
            commission_rate=Decimal('5.00'), commission_amount=Decimal('50.00'), seller_net=Decimal('950.00'),
        )
        OrderEscrow.objects.create(order=order, state=OrderEscrow.State.PAID_HELD)
        release_order(order, now=at or datetime(2026, 12, 9, 10, 0, tzinfo=MANILA))
        return order

    def test_withholding_is_off_by_default(self):
        cfg = MarketSettings.get()
        self.assertFalse(cfg.withholding_enabled)
        self.assertEqual(compute_withholding(self.seller, Decimal('1000.00')), Decimal('0.00'))

        self._release_online_order('BSA-BIR-OFF')
        self.assertFalse(
            SellerBalanceEntry.objects.filter(kind=SellerBalanceEntry.Kind.WITHHOLDING_TAX).exists()
        )

    def test_withholding_on_takes_1_percent_of_half_of_goods_only(self):
        cfg = MarketSettings.get()
        cfg.withholding_enabled = True
        cfg.save()

        # 1% of half of 1000.00 = 1% of 500.00 = 5.00 (shipping 45.00 is NOT included)
        self._release_online_order('BSA-BIR-ON')
        entry = SellerBalanceEntry.objects.get(kind=SellerBalanceEntry.Kind.WITHHOLDING_TAX)
        self.assertEqual(entry.amount, Decimal('-5.00'))

    def test_sworn_declaration_exempts_seller_for_that_year(self):
        cfg = MarketSettings.get()
        cfg.withholding_enabled = True
        cfg.save()

        SellerTaxProfile.objects.create(
            seller=self.seller,
            tin='123-456-789-000',
            sworn_declaration=SimpleUploadedFile('decl.pdf', b'%PDF-1.4 decl', content_type='application/pdf'),
            sworn_declaration_year=2026,
        )
        self._release_online_order('BSA-BIR-EXEMPT', at=datetime(2026, 12, 9, 10, 0, tzinfo=MANILA))
        self.assertFalse(
            SellerBalanceEntry.objects.filter(kind=SellerBalanceEntry.Kind.WITHHOLDING_TAX).exists()
        )

    def test_seller_can_update_tax_profile_and_staff_can_export_quarterly_2307(self):
        self.client.force_authenticate(self.seller_user)
        r = self.client.patch('/api/market/tax-profile/', {
            'tin': '999-888-777-000',
            'bir_2303': SimpleUploadedFile('2303.pdf', b'%PDF-1.4 2303', content_type='application/pdf'),
            'sworn_declaration_year': 2025,
        }, format='multipart')
        self.assertEqual(r.status_code, 200, r.data)
        self.assertEqual(r.data['tin'], '999-888-777-000')
        self.assertTrue(r.data['bir_2303_url'])
        self.assertFalse(r.data['exempt_this_year'])

        cfg = MarketSettings.get()
        cfg.withholding_enabled = True
        cfg.save()
        self._release_online_order('BSA-BIR-Q4', at=datetime(2026, 12, 9, 10, 0, tzinfo=MANILA))

        # Staff quarterly JSON + CSV
        self.client.force_authenticate(self.staff)
        q = self.client.get('/api/market/withholding/quarterly/?year=2026&quarter=4')
        self.assertEqual(q.status_code, 200, q.data)
        self.assertEqual(q.data['total_tax_withheld'], '5.00')
        self.assertEqual(q.data['sellers'][0]['tin'], '999-888-777-000')

        csv_resp = self.client.get('/api/market/withholding/quarterly/?year=2026&quarter=4&fmt=csv')
        self.assertEqual(csv_resp.status_code, 200)
        self.assertEqual(csv_resp['Content-Type'], 'text/csv; charset=utf-8')
        text = csv_resp.content.decode('utf-8')
        self.assertIn('BIR RR 16-2023', text)
        self.assertIn('999-888-777-000', text)
        self.assertIn('5.00', text)
