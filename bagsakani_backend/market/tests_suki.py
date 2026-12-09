"""Suki: a repeat buyer's orders cost the farmer the lower suki fee."""
from decimal import Decimal

from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from orders.models import Order, OrderItem

from .models import MarketSettings, SellerBalanceEntry
from .suki import completed_orders, fmt_rate, is_suki, rate_for, status
from .testing import commodity, product, relax_trust, seller, user


def past_order(buyer, farm, p, state=Order.Status.COMPLETED, n=[0]):
    n[0] += 1
    order = Order.objects.create(user=buyer, order_number=f'SUKI-{n[0]}', status=state,
                                 payment_method=Order.PaymentMethod.COD, transaction_method='PICKUP',
                                 completed_at=timezone.now() if state == Order.Status.COMPLETED else None)
    OrderItem.objects.create(order=order, product=p, seller=farm, product_name='Tomato',
                             quantity=Decimal('1'), price=Decimal('100.00'))
    return order


class SukiRuleTests(TestCase):

    def setUp(self):
        from market.testing import use_rates_of_2026_11

        use_rates_of_2026_11()
        relax_trust()
        self.farm = seller('farm@suki.test')
        self.other_farm = seller('other@suki.test')
        self.p = product(self.farm, commodity(), qty='100', price='100.00')
        self.other_p = product(self.other_farm, commodity('eggplant', 'Eggplant'), qty='100', price='100.00')
        self.buyer = user('buyer@suki.test')

    def test_counts_only_finished_orders_with_this_farm(self):
        past_order(self.buyer, self.farm, self.p)
        past_order(self.buyer, self.farm, self.p, Order.Status.CANCELLED)
        past_order(self.buyer, self.farm, self.p, Order.Status.TO_RECEIVE)
        past_order(self.buyer, self.other_farm, self.other_p)
        past_order(user('someone@suki.test'), self.farm, self.p)
        self.assertEqual(completed_orders(self.buyer, self.farm), 1)

    def test_refunded_order_does_not_count(self):
        from escrow.models import OrderEscrow

        order = past_order(self.buyer, self.farm, self.p)
        OrderEscrow.objects.create(order=order, state=OrderEscrow.State.REFUNDED)
        past_order(self.buyer, self.farm, self.p)
        self.assertEqual(completed_orders(self.buyer, self.farm), 1)

    def test_suki_after_three_by_default(self):
        for _ in range(2):
            past_order(self.buyer, self.farm, self.p)
        self.assertEqual(rate_for(self.buyer, self.farm), (Decimal('5.00'), False))
        past_order(self.buyer, self.farm, self.p)
        self.assertEqual(rate_for(self.buyer, self.farm), (Decimal('3.00'), True))
        self.assertFalse(is_suki(self.buyer, self.other_farm))

    def test_zero_turns_suki_off_and_suki_never_costs_more(self):
        for _ in range(3):
            past_order(self.buyer, self.farm, self.p)
        cfg = MarketSettings.get()
        cfg.suki_commission_percent = Decimal('8.00')
        cfg.save()
        self.assertEqual(rate_for(self.buyer, self.farm), (Decimal('5.00'), True))
        cfg.suki_min_completed_orders = 0
        cfg.save()
        self.assertEqual(rate_for(self.buyer, self.farm), (Decimal('5.00'), False))

    def test_status_for_the_app(self):
        past_order(self.buyer, self.farm, self.p)
        s = status(self.buyer, self.farm)
        self.assertEqual((s['is_suki'], s['completed_orders'], s['orders_to_go']), (False, 1, 2))

    def test_fmt_rate(self):
        self.assertEqual(fmt_rate(Decimal('3.00')), '3')
        self.assertEqual(fmt_rate(Decimal('2.50')), '2.5')


class SukiOrderTests(TestCase):

    def setUp(self):
        from market.testing import use_rates_of_2026_11

        use_rates_of_2026_11()
        relax_trust()
        relax_trust('REGULAR')
        self.farm = seller('farm2@suki.test')
        self.p = product(self.farm, commodity(), qty='100', price='100.00')
        self.buyer = user('buyer2@suki.test')
        self.client_ = APIClient()
        self.client_.force_authenticate(self.buyer)

    def _buy(self):
        r = self.client_.post('/api/orders/', {'items': [{'product_id': self.p.pk, 'quantity': '4'}],
                                                'transaction_method': 'PICKUP'}, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        return Order.objects.get(pk=r.data['order']['id'])

    def test_new_order_of_a_suki_stores_the_suki_rate_and_old_orders_keep_theirs(self):
        first = self._buy()
        self.assertEqual(first.items.get().commission_rate, Decimal('5.00'))
        for _ in range(3):
            past_order(self.buyer, self.farm, self.p)
        order = self._buy()
        item = order.items.get()
        self.assertEqual((item.commission_rate, item.commission_amount, item.seller_net, item.is_suki),
                         (Decimal('3.00'), Decimal('12.00'), Decimal('388.00'), True))
        first.refresh_from_db()
        self.assertEqual(first.items.get().commission_rate, Decimal('5.00'))

        farmer = APIClient()
        farmer.force_authenticate(self.farm.user)
        summary = farmer.get(f'/api/orders/{order.pk}/').data['seller_summary']
        self.assertEqual(summary, {'sale': '400.00', 'commission': '12.00', 'you_receive': '388.00',
                                   'rate': '3.00', 'suki': True})

        order.status = Order.Status.COMPLETED
        order.save()
        entry = SellerBalanceEntry.objects.get(order=order)
        self.assertEqual(entry.amount, Decimal('-12.00'))
        self.assertIn('Fee 3%', entry.note)

    def test_online_release_note_says_the_real_rate(self):
        from escrow.models import OrderEscrow
        from escrow.services import release_order

        for _ in range(3):
            past_order(self.buyer, self.farm, self.p)
        order = self._buy()
        order.payment_method = Order.PaymentMethod.ONLINE
        order.save(update_fields=['payment_method'])
        OrderEscrow.objects.create(order=order, state=OrderEscrow.State.PAID_HELD, amount_paid=Decimal('400.00'))
        release_order(order)
        entry = SellerBalanceEntry.objects.get(order=order, kind=SellerBalanceEntry.Kind.SALE_CREDIT)
        self.assertEqual(entry.amount, Decimal('388.00'))
        self.assertIn('after 3% fee', entry.note)

    def test_preview_and_status_endpoints(self):
        for _ in range(3):
            past_order(self.buyer, self.farm, self.p)
        r = self.client_.get('/api/market/commission-preview/', {'amount': '1000', 'seller_id': self.farm.pk})
        self.assertEqual((r.data['rate'], r.data['you_receive'], r.data['suki']), ('3.00', '970.00', True))
        farmer = APIClient()
        farmer.force_authenticate(self.farm.user)
        r = farmer.get('/api/market/commission-preview/', {'amount': '1000', 'buyer_id': self.buyer.pk})
        self.assertEqual((r.data['you_receive'], r.data['suki']), ('970.00', True))
        self.assertIn('(suki)', r.data['text'])
        # Not signed in, or nobody named: the normal rate.
        r = APIClient().get('/api/market/commission-preview/', {'amount': '1000', 'seller_id': self.farm.pk})
        self.assertEqual((r.data['you_receive'], r.data['suki']), ('950.00', False))
        r = self.client_.get('/api/market/suki/', {'seller_id': self.farm.pk})
        self.assertEqual((r.status_code, r.data['is_suki'], r.data['suki_rate']), (200, True, '3.00'))
        self.assertEqual(self.client_.get('/api/market/suki/').status_code, 400)
        self.assertEqual(APIClient().get('/api/market/suki/', {'seller_id': self.farm.pk}).status_code, 401)

    def test_rules_show_the_suki_numbers(self):
        r = APIClient().get('/api/market/rules/')
        self.assertEqual((r.data['suki_commission_percent'], r.data['suki_min_completed_orders']), ('3.00', 3))
