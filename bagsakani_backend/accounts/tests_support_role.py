"""SmartPath support in BagsakAni Admin: may look and help, never moves money (owner 2026-12-10)."""
import os
from decimal import Decimal
from io import StringIO
from unittest import mock

from django.contrib.auth.models import Group
from django.core.management import call_command
from django.test import TestCase
from django.urls import reverse
from rest_framework.test import APIClient

from accounts.models import User
from accounts.roles import SUPPORT_GROUP, can_handle_money, is_support
from escrow.models import Payment


def _bootstrap(**env):
    with mock.patch.dict(os.environ, env, clear=False), \
            mock.patch('django.core.management.call_command'):
        from catalog.management.commands.bootstrap_site import Command
        cmd = Command(stdout=StringIO())
        cmd._superadmin()
        cmd._support()
        return cmd.stdout.getvalue()


class SupportRoleTests(TestCase):
    def setUp(self):
        _bootstrap(BAGSAKANI_SUPERADMIN_EMAIL='', BAGSAKANI_SUPPORT_EMAILS='')
        self.group = Group.objects.get(name=SUPPORT_GROUP)
        self.support = User.objects.create_user(email='help@smartpath.test', name='Help', password='x-123456789')
        self.support.is_staff = True
        self.support.save()
        self.support.groups.add(self.group)
        self.owner = User.objects.create_superuser(email='owner@bagsakani.test', name='Owner', password='x-123456789')
        self.staff = User.objects.create_user(email='staff@bagsakani.test', name='Staff', password='x-123456789')
        self.staff.is_staff = True
        self.staff.save()

    def test_rules(self):
        self.assertTrue(is_support(self.support))
        self.assertFalse(can_handle_money(self.support))
        self.assertTrue(can_handle_money(self.staff))
        self.assertTrue(can_handle_money(self.owner))
        self.owner.groups.add(self.group)  # a super admin is never support
        self.assertFalse(is_support(self.owner))
        self.assertTrue(can_handle_money(self.owner))

    def test_group_can_view_money_but_not_change_it(self):
        codes = set(self.group.permissions.values_list('content_type__app_label', 'codename'))
        self.assertIn(('escrow', 'view_payment'), codes)
        self.assertNotIn(('escrow', 'change_payment'), codes)
        self.assertNotIn(('statements', 'change_sellerstatement'), codes)
        self.assertNotIn(('subscriptions', 'change_subscriptionpaymentaccount'), codes)
        self.assertNotIn(('market', 'change_marketsettings'), codes)
        self.assertNotIn(('agreements', 'change_selleragreement'), codes)
        self.assertNotIn(('auth', 'change_group'), codes)
        self.assertNotIn(('accounts', 'add_user'), codes)
        self.assertIn(('accounts', 'change_user'), codes)
        self.assertIn(('products', 'change_product'), codes)
        self.assertFalse(any(c.startswith('delete_') for _, c in codes))

    def test_admin_payment_page_is_read_only_with_no_money_actions(self):
        Payment.objects.create(buyer=self.staff, amount=Decimal('100.00'), provider='MANUAL', purpose='ORDER', status='PENDING')
        self.client.force_login(self.support)
        page = self.client.get(reverse('admin:escrow_payment_changelist'))
        self.assertEqual(page.status_code, 200)
        # Support's one money right is SmartPath Delivery subscription payments: the two receipt
        # actions show, but the services refuse them on anything else (below).
        self.assertContains(page, 'confirm_receipt')
        self.assertNotContains(page, 'confirm_by_hand')
        p = Payment.objects.first()
        post = self.client.post(reverse('admin:escrow_payment_changelist'),
                                {'action': 'confirm_receipt', '_selected_action': [p.pk]})
        p.refresh_from_db()
        self.assertEqual(p.status, 'PENDING')
        self.assertIn(post.status_code, (200, 302))
        self.client.force_login(self.owner)
        page = self.client.get(reverse('admin:escrow_payment_changelist'))
        self.assertContains(page, 'confirm_receipt')

    def test_admin_settings_and_pay_to_account_cannot_be_changed(self):
        self.client.force_login(self.support)
        page = self.client.get(reverse('admin:subscriptions_subscriptionpaymentaccount_changelist'))
        self.assertEqual(page.status_code, 200)
        self.assertEqual(self.client.get(reverse('admin:subscriptions_subscriptionpaymentaccount_add')).status_code, 403)

    def test_support_cannot_raise_own_rights(self):
        self.client.force_login(self.support)
        url = reverse('admin:accounts_user_change', args=[self.support.pk])
        page = self.client.get(url)
        self.assertEqual(page.status_code, 200)
        self.client.post(url, {'email': self.support.email, 'name': 'Help', 'is_superuser': 'on',
                               'is_staff': 'on', 'role': 'ADMIN'})
        self.support.refresh_from_db()
        self.assertFalse(self.support.is_superuser)
        self.assertNotEqual(self.support.role, 'ADMIN')
        owner_url = reverse('admin:accounts_user_change', args=[self.owner.pk])
        self.assertNotContains(self.client.get(owner_url), 'name="_save"')  # view only
        res = self.client.post(owner_url, {'email': 'taken@x.test', 'name': 'Taken'})
        self.assertEqual(res.status_code, 403)
        self.owner.refresh_from_db()
        self.assertEqual(self.owner.email, 'owner@bagsakani.test')
        self.assertEqual(self.client.get(reverse('admin:accounts_user_add')).status_code, 403)

    def test_statement_api_reads_but_does_not_write(self):
        api = APIClient()
        api.force_authenticate(self.support)
        self.assertEqual(api.get(reverse('admin_statement_list')).status_code, 200)
        res = api.post(reverse('admin_statement_generate'), {}, format='json')
        self.assertEqual(res.status_code, 403)
        self.assertIn('SmartPath support', str(res.data))


class SupportEmailsTests(TestCase):
    def test_super_admin_moves_only_once_the_new_owner_can_sign_in(self):
        old = User.objects.create_superuser(email='sptech@example.test', name='Old', password='x-123456789')
        out = _bootstrap(BAGSAKANI_SUPERADMIN_EMAIL='owner@bagsakani.test',
                         BAGSAKANI_SUPPORT_EMAILS='sptech@example.test')
        old.refresh_from_db()
        new = User.objects.get(email='owner@bagsakani.test')
        self.assertTrue(new.is_superuser)
        self.assertFalse(new.has_usable_password())
        self.assertTrue(old.is_superuser, out)  # nobody else can sign in yet: kept
        self.assertTrue(old.groups.filter(name=SUPPORT_GROUP).exists())

        new.set_password('x-123456789')
        new.save()
        _bootstrap(BAGSAKANI_SUPERADMIN_EMAIL='owner@bagsakani.test',
                   BAGSAKANI_SUPPORT_EMAILS='sptech@example.test')
        old.refresh_from_db()
        self.assertFalse(old.is_superuser)
        self.assertTrue(old.is_staff)
        self.assertTrue(is_support(old))
        self.assertFalse(can_handle_money(old))

    def test_the_named_super_admin_is_never_demoted(self):
        owner = User.objects.create_superuser(email='owner@bagsakani.test', name='Owner', password='x-123456789')
        User.objects.create_superuser(email='other@bagsakani.test', name='Other', password='x-123456789')
        _bootstrap(BAGSAKANI_SUPERADMIN_EMAIL='owner@bagsakani.test',
                   BAGSAKANI_SUPPORT_EMAILS='owner@bagsakani.test')
        owner.refresh_from_db()
        self.assertTrue(owner.is_superuser)


    def test_operational_staff_groups_seeded_with_proper_boundaries(self):
        from accounts.roles import CARE_GROUP, FINANCE_GROUP, ONBOARDING_GROUP, role_label
        from catalog.management.commands.bootstrap_site import Command

        cmd = Command(stdout=StringIO())
        cmd._staff_roles()

        finance = Group.objects.get(name=FINANCE_GROUP)
        care = Group.objects.get(name=CARE_GROUP)
        onboarding = Group.objects.get(name=ONBOARDING_GROUP)

        # None of the operational groups may ever delete records.
        for g in (finance, care, onboarding):
            self.assertFalse(g.permissions.filter(codename__startswith='delete_').exists())

        # Finance handles money; Care & Onboarding do not.
        u_fin = User.objects.create_user(email='fin@bagsakani.test', name='Fin', password='x-123456789',
                                         is_staff=True, role='ADMIN')
        u_fin.groups.add(finance)
        self.assertTrue(can_handle_money(u_fin))
        self.assertEqual(role_label(u_fin), 'Finance & Payments')

        u_care = User.objects.create_user(email='care@bagsakani.test', name='Care', password='x-123456789',
                                          is_staff=True, role='ADMIN')
        u_care.groups.add(care)
        self.assertFalse(can_handle_money(u_care))
        self.assertEqual(role_label(u_care), 'Customer Care')

        u_onb = User.objects.create_user(email='onb@bagsakani.test', name='Onb', password='x-123456789',
                                         is_staff=True, role='ADMIN')
        u_onb.groups.add(onboarding)
        self.assertFalse(can_handle_money(u_onb))
        self.assertEqual(role_label(u_onb), 'Farmer Onboarding & Catalog')

        # Onboarding can approve farmers & edit products/prices; Finance cannot edit products.
        self.assertIn(('sellers', 'change_sellerprofile'), set(onboarding.permissions.values_list('content_type__app_label', 'codename')))
        self.assertIn(('products', 'change_product'), set(onboarding.permissions.values_list('content_type__app_label', 'codename')))
        self.assertNotIn(('products', 'change_product'), set(finance.permissions.values_list('content_type__app_label', 'codename')))


class LedgerNeverDeletedTests(TestCase):
    """Payments, escrow, refunds and ledgers cannot be deleted, not even by a super admin."""

    def test_superuser_cannot_delete_money_records(self):
        from django.contrib import admin as dj_admin
        from django.test import RequestFactory
        from escrow.models import Dispute, OrderEscrow, Payment, Refund
        from market.models import SellerBalanceEntry, WoWFundEntry

        owner = User.objects.create_superuser(email='ledger-owner@example.com', name='Owner', password='x-Long-pass-123')
        request = RequestFactory().get('/admin/')
        request.user = owner
        for model in (Payment, OrderEscrow, Refund, Dispute, SellerBalanceEntry, WoWFundEntry):
            model_admin = dj_admin.site._registry[model]
            self.assertFalse(model_admin.has_delete_permission(request), model.__name__)
            self.assertNotIn('delete_selected', model_admin.get_actions(request), model.__name__)
        # Amount, buyer and status cannot be typed over, not even by the owner.
        pay_admin = dj_admin.site._registry[Payment]
        locked = pay_admin.get_readonly_fields(request, None)
        for name in ('amount', 'buyer', 'order', 'status', 'purpose'):
            self.assertIn(name, locked)
        self.assertNotIn('note', locked)
        self.assertFalse(pay_admin.has_add_permission(request))


class AdminUserDeletionTests(TestCase):
    """Admin never hard-deletes a person (their orders would go with them)."""

    def setUp(self):
        from django.contrib import admin as dj_admin
        from django.test import RequestFactory

        self.owner = User.objects.create_superuser(email='del-owner@example.com', name='Owner', password='x-Long-pass-123')
        self.buyer = User.objects.create_user(email='del-buyer@example.com', name='Buyer', password='x-Long-pass-123')
        self.model_admin = dj_admin.site._registry[User]
        self.request = RequestFactory().get('/admin/')
        self.request.user = self.owner

    def test_no_plain_delete_even_for_super_admin(self):
        self.assertFalse(self.model_admin.has_delete_permission(self.request, self.buyer))
        actions = self.model_admin.get_actions(self.request)
        self.assertNotIn('delete_selected', actions)
        self.assertIn('remove_personal_data', actions)

    def test_remove_personal_data_keeps_the_row(self):
        from django.contrib.messages.storage.fallback import FallbackStorage

        setattr(self.request, 'session', {})
        setattr(self.request, '_messages', FallbackStorage(self.request))
        self.model_admin.remove_personal_data(self.request, User.objects.filter(pk=self.buyer.pk))
        self.buyer.refresh_from_db()
        self.assertTrue(User.objects.filter(pk=self.buyer.pk).exists())
        self.assertNotEqual(self.buyer.email, 'del-buyer@example.com')
        self.assertFalse(self.buyer.is_active)
