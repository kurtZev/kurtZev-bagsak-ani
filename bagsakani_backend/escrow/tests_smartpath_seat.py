"""The farmer's SmartPath Delivery subscription is paid to SmartPath directly
(owner 2026-12-10): SmartPath's own account, never BagsakAni's or BagsakAni's
PayMongo; SmartPath support confirms it, BagsakAni payment staff only look;
a super admin may do either. Seats paid the old way stay BagsakAni's on paper."""
from datetime import timedelta
from decimal import Decimal
from unittest import mock

from django.test import TestCase
from django.urls import reverse
from django.utils import timezone

from accounts.models import User
from market.models import DeliverySeatSubscription
from market.testing import relax_trust, seller, user
from smartpath_income.models import SmartPathPaymentAccount
from subscriptions.models import SubscriptionPaymentAccount

from . import services, transfer
from .models import Payment
from .tests_pay_to_account import api, receipt


class SmartPathSeatTests(TestCase):
    def setUp(self):
        relax_trust()
        SubscriptionPaymentAccount.objects.create(account_name='BagsakAni Market', account_number='09171112222')
        SmartPathPaymentAccount.objects.create(account_name='SmartPath Tech', account_number='09170000001',
                                               instructions='Write SEAT and your shop name.')
        self.farmer = seller('seat-farm@e.test')
        self.staff = user('bk-staff@e.test', name='BagsakAni staff', is_staff=True)
        self.support = user('sp-help@e.test', name='SmartPath help', is_staff=True)
        from smartpath_income.tests_bill import _bootstrap_support_group

        self.support.groups.add(_bootstrap_support_group())   # the group exactly as the server sets it up
        self.support = User.objects.get(pk=self.support.pk)
        self.owner = User.objects.create_superuser(email='owner@e.test', name='Owner', password='x-123456789')

    def start(self, vehicle='tricycle'):
        r = api(self.farmer.user).post('/api/payments/seat/', {'vehicle': vehicle}, format='json')
        self.assertEqual(r.status_code, 200, r.content)
        return r.data['payment'], Payment.objects.get(pk=r.data['payment']['id'])

    def send_receipt(self, p, ref='7777777777'):
        r = api(self.farmer.user).post(f'/api/payments/{p.pk}/proof/', {'reference': ref, 'receipt': receipt()},
                                       format='multipart')
        self.assertEqual(r.status_code, 200, r.content)
        return r

    def test_the_farmer_sees_smartpaths_account_not_bagsakanis(self):
        data, p = self.start()
        self.assertEqual(p.provider, Payment.Provider.MANUAL)
        self.assertEqual(p.details['paid_to'], 'smartpath')
        self.assertEqual(p.details['pay_to_account']['account_name'], 'SmartPath Tech')
        self.assertEqual(data['pay_to']['account_name'], 'SmartPath Tech')
        self.assertEqual(data['pay_to']['account_number'], '09170000001')
        self.assertIn('SmartPath', data['pay_to']['collected_by'])
        self.assertEqual(data['checked_by'], 'smartpath')
        r = self.send_receipt(p)
        self.assertIn('SmartPath will check', r.data['message'])
        seat = api(self.farmer.user).get('/api/market/delivery-seat/')
        if seat.status_code == 200:
            self.assertEqual((seat.data['paid_to'], seat.data['payment_available']), ('smartpath', True))

    def test_never_through_bagsakanis_paymongo(self):
        with mock.patch('escrow.client.is_configured', return_value=True):
            _, p = self.start()
        self.assertEqual((p.provider, p.checkout_url), (Payment.Provider.MANUAL, ''))

    def test_not_available_until_smartpaths_account_is_set(self):
        SmartPathPaymentAccount.objects.all().delete()
        r = api(self.farmer.user).post('/api/payments/seat/', {'vehicle': 'tricycle'}, format='json')
        self.assertEqual((r.status_code, r.data['code']), (503, 'ONLINE_PAYMENT_OFF'))
        self.assertIn('SmartPath Delivery subscription', r.data['detail'])
        self.assertFalse(Payment.objects.filter(purpose=Payment.Purpose.SEAT).exists())
        SmartPathPaymentAccount.objects.create(account_name='SmartPath Tech', account_number='09170000001',
                                               is_active=False)
        self.assertEqual(api(self.farmer.user).post('/api/payments/seat/', {'vehicle': 'tricycle'},
                                                    format='json').status_code, 503)

    def test_smartpath_support_confirms_bagsakani_staff_cannot(self):
        _, p = self.start()
        self.send_receipt(p)
        with self.assertRaises(services.EscrowError) as e:
            services.confirm_manually(p, self.staff)
        self.assertEqual(e.exception.status, 403)
        with self.assertRaises(transfer.ProofError):
            transfer.reject_proof(p, self.staff, 'not found')
        p.refresh_from_db()
        self.assertEqual((p.status, p.proof_reference), (Payment.Status.PENDING, '7777777777'))
        # BagsakAni staff pressing the Admin action changes nothing either.
        self.staff.user_permissions.add(*__import__('django.contrib.auth.models', fromlist=['Permission'])
                                        .Permission.objects.filter(codename__in=['view_payment', 'change_payment']))
        self.client.force_login(self.staff)
        r = self.client.post(reverse('admin:escrow_payment_changelist'),
                             {'action': 'confirm_receipt', 'index': 0, '_selected_action': [p.pk]})
        self.assertEqual(r.status_code, 302)              # the action ran, and refused this row
        p.refresh_from_db()
        self.assertEqual(p.status, Payment.Status.PENDING)
        # SmartPath support confirms it from Admin.
        self.client.force_login(self.support)
        r = self.client.post(reverse('admin:escrow_payment_changelist'),
                             {'action': 'confirm_receipt', 'index': 0, '_selected_action': [p.pk]})
        self.assertEqual(r.status_code, 302)
        p.refresh_from_db()
        self.assertEqual((p.status, p.confirmed_by), (Payment.Status.PAID, self.support))
        self.assertEqual(p.seat.paid_to, DeliverySeatSubscription.PaidTo.SMARTPATH)

    def test_smartpath_support_can_send_a_receipt_back(self):
        _, p = self.start()
        self.send_receipt(p)
        transfer.reject_proof(p, self.support, 'Not in our account')
        p.refresh_from_db()
        self.assertEqual((p.status, p.proof_reference), (Payment.Status.PENDING, ''))

    def test_support_still_cannot_confirm_bagsakanis_payments(self):
        p = Payment.objects.create(buyer=self.farmer.user, seller=self.farmer, purpose=Payment.Purpose.REMIT,
                                   amount=Decimal('100.00'), provider=Payment.Provider.MANUAL, reference='BA-REMIT1',
                                   proof_reference='5555555555', proof_submitted_at=timezone.now())
        with self.assertRaises(services.EscrowError):
            services.confirm_manually(p, self.support)
        with self.assertRaises(transfer.ProofError):
            transfer.reject_proof(p, self.support, 'no')
        self.client.force_login(self.support)
        r = self.client.post(reverse('admin:escrow_payment_changelist'),
                             {'action': 'confirm_receipt', 'index': 0, '_selected_action': [p.pk]})
        self.assertEqual(r.status_code, 302)
        p.refresh_from_db()
        self.assertEqual(p.status, Payment.Status.PENDING)
        services.confirm_manually(p, self.staff)          # BagsakAni's own staff
        p.refresh_from_db()
        self.assertEqual(p.status, Payment.Status.PAID)

    def test_a_seat_paid_the_old_way_stays_bagsakanis(self):
        # Started before 2026-12-10: no paid_to in details, sent to BagsakAni's account.
        p = Payment.objects.create(buyer=self.farmer.user, seller=self.farmer, purpose=Payment.Purpose.SEAT,
                                   amount=Decimal('300.00'), provider=Payment.Provider.MANUAL, reference='BA-OLDSEAT',
                                   details={'vehicle': 'tricycle'}, proof_reference='4444444444',
                                   proof_submitted_at=timezone.now())
        self.assertEqual(services.payment_json(p)['checked_by'], 'bagsakani')
        with self.assertRaises(services.EscrowError):
            services.confirm_manually(p, self.support)
        services.confirm_manually(p, self.staff)
        p.refresh_from_db()
        self.assertEqual(p.seat.paid_to, DeliverySeatSubscription.PaidTo.BAGSAKANI)
        # Pressing "pay" again does not reuse it: it is paid.
        data, again = self.start()
        self.assertNotEqual(again.pk, p.pk)
        self.assertEqual(data['pay_to']['account_name'], 'SmartPath Tech')

    def test_super_admin_may_do_either(self):
        _, p = self.start()
        self.send_receipt(p)
        services.confirm_manually(p, self.owner)
        p.refresh_from_db()
        self.assertEqual(p.status, Payment.Status.PAID)

    def test_only_a_super_admin_sets_smartpaths_account(self):
        self.client.force_login(self.support)
        self.assertEqual(self.client.get(reverse('admin:smartpath_income_smartpathpaymentaccount_changelist')).status_code,
                         403 if not self.support.has_perm('smartpath_income.view_smartpathpaymentaccount') else 200)
        acct = SmartPathPaymentAccount.objects.get()
        self.client.post(reverse('admin:smartpath_income_smartpathpaymentaccount_change', args=[acct.pk]),
                         {'provider': 'GCash', 'account_name': 'Someone Else', 'account_number': '09999999999',
                          'is_active': 'on'})
        self.client.force_login(self.staff)
        self.client.post(reverse('admin:smartpath_income_smartpathpaymentaccount_change', args=[acct.pk]),
                         {'provider': 'GCash', 'account_name': 'Someone Else', 'account_number': '09999999999',
                          'is_active': 'on'})
        acct.refresh_from_db()
        self.assertEqual(acct.account_name, 'SmartPath Tech')
        self.client.force_login(self.owner)
        r = self.client.post(reverse('admin:smartpath_income_smartpathpaymentaccount_change', args=[acct.pk]),
                             {'provider': 'GCash', 'account_name': 'SmartPath Tech Corp', 'account_number': '0917-000-0002',
                              'is_active': 'on', 'instructions': ''})
        self.assertEqual(r.status_code, 302)
        acct.refresh_from_db()
        self.assertEqual((acct.account_name, acct.account_number, acct.updated_by), ('SmartPath Tech Corp', '09170000002',
                                                                                     self.owner))
        self.assertEqual(timezone.now() - acct.updated_at < timedelta(minutes=1), True)
