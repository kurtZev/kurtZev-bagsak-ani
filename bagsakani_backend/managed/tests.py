"""Managed by SmartPath (owner 2026-12-10): staff run a farm's store, never with his password."""
from datetime import timedelta
from decimal import Decimal

from django.contrib.auth.models import Group, Permission
from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient

from accounts.models import User
from accounts.roles import SUPPORT_GROUP
from escrow import services as escrow_services
from escrow.models import Payment
from market.models import MarketSettings
from market.testing import commodity, product, relax_trust, seller, user
from products.models import Category, Product
from subscriptions.models import SubscriptionPaymentAccount

from . import services
from .models import ManagedAccess, ManagedAction, ManagedApproval, ManagedStore, ManagedStoreCharge
from .services import ManagedDenied


def api(u):
    c = APIClient()
    c.force_authenticate(u)
    return c


def manager(email='ana@smartpath.test'):
    u = user(email, name='Ana Manager')
    u.is_staff = True
    u.save(update_fields=['is_staff'])
    group, _ = Group.objects.get_or_create(name=SUPPORT_GROUP)
    group.permissions.add(Permission.objects.get(codename='managed_store_manager'))
    u.groups.add(group)
    return User.objects.get(pk=u.pk)  # fresh: permission cache


def switch(on=True):
    cfg = MarketSettings.get()
    cfg.managed_service_enabled = on
    cfg.save()


DUMANGAS = (Decimal('10.8216'), Decimal('122.7124'))  # inside the 4th District, so his own edits pass


@override_settings(PAYMONGO_SECRET_KEY='', PAYMONGO_WEBHOOK_SECRET='')
class _Base(TestCase):
    def setUp(self):
        relax_trust()
        switch(True)
        SubscriptionPaymentAccount.objects.create(account_name='SmartPath Tech', account_number='09171112222',
                                                  instructions='Use your store name as note.')
        self.farmer = seller('juan@farm.test', lat=DUMANGAS[0], lng=DUMANGAS[1])
        self.me = api(self.farmer.user)
        self.p = product(self.farmer, commodity(), qty='20', price='60.00')
        Product.objects.filter(pk=self.p.pk).update(fresh_since=timezone.now() - timedelta(hours=3))
        self.ana = manager()

    def hire(self, plan='post', pay=True):
        r = self.me.post('/api/managed/start/', {'plan': plan, 'consent': True}, format='json')
        self.assertEqual(r.status_code, 200, r.content)
        if pay:
            ManagedStoreCharge.objects.filter(seller=self.farmer).update(
                status=ManagedStoreCharge.Status.PAID, paid_at=timezone.now())
        return r

    def act(self, method, path, data=None, **kw):
        return services.act_for(self.ana, self.farmer, method, path, data or {}, **kw)

    def stamp(self):
        return Product.objects.get(pk=self.p.pk).updated_at.isoformat()

    def price(self):
        return Product.objects.get(pk=self.p.pk).price


class AccessRules(_Base):
    def test_switched_off_refuses_everything(self):
        self.hire()
        switch(False)
        with self.assertRaises(ManagedDenied) as e:
            self.act('GET', '/api/products/mine/')
        self.assertEqual(e.exception.code, 'off')
        self.assertFalse(self.me.get('/api/managed/').data['enabled'])
        r = self.me.post('/api/managed/start/', {'plan': 'post', 'consent': True}, format='json')
        self.assertEqual(r.status_code, 403)
        self.assertEqual(api(self.ana).get('/api/managed/staff/stores/').status_code, 403)

    def test_a_farm_that_did_not_hire_us_is_refused(self):
        with self.assertRaises(ManagedDenied) as e:
            self.act('GET', '/api/products/mine/')
        self.assertEqual(e.exception.code, 'not_hired')
        other = seller('pedro@farm.test', lat=DUMANGAS[0], lng=DUMANGAS[1])
        self.hire()
        with self.assertRaises(ManagedDenied) as e:
            services.act_for(self.ana, other, 'GET', '/api/products/mine/')
        self.assertEqual(e.exception.code, 'not_hired')

    def test_only_managers(self):
        self.hire()
        clerk = user('clerk@bagsakani.test')
        clerk.is_staff = True
        clerk.save()
        with self.assertRaises(ManagedDenied) as e:
            services.act_for(clerk, self.farmer, 'GET', '/api/products/mine/')
        self.assertEqual(e.exception.code, 'not_manager')
        self.assertEqual(api(clerk).get('/api/managed/staff/stores/').status_code, 403)

    def test_unpaid_month_is_refused_and_paying_opens_it(self):
        self.hire(pay=False)
        with self.assertRaises(ManagedDenied) as e:
            self.act('GET', '/api/products/mine/')
        self.assertEqual(e.exception.code, 'unpaid')
        charge = ManagedStoreCharge.objects.get(seller=self.farmer)
        self.assertEqual((charge.plan, charge.amount, charge.status), ('post', Decimal('299.00'), 'owed'))
        p = escrow_services.start_managed_payment(self.farmer)
        self.assertEqual((p.purpose, p.amount), (Payment.Purpose.MANAGED, Decimal('299.00')))
        boss = user('boss@bagsakani.test')
        boss.is_staff = boss.is_superuser = True
        boss.save()
        escrow_services.confirm_manually(p, boss, 'GC-123456')
        charge.refresh_from_db()
        self.assertEqual((charge.status, charge.payment_id), ('paid', p.pk))
        self.assertEqual(self.act('GET', '/api/products/mine/').status, 200)

    def test_pause_stops_access_at_once_and_resume_brings_it_back(self):
        self.hire()
        self.assertEqual(self.act('GET', '/api/products/mine/').status, 200)
        self.assertEqual(self.me.post('/api/managed/pause/').status_code, 200)
        with self.assertRaises(ManagedDenied) as e:
            self.act('GET', '/api/products/mine/')
        self.assertEqual(e.exception.code, 'paused')
        self.assertIsNone(services.active_store(self.farmer), 'paused = no manager, no top listing')
        r = self.me.post('/api/managed/send/', {'note': 'new okra'}, format='multipart')
        self.assertEqual(r.status_code, 403)
        self.me.post('/api/managed/resume/')
        self.assertEqual(self.act('GET', '/api/products/mine/').status, 200)

    def test_never_payout_password_payments_agreement_or_delete(self):
        self.hire(plan='run')
        for method, path in [('PATCH', '/api/sellers/me/'), ('GET', '/api/sellers/me/'),
                             ('POST', '/api/payments/remit/'), ('POST', '/api/payments/seat/'),
                             ('DELETE', f'/api/products/{self.p.pk}/'), ('GET', '/api/farm/money-book/'),
                             ('POST', '/api/managed/approvals/1/approve/'), ('POST', '/api/managed/pause/'),
                             ('POST', f'/api/products/{self.p.pk}/promote/')]:
            with self.assertRaises(ManagedDenied, msg=f'{method} {path}'):
                self.act(method, path, {'gcash_number': '09170000000'})
        self.assertTrue(Product.objects.filter(pk=self.p.pk).exists())

    def test_post_plan_cannot_open_orders(self):
        self.hire(plan='post')
        with self.assertRaises(ManagedDenied) as e:
            self.act('GET', '/api/orders/seller/')
        self.assertIn('Run my store', e.exception.message)


class Changes(_Base):
    def test_small_price_change_goes_through_his_own_rules_logged_with_the_name(self):
        self.hire()
        r = self.act('PATCH', f'/api/products/{self.p.pk}/', {'price': '66.00'}, expected_updated_at=self.stamp())
        self.assertEqual(r.status, 200, r.data)
        self.assertEqual(self.price(), Decimal('66.00'))
        a = ManagedAction.objects.get()
        self.assertEqual((a.actor_name, a.before['price'], a.after['price']), ('Ana Manager', '60.00', '66.00'))
        feed = self.me.get('/api/managed/activity/').data['results']
        self.assertEqual(feed[0]['by'], 'Ana Manager')
        self.assertIn('60.00 -> 66.00', feed[0]['summary'])
        seen = self.me.get('/api/managed/access/').data['results']
        self.assertEqual((seen[0]['by'], seen[0]['times']), ('Ana Manager', 1))

    def test_stale_save_is_refused_never_a_silent_overwrite(self):
        self.hire()
        old = self.stamp()
        self.me.patch(f'/api/products/{self.p.pk}/', {'price': '61.00'}, format='json')
        with self.assertRaises(ManagedDenied) as e:
            self.act('PATCH', f'/api/products/{self.p.pk}/', {'price': '65.00'}, expected_updated_at=old)
        self.assertEqual((e.exception.status, e.exception.code), (409, 'stale'))
        self.assertEqual(self.price(), Decimal('61.00'))
        with self.assertRaises(ManagedDenied) as e:
            self.act('PATCH', f'/api/products/{self.p.pk}/', {'price': '65.00'})
        self.assertEqual(e.exception.status, 428)

    def test_big_price_change_waits_for_his_ok(self):
        self.hire()
        r = self.act('PATCH', f'/api/products/{self.p.pk}/', {'price': '90.00'}, expected_updated_at=self.stamp())
        self.assertEqual(r.status, 202)
        self.assertEqual(self.price(), Decimal('60.00'), 'nothing changes before he says OK')
        waiting = self.me.get('/api/managed/approvals/').data['results']
        self.assertEqual((waiting[0]['kind'], waiting[0]['status']), ('price_change', 'pending'))
        r = self.me.post(f"/api/managed/approvals/{waiting[0]['id']}/approve/")
        self.assertEqual(r.data['status'], 'approved', r.data)
        self.assertEqual(self.price(), Decimal('90.00'))
        self.assertTrue(ManagedAction.objects.get().approved_by_seller)
        r = self.me.post(f"/api/managed/approvals/{waiting[0]['id']}/approve/")
        self.assertEqual(r.status_code, 400, 'answered once')

    def test_declined_change_never_happens_and_a_changed_product_expires_the_ask(self):
        self.hire()
        self.act('PATCH', f'/api/products/{self.p.pk}/', {'price': '20.00'}, expected_updated_at=self.stamp())
        a = ManagedApproval.objects.get()
        self.assertEqual(self.me.post(f'/api/managed/approvals/{a.pk}/decline/').data['status'], 'declined')
        self.assertEqual(self.price(), Decimal('60.00'))
        self.act('PATCH', f'/api/products/{self.p.pk}/', {'price': '20.00'}, expected_updated_at=self.stamp())
        b = ManagedApproval.objects.filter(status='pending').get()
        self.me.patch(f'/api/products/{self.p.pk}/', {'price': '62.00'}, format='json')
        self.assertEqual(self.me.post(f'/api/managed/approvals/{b.pk}/approve/').data['status'], 'expired')
        self.assertEqual(self.price(), Decimal('62.00'))

    def test_new_listing_waits_for_his_ok_then_is_his_product(self):
        self.hire()
        cat = Category.objects.get(name='Vegetables')
        r = self.act('POST', '/api/products/mine/', {'name': 'Okra', 'price': '40.00', 'quantity': '15', 'unit': 'kg',
                                                      'category_id': cat.pk,
                                                      'fresh_since': timezone.now().isoformat()})
        self.assertEqual(r.status, 202)
        self.assertFalse(Product.objects.filter(name='Okra').exists())
        a = ManagedApproval.objects.get()
        self.assertEqual(a.kind, 'new_listing')
        r = self.me.post(f'/api/managed/approvals/{a.pk}/approve/')
        self.assertEqual(r.data['status'], 'approved', r.data)
        okra = Product.objects.get(name='Okra')
        self.assertEqual(okra.seller_id, self.farmer.pk)

    def test_big_stock_correction_waits_small_one_goes(self):
        self.hire()
        r = self.act('POST', f'/api/farm/stock/{self.p.pk}/', {'action': 'add', 'quantity': '5'})
        self.assertEqual(r.status, 201, r.data)
        self.assertEqual(Product.objects.get(pk=self.p.pk).quantity, Decimal('25'))
        r = self.act('POST', f'/api/farm/stock/{self.p.pk}/', {'action': 'correct', 'quantity': '2', 'note': 'counted'},
                     expected_updated_at=self.stamp())
        self.assertEqual(r.status, 202)
        self.assertEqual(Product.objects.get(pk=self.p.pk).quantity, Decimal('25'))

    def test_post_for_me_allowance(self):
        self.hire()
        cfg = MarketSettings.get()
        cfg.managed_post_monthly_changes = 2
        cfg.save()
        for q in ('1', '1'):
            self.assertEqual(self.act('POST', f'/api/farm/stock/{self.p.pk}/', {'action': 'add', 'quantity': q}).status,
                             201)
        with self.assertRaises(ManagedDenied) as e:
            self.act('POST', f'/api/farm/stock/{self.p.pk}/', {'action': 'add', 'quantity': '1'})
        self.assertEqual(e.exception.code, 'allowance')


class MoneyAndRanking(_Base):
    def test_one_charge_a_month_and_stop_runs_to_month_end(self):
        self.hire()
        services.current_charge(self.farmer)
        self.assertEqual(ManagedStoreCharge.objects.filter(seller=self.farmer).count(), 1)
        self.me.post('/api/managed/stop/')
        self.assertEqual(self.act('GET', '/api/products/mine/').status, 200, 'the paid month runs to its end')
        next_month = (services.month_start() + timedelta(days=32)).replace(day=1)
        self.assertIsNone(services.current_charge(self.farmer, today=next_month))

    def test_managed_farm_is_listed_first_while_on(self):
        from products.services.promotions import with_placement_flags

        def priority():
            return with_placement_flags(Product.objects.filter(pk=self.p.pk)).get().is_priority_seller

        self.assertFalse(priority())
        self.hire(pay=False)
        self.assertFalse(priority(), 'not before the month is paid')
        ManagedStoreCharge.objects.update(status='paid')
        self.assertTrue(priority())
        switch(False)
        self.assertFalse(priority())

    def test_manager_page_lists_only_with_permission(self):
        self.hire()
        r = api(self.ana).get('/api/managed/staff/stores/')
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.data['results'][0]['shop_name'], self.farmer.shop_name)
        r = api(self.ana).post(f'/api/managed/staff/stores/{self.farmer.pk}/act/',
                               {'method': 'GET', 'path': '/api/products/mine/'}, format='json')
        self.assertEqual(r.status_code, 200, r.data)
        self.assertTrue(ManagedAccess.objects.filter(seller=self.farmer, actor=self.ana).exists())


class AdminPages(_Base):
    def test_manager_works_from_bagsakani_admin_and_support_cannot_waive(self):
        from django.urls import reverse

        self.hire()
        c = APIClient()
        c.force_login(self.ana)
        r = c.get(reverse('admin:managed_managedstore_work'))
        self.assertEqual(r.status_code, 200)
        self.assertContains(r, self.farmer.shop_name)
        page = reverse('admin:managed_managedstore_store', args=[self.farmer.pk])
        r = c.get(page)
        self.assertEqual(r.status_code, 200)
        self.assertContains(r, 'Tomato')
        r = c.post(page, {'do': 'change', 'product_id': self.p.pk, 'price': '63.00',
                          'updated_at': self.stamp()})
        self.assertIn(r.status_code, (200, 302))
        self.assertEqual(self.price(), Decimal('63.00'))
        charge = ManagedStoreCharge.objects.get()
        r = c.post(reverse('admin:managed_managedstorecharge_changelist'),
                   {'action': 'waive', '_selected_action': [charge.pk]})
        charge.refresh_from_db()
        self.assertEqual(charge.status, 'paid', 'support never touches money')
        ManagedStoreCharge.objects.update(status='owed')
        boss = user('owner@bagsakani.test')
        boss.is_staff = boss.is_superuser = True
        boss.save()
        c.force_login(boss)
        c.post(reverse('admin:managed_managedstorecharge_changelist'), {'action': 'waive', '_selected_action': [charge.pk]})
        charge.refresh_from_db()
        self.assertEqual(charge.status, 'waived', 'the owner can')

    def test_a_clerk_without_the_permission_gets_no_work_page(self):
        from django.urls import reverse

        clerk = user('clerk2@bagsakani.test')
        clerk.is_staff = True
        clerk.save()
        c = APIClient()
        c.force_login(clerk)
        self.assertIn(c.get(reverse('admin:managed_managedstore_work')).status_code, (302, 403))


class WeeklyNote(_Base):
    def test_weekly_note_only_while_on(self):
        from io import StringIO

        from django.core.management import call_command

        from notifications.models import Notification

        self.hire()
        self.act('PATCH', f'/api/products/{self.p.pk}/', {'price': '62.00'}, expected_updated_at=self.stamp())
        switch(False)
        call_command('managed_weekly_summary', stdout=StringIO())
        self.assertFalse(Notification.objects.filter(recipient=self.farmer.user, title='Your week with SmartPath').exists())
        switch(True)
        call_command('managed_weekly_summary', stdout=StringIO())
        n = Notification.objects.get(recipient=self.farmer.user, title='Your week with SmartPath')
        self.assertIn('1 thing', n.message)
