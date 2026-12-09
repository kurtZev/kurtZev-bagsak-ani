from datetime import timedelta
from decimal import Decimal

from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from market.models import BuyerProfile, MarketSettings, ReliabilityEvent, SellerBalanceEntry
from market.testing import commodity, product, relax_trust, seller, user
from orders.models import Order

from . import services
from .models import Hold, PreOrder


def api(u):
    c = APIClient()
    c.force_authenticate(u)
    return c


class HoldTests(TestCase):

    def setUp(self):
        from market.testing import use_rates_of_2026_11

        use_rates_of_2026_11()
        relax_trust()
        self.farmer = seller('farm@r.test')
        self.p = product(self.farmer, commodity(), qty='10', price='50.00')
        self.buyer = user('buyer@r.test')

    def test_hold_takes_stock_now_and_gives_it_back_on_cancel(self):
        r = api(self.buyer).post('/api/reservations/holds/', {'product_id': self.p.pk, 'quantity': '4'}, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        self.p.refresh_from_db()
        self.assertEqual(self.p.quantity, Decimal('6.00'))
        hold = Hold.objects.get()
        expected = timezone.now() + timedelta(minutes=MarketSettings.get().hold_default_minutes)
        self.assertLess(abs((hold.hold_until - expected).total_seconds()), 5)
        r = api(self.buyer).post(f'/api/reservations/holds/{hold.pk}/cancel/')
        self.assertEqual(r.status_code, 200)
        self.p.refresh_from_db()
        self.assertEqual(self.p.quantity, Decimal('10.00'))
        self.assertEqual(BuyerProfile.for_user(self.buyer).no_show_count, 0)

    def test_cannot_hold_more_than_left_or_own_or_too_far_ahead(self):
        c = api(self.buyer)
        self.assertEqual(c.post('/api/reservations/holds/', {'product_id': self.p.pk, 'quantity': '11'},
                                format='json').status_code, 409)
        self.assertEqual(api(self.farmer.user).post('/api/reservations/holds/', {'product_id': self.p.pk,
                                                    'quantity': '1'}, format='json').status_code, 409)
        later = timezone.now() + timedelta(hours=25)
        r = c.post('/api/reservations/holds/', {'product_id': self.p.pk, 'quantity': '1', 'pickup_at': later.isoformat()},
                   format='json')
        self.assertEqual((r.status_code, r.data['field']), (409, 'pickup_at'))

    def test_expiry_releases_stock_and_counts_a_no_show(self):
        hold = services.create_hold(self.buyer, self.p.pk, '3')
        n = services.release_expired_holds(now=hold.hold_until + timedelta(seconds=1))
        self.assertEqual(n, 1)
        hold.refresh_from_db()
        self.p.refresh_from_db()
        self.assertEqual((hold.status, self.p.quantity), (Hold.Status.EXPIRED, Decimal('10.00')))
        self.assertEqual(BuyerProfile.for_user(self.buyer).no_show_count, 1)

    def test_two_no_shows_need_a_deposit_three_pause_the_buyer(self):
        from market import trust
        from market.models import NoShowEvent

        for _ in range(2):
            hold = services.create_hold(self.buyer, self.p.pk, '1')
            services.mark_no_show(hold)
        self.assertEqual(trust.trust_for(self.buyer).level, 'RESTRICTED')
        # Online payment is off in tests: a deposit cannot be paid, so reserving is refused (402).
        r = api(self.buyer).post('/api/reservations/holds/', {'product_id': self.p.pk, 'quantity': '1'}, format='json')
        self.assertEqual((r.status_code, r.data['code'], r.data['reason']), (402, 'PAY_FIRST', 'hold_deposit'))
        trust.record_no_show(self.buyer, NoShowEvent.Kind.PICKUP_NO_SHOW, 'x:3')
        r = api(self.buyer).post('/api/reservations/holds/', {'product_id': self.p.pk, 'quantity': '1'}, format='json')
        self.assertEqual((r.status_code, r.data['code']), (409, 'NOT_ALLOWED'))
        self.assertTrue(BuyerProfile.for_user(self.buyer).blocked)

    def test_checkout_uses_the_held_stock_once(self):
        hold = services.create_hold(self.buyer, self.p.pk, '4')
        r = api(self.buyer).post(f'/api/reservations/holds/{hold.pk}/checkout/', {'transaction_method': 'PICKUP'},
                                 format='json')
        self.assertEqual(r.status_code, 200, r.data)
        self.p.refresh_from_db()
        self.assertEqual(self.p.quantity, Decimal('6.00'))
        order = Order.objects.get(pk=r.data['order'])
        self.assertEqual(order.items.get().quantity, Decimal('4.00'))
        self.assertEqual(order.commission_amount, Decimal('10.00'))

    def test_farmer_marks_picked_up_records_a_completed_cash_sale(self):
        hold = services.create_hold(self.buyer, self.p.pk, '2')
        r = api(self.farmer.user).post(f'/api/reservations/seller/holds/{hold.pk}/picked-up/')
        self.assertEqual(r.status_code, 200, r.data)
        order = Order.objects.get(pk=r.data['order'])
        self.assertEqual(order.status, Order.Status.COMPLETED)
        self.assertEqual(SellerBalanceEntry.objects.get(seller=self.farmer).amount, Decimal('-5.00'))
        other = seller('other@r.test')
        self.assertEqual(api(other.user).post(f'/api/reservations/seller/holds/{hold.pk}/no-show/').status_code, 404)


class PreOrderTests(TestCase):

    def setUp(self):
        self.farmer = seller('pfarm@r.test')
        self.harvest = timezone.localdate() + timedelta(days=10)
        self.p = product(self.farmer, commodity(), qty='0', price='50.00', is_preorder=True,
                         expected_harvest_date=self.harvest, preorder_quantity=Decimal('100'))
        self.staff = user('staff@r.test', is_staff=True)
        self.b1, self.b2, self.b3 = user('b1@r.test'), user('b2@r.test'), user('b3@r.test')

    def reserve(self, buyer, qty, paid=True):
        p = services.create_preorder(buyer, self.p.pk, qty, payment_reference='GC1234567' if paid else '')
        if paid:
            services.verify_deposit(p, self.staff)
        p.refresh_from_db()
        return p

    def test_deposit_is_twenty_percent_and_reduces_what_can_be_reserved(self):
        r = api(self.b1).post('/api/reservations/preorders/', {'product_id': self.p.pk, 'quantity': '50'}, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        self.assertEqual((r.data['total'], r.data['deposit_amount'], r.data['status']),
                         ('2500.00', '500.00', 'DEPOSIT_PENDING'))
        self.p.refresh_from_db()
        self.assertEqual(self.p.preorder_quantity, Decimal('50.00'))
        r = api(self.b2).post('/api/reservations/preorders/', {'product_id': self.p.pk, 'quantity': '51'}, format='json')
        self.assertEqual(r.status_code, 409)

    def test_pay_then_staff_verifies(self):
        p = services.create_preorder(self.b1, self.p.pk, '10')
        c = api(self.b1)
        self.assertEqual(c.post(f'/api/reservations/preorders/{p.pk}/pay/', {'payment_reference': '12'}).status_code, 409)
        self.assertEqual(c.post(f'/api/reservations/preorders/{p.pk}/pay/', {'payment_reference': '9012345678'}).status_code, 200)
        self.assertEqual(c.post(f'/api/reservations/preorders/{p.pk}/verify-deposit/').status_code, 403)
        r = api(self.staff).post(f'/api/reservations/preorders/{p.pk}/verify-deposit/')
        self.assertEqual((r.status_code, r.data['status']), (200, 'HELD'))

    def test_short_harvest_fills_first_come_and_refunds_the_rest(self):
        first = self.reserve(self.b1, '40')
        second = self.reserve(self.b2, '40')
        third = self.reserve(self.b3, '20')
        r = api(self.farmer.user).post(f'/api/reservations/harvest/{self.p.pk}/confirm/', {'actual_quantity': '60'})
        self.assertEqual(r.status_code, 200, r.data)
        for p in (first, second, third):
            p.refresh_from_db()
        self.assertEqual((first.status, first.filled_qty, first.refund_amount), ('APPLIED', Decimal('40.00'), Decimal('0.00')))
        self.assertEqual((second.status, second.filled_qty), ('APPLIED', Decimal('20.00')))
        self.assertEqual((second.applied_amount, second.refund_amount), (Decimal('200.00'), Decimal('200.00')))
        self.assertEqual((third.status, third.refund_amount), ('REFUNDED', Decimal('200.00')))
        self.assertEqual(first.order.items.get().quantity, Decimal('40.00'))
        self.assertEqual(first.balance_due, Decimal('1600.00'))
        self.p.refresh_from_db()
        self.assertEqual((self.p.is_preorder, self.p.quantity), (False, Decimal('0.00')))
        again = api(self.farmer.user).post(f'/api/reservations/harvest/{self.p.pk}/confirm/', {'actual_quantity': '60'})
        self.assertEqual(again.status_code, 409)

    def test_unpaid_reservation_is_cancelled_at_harvest_and_leftover_goes_on_sale(self):
        unpaid = self.reserve(self.b1, '10', paid=False)
        paid = self.reserve(self.b2, '10')
        services.confirm_harvest(self.p, '50')
        unpaid.refresh_from_db()
        paid.refresh_from_db()
        self.assertEqual((unpaid.status, paid.status), ('CANCELLED', 'APPLIED'))
        self.p.refresh_from_db()
        self.assertEqual(self.p.quantity, Decimal('40.00'))

    def test_farmer_cannot_deliver_refunds_everyone_and_hits_reliability(self):
        a = self.reserve(self.b1, '10')
        b = self.reserve(self.b2, '10')
        r = api(self.farmer.user).post(f'/api/reservations/harvest/{self.p.pk}/fail/', {'note': 'Typhoon'})
        self.assertEqual(r.status_code, 200)
        a.refresh_from_db()
        b.refresh_from_db()
        self.assertEqual({a.status, b.status}, {'REFUNDED'})
        self.assertEqual(a.refund_amount, a.deposit_amount)
        self.assertEqual(ReliabilityEvent.objects.filter(seller=self.farmer, kind='PREORDER_FAILED').count(), 1)

    def test_buyer_cancel_early_refunds_late_forfeits_to_farmer(self):
        early = self.reserve(self.b1, '10')
        api(self.b1).post(f'/api/reservations/preorders/{early.pk}/cancel/')
        early.refresh_from_db()
        self.assertEqual((early.status, early.refund_amount), ('REFUNDED', Decimal('100.00')))
        late = self.reserve(self.b2, '10')
        just_before = timezone.make_aware(timezone.datetime.combine(self.harvest, timezone.datetime.min.time())) - timedelta(hours=24)
        services.buyer_cancel_preorder(late, now=just_before)
        late.refresh_from_db()
        self.assertEqual((late.status, late.forfeited_amount), ('FORFEITED', Decimal('100.00')))
        self.assertEqual(SellerBalanceEntry.objects.get(seller=self.farmer).amount, Decimal('100.00'))
        self.p.refresh_from_db()
        self.assertEqual(self.p.preorder_quantity, Decimal('100.00'))
