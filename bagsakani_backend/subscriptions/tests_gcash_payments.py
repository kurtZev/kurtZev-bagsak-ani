"""
Direct GCash payments for Pro / Premium, verified by an administrator.

    SUBMIT reference + amount + receipt -> payment PENDING, request PENDING
                                           (no benefit of any kind)
    ADMIN APPROVES -> payment VERIFIED, request APPROVED -> plan ACTIVE
    ADMIN APPROVES WITHOUT RECEIPT (permission + reason, receipt missing)
                   -> the same, with the override recorded
    ADMIN REJECTS  -> payment REJECTED, request REJECTED -> plan unchanged

The GCash account comes from the database (Subscription Payment Settings),
every price from the server's plan table, and each payment keeps a copy of
the account it was sent to.

``gcash_payment()`` / ``gcash_payment_form()`` build a valid payment for any
test that needs a paid plan, the way ``products.tests_product_image`` shares
``make_image_bytes``.
"""

import itertools
import shutil
import tempfile
from datetime import timedelta
from decimal import Decimal

from django.contrib.auth import get_user_model
from django.contrib.auth.models import Permission
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import override_settings
from django.urls import reverse
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APIClient, APITestCase

from notifications.models import Notification
from products.tests_product_image import make_image_bytes
from subscriptions import plans
from subscriptions.models import (
    SellerSubscription,
    SubscriptionPaymentAccount,
    SubscriptionRequest,
)
from subscriptions.services import (
    SubscriptionRequestError,
    approve_subscription_request,
    approve_without_receipt,
    reject_subscription_request,
    submit_subscription_request,
    user_has_active_premium_subscription,
    user_has_active_pro_subscription,
)

User = get_user_model()

SUBSCRIBE_URL = '/api/subscriptions/subscribe/'
SETTINGS_URL = '/api/subscriptions/payment-settings/'
CURRENT_URL = '/api/subscriptions/current/'
HISTORY_URL = '/api/subscriptions/requests/'

_references = itertools.count(1)


def ensure_payment_account(**fields):
    """The configured GCash account (pk=1), created for the test when missing."""
    account, _ = SubscriptionPaymentAccount.objects.update_or_create(
        pk=SubscriptionPaymentAccount.SINGLETON_PK,
        defaults={
            'account_name': 'BagSakAni',
            'account_number': '09171234567',
            'instructions': 'Send the exact subscription amount to this GCash account.',
            'is_active': True,
            **fields,
        },
    )
    return account


def receipt_file(name='receipt.jpg'):
    return SimpleUploadedFile(name, make_image_bytes(), content_type='image/jpeg')


def next_reference():
    """A unique 13-digit GCash-style reference number."""
    return f'{9000000000000 + next(_references)}'


def gcash_payment(plan_id, **overrides):
    """Keyword arguments for ``submit_subscription_request`` paying the right amount."""
    if not SubscriptionPaymentAccount.current():
        ensure_payment_account()
    return {
        'receipt': receipt_file(),
        'payment_reference': next_reference(),
        'amount_paid': Decimal(plans.plan(plan_id)['price']),
        'payment_date': timezone.localdate(),
        **overrides,
    }


def gcash_payment_form(plan_id, **overrides):
    """The same payment as multipart form fields for ``/api/subscriptions/subscribe/``."""
    data = gcash_payment(plan_id)
    data['amount_paid'] = str(data['amount_paid'])
    data['payment_date'] = data['payment_date'].isoformat()
    return {'plan_id': plan_id, **data, **overrides}


@override_settings(MEDIA_ROOT=tempfile.mkdtemp(prefix='bagsakani-test-media-gcash-'))
@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class GCashPaymentTestCase(APITestCase):

    @classmethod
    def tearDownClass(cls):
        from django.conf import settings
        shutil.rmtree(settings.MEDIA_ROOT, ignore_errors=True)
        super().tearDownClass()

    def setUp(self):
        self.admin = User.objects.create_superuser(
            email='admin@gcash.test', password='TestPass123!', name='Admin',
        )
        self.seller = User.objects.create_user(
            email='seller@gcash.test', password='TestPass123!', name='Seller', role=User.Role.SELLER,
        )
        self.other = User.objects.create_user(
            email='other@gcash.test', password='TestPass123!', name='Other', role=User.Role.SELLER,
        )
        self.account = ensure_payment_account()

    def client_for(self, user):
        client = APIClient()
        client.force_authenticate(user=User.objects.get(pk=user.pk))
        return client

    def submit(self, plan='pro', user=None, **overrides):
        return self.client_for(user or self.seller).post(
            SUBSCRIBE_URL, gcash_payment_form(plan, **overrides), format='multipart',
        )

    def pending_without_receipt(self, user=None, plan='pro', reference='123456789', amount=None):
        cfg = plans.plan(plan)
        return SubscriptionRequest.objects.create(
            user=user or self.seller,
            plan_id=plan,
            price=Decimal(cfg['price']),
            duration_days=cfg['duration_days'],
            payment_method='GCASH',
            payment_reference=reference,
            amount_paid=Decimal(amount if amount is not None else cfg['price']),
            payment_date=timezone.localdate(),
            paid_to_account_name=self.account.account_name,
            paid_to_account_number=self.account.account_number,
        )

    def override(self, request_id, reason='Payment verified directly through GCash transaction history.', actor=None):
        return self.client_for(actor or self.admin).post(
            f'/api/admin/subscriptions/{request_id}/approve-without-receipt/', {'reason': reason}, format='json',
        )

    def approve(self, request_id, actor=None):
        return self.client_for(actor or self.admin).post(f'/api/admin/subscriptions/{request_id}/approve/')

    def reject(self, request_id, reason='Invalid/incorrect payment', actor=None):
        return self.client_for(actor or self.admin).post(
            f'/api/admin/subscriptions/{request_id}/reject/', {'reason': reason}, format='json',
        )

    def current(self, user=None):
        return self.client_for(user or self.seller).get(CURRENT_URL).data

    def is_pro(self, user=None):
        return user_has_active_pro_subscription(User.objects.get(pk=(user or self.seller).pk))


# 1, 17 — payment settings come from the database
@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class PaymentSettingsTests(GCashPaymentTestCase):

    def test_user_retrieves_active_gcash_settings(self):
        response = self.client_for(self.seller).get(SETTINGS_URL)

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['gcash_enabled'], True)
        self.assertEqual(response.data['gcash_account_name'], 'BagSakAni')
        self.assertEqual(response.data['gcash_number'], '09171234567')
        self.assertEqual(response.data['payment_instructions'], self.account.instructions)
        self.assertIsNone(response.data['gcash_qr_url'])
        self.assertEqual(response.data['pro_price'], '99.00')
        self.assertEqual(response.data['premium_price'], '399.00')

    def test_settings_expose_only_subscriber_safe_fields(self):
        data = self.client_for(self.seller).get(SETTINGS_URL).data
        self.assertEqual(set(data), {
            'gcash_enabled', 'payment_method', 'gcash_account_name', 'gcash_number', 'gcash_qr_url',
            'payment_instructions', 'pro_price', 'premium_price', 'pro_duration_days',
            'premium_duration_days', 'updated_at',
        })

    def test_settings_require_authentication(self):
        self.assertIn(APIClient().get(SETTINGS_URL).status_code, (401, 403))

    def test_changing_the_account_updates_the_settings(self):
        self.client.force_login(self.admin)
        response = self.client.post(
            reverse('admin:subscriptions_subscriptionpaymentaccount_change', args=[self.account.pk]),
            {
                'provider': 'GCash', 'account_name': 'BagSakAni Payments', 'account_number': '0998 765 4321',
                'instructions': 'New instructions', 'is_active': 'on',
            },
        )
        self.assertEqual(response.status_code, 302)

        data = self.client_for(self.seller).get(SETTINGS_URL).data
        self.assertEqual(data['gcash_number'], '09987654321')
        self.assertEqual(data['gcash_account_name'], 'BagSakAni Payments')
        self.assertEqual(SubscriptionPaymentAccount.objects.get().updated_by, self.admin)

    def test_qr_code_upload_is_served_in_the_settings(self):
        self.client.force_login(self.admin)
        response = self.client.post(
            reverse('admin:subscriptions_subscriptionpaymentaccount_change', args=[self.account.pk]),
            {
                'provider': 'GCash', 'account_name': 'BagSakAni', 'account_number': '09171234567',
                'instructions': '', 'is_active': 'on', 'qr_code': receipt_file('qr.jpg'),
            },
        )
        self.assertEqual(response.status_code, 302)

        url = self.client_for(self.seller).get(SETTINGS_URL).data['gcash_qr_url']
        self.assertTrue(url.startswith('http://testserver/'), url)
        self.assertIn('subscription_payment_qr/', url)
        self.assertNotIn('qr.jpg', url)

    def test_qr_code_must_be_an_image(self):
        self.client.force_login(self.admin)
        response = self.client.post(
            reverse('admin:subscriptions_subscriptionpaymentaccount_change', args=[self.account.pk]),
            {
                'provider': 'GCash', 'account_name': 'BagSakAni', 'account_number': '09171234567',
                'is_active': 'on',
                'qr_code': SimpleUploadedFile('qr.png', b'not an image', content_type='image/png'),
            },
        )
        self.assertEqual(response.status_code, 200)  # form redisplayed with the error
        self.assertFalse(SubscriptionPaymentAccount.objects.get().qr_code)

    def test_disabled_gcash_hides_the_account_and_refuses_payments(self):
        SubscriptionPaymentAccount.objects.filter(pk=self.account.pk).update(is_active=False)

        data = self.client_for(self.seller).get(SETTINGS_URL).data
        self.assertFalse(data['gcash_enabled'])
        self.assertIsNone(data['gcash_number'])
        self.assertIsNone(data['gcash_account_name'])

        response = self.client_for(self.seller).post(SUBSCRIBE_URL, {
            'plan_id': 'pro', 'receipt': receipt_file(), 'payment_reference': next_reference(),
            'amount_paid': '99.00', 'payment_date': timezone.localdate().isoformat(),
        }, format='multipart')
        self.assertEqual(response.status_code, status.HTTP_503_SERVICE_UNAVAILABLE)
        self.assertEqual(response.data['error_code'], 'PAYMENT_ACCOUNT_UNAVAILABLE')
        self.assertFalse(SubscriptionRequest.objects.exists())

    def test_normal_user_cannot_change_payment_settings(self):
        self.client.force_login(self.seller)
        self.client.post(
            reverse('admin:subscriptions_subscriptionpaymentaccount_change', args=[self.account.pk]),
            {'provider': 'GCash', 'account_name': 'Thief', 'account_number': '09000000000', 'is_active': 'on'},
        )
        self.assertEqual(SubscriptionPaymentAccount.objects.get().account_number, '09171234567')

        # The settings API is read-only.
        response = self.client_for(self.seller).post(SETTINGS_URL, {'gcash_number': '09000000000'})
        self.assertEqual(response.status_code, status.HTTP_405_METHOD_NOT_ALLOWED)


# 2, 3, 8, 9, 10, 16 — submitting a payment
@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class SubmissionTests(GCashPaymentTestCase):

    def test_unauthenticated_user_cannot_submit(self):
        response = APIClient().post(SUBSCRIBE_URL, gcash_payment_form('pro'), format='multipart')
        self.assertIn(response.status_code, (401, 403))
        self.assertFalse(SubscriptionRequest.objects.exists())

    def test_valid_payment_is_pending_and_grants_nothing(self):
        reference = next_reference()
        response = self.submit('pro', payment_reference=reference)

        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        req = SubscriptionRequest.objects.get(pk=response.data['request']['id'])
        self.assertEqual((req.status, req.payment_status), ('PENDING', 'PENDING'))
        self.assertEqual((req.plan_id, req.price, req.amount_paid), ('pro', Decimal('99.00'), Decimal('99.00')))
        self.assertEqual(req.payment_method, 'GCASH')
        self.assertEqual(req.payment_reference, reference)
        self.assertEqual(req.payment_date, timezone.localdate())
        self.assertTrue(req.receipt)
        self.assertTrue(req.receipt.name.startswith('subscription_receipts/seller/'))
        self.assertNotIn('receipt.jpg', req.receipt.name)
        self.assertEqual((req.paid_to_account_name, req.paid_to_account_number), ('BagSakAni', '09171234567'))

        state = self.current()
        self.assertEqual((state['status'], state['is_active'], state['active_plan']), ('PENDING', False, 'free'))
        self.assertEqual(state['pending_request']['payment_status'], 'PENDING')
        self.assertEqual(state['subscription']['plan_id'], 'free')
        self.assertFalse(self.is_pro())

    def test_reference_spaces_are_normalized(self):
        response = self.submit('pro', payment_reference=' 1234 567 890123 ')
        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        self.assertEqual(response.data['request']['payment_reference'], '1234567890123')

    def test_receipt_is_required(self):
        data = gcash_payment_form('pro', payment_reference='123456789')
        del data['receipt']
        response = self.client_for(self.seller).post(SUBSCRIBE_URL, data, format='multipart')

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data['receipt'], ['Please upload your GCash payment receipt before submitting.'])
        self.assertFalse(SubscriptionRequest.objects.exists())

    def test_payment_with_reference_and_receipt_is_accepted(self):
        response = self.submit('pro', payment_reference='123456789')

        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        self.assertTrue(response.data['request']['has_receipt'])
        req = SubscriptionRequest.objects.get()
        self.assertTrue(req.receipt)
        self.assertFalse(req.receipt_override)
        self.assertFalse(self.is_pro())

    def test_client_cannot_set_the_receipt_override(self):
        data = gcash_payment_form('pro', receipt_override='true', receipt_override_reason='trust me')
        del data['receipt']
        self.assertEqual(
            self.client_for(self.seller).post(SUBSCRIBE_URL, data, format='multipart').status_code,
            status.HTTP_400_BAD_REQUEST,
        )
        response = self.submit('pro', receipt_override='true', receipt_override_reason='trust me')
        req = SubscriptionRequest.objects.get(pk=response.data['request']['id'])
        self.assertEqual((req.receipt_override, req.receipt_override_reason), (False, ''))

    def test_payment_without_a_receipt_has_no_receipt_to_fetch(self):
        req = self.pending_without_receipt()
        self.assertEqual(
            self.client_for(self.seller).get(f'{HISTORY_URL}{req.id}/receipt/').status_code,
            status.HTTP_404_NOT_FOUND,
        )

    def test_receipt_must_be_a_real_image(self):
        bogus = SimpleUploadedFile('receipt.jpg', b'%PDF-1.4 not an image', content_type='image/jpeg')
        response = self.submit('pro', receipt=bogus)
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertFalse(SubscriptionRequest.objects.exists())

    def test_receipt_size_is_limited(self):
        big = SimpleUploadedFile(
            'receipt.jpg', make_image_bytes() + b'\0' * (6 * 1024 * 1024), content_type='image/jpeg',
        )
        response = self.submit('pro', receipt=big)
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_reference_number_is_required(self):
        response = self.submit('pro', payment_reference='')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('payment_reference', response.data)
        self.assertFalse(SubscriptionRequest.objects.exists())

    def test_reference_number_must_look_like_one(self):
        response = self.submit('pro', payment_reference='paid na po')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data['error_code'], 'INVALID_REFERENCE')

    def test_amount_and_date_are_required(self):
        for field in ('amount_paid', 'payment_date'):
            data = gcash_payment_form('pro')
            del data[field]
            response = self.client_for(self.seller).post(SUBSCRIBE_URL, data, format='multipart')
            self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST, field)
            self.assertIn(field, response.data)

    def test_future_payment_date_is_refused(self):
        response = self.submit('pro', payment_date=(timezone.localdate() + timedelta(days=5)).isoformat())
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('payment_date', response.data)

    def test_wrong_amount_is_recorded_flagged_and_never_activates(self):
        response = self.submit('pro', amount_paid='9.00')

        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertIn('does not match', response.data['message'])
        self.assertFalse(response.data['request']['amount_matches'])
        req = SubscriptionRequest.objects.get()
        self.assertEqual((req.price, req.amount_paid), (Decimal('99.00'), Decimal('9.00')))

        approve = self.approve(req.id)
        self.assertEqual(approve.status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(approve.data['error_code'], 'AMOUNT_MISMATCH')
        req.refresh_from_db()
        self.assertEqual((req.status, req.payment_status), ('PENDING', 'PENDING'))
        self.assertFalse(self.is_pro())

    def test_client_cannot_set_price_or_any_status(self):
        response = self.submit(
            'premium', price='1.00', status='APPROVED', payment_status='VERIFIED', approved_by=self.seller.pk,
            reviewed_by=self.seller.pk, reviewed_at='2026-01-01T00:00:00Z', activated_at='2026-01-01T00:00:00Z',
            is_active='true', end_date='2099-01-01T00:00:00Z',
        )

        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        req = SubscriptionRequest.objects.get()
        self.assertEqual((req.price, req.status, req.payment_status), (Decimal('399.00'), 'PENDING', 'PENDING'))
        self.assertIsNone(req.reviewed_by)
        self.assertIsNone(req.reviewed_at)
        self.assertIsNone(req.activated_at)
        self.assertFalse(user_has_active_premium_subscription(self.seller))

    def test_cash_or_other_methods_are_refused(self):
        response = self.submit('pro', payment_method='COD')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('payment_method', response.data)

    def test_double_tap_returns_the_same_payment(self):
        reference = next_reference()
        first = self.submit('pro', payment_reference=reference)
        second = self.submit('pro', payment_reference=reference)

        self.assertEqual(first.status_code, status.HTTP_201_CREATED)
        self.assertEqual(second.status_code, status.HTTP_200_OK)
        self.assertEqual(first.data['request']['id'], second.data['request']['id'])
        self.assertEqual(SubscriptionRequest.objects.count(), 1)

    def test_second_payment_while_one_is_pending_is_refused(self):
        self.submit('pro')
        response = self.submit('premium')

        self.assertEqual(response.status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(response.data['error_code'], 'SUBSCRIPTION_PENDING_APPROVAL')
        self.assertEqual(SubscriptionRequest.objects.get().plan_id, 'pro')

    def test_a_reference_cannot_back_two_payments(self):
        reference = next_reference()
        self.assertEqual(self.submit('pro', payment_reference=reference).status_code, 201)

        response = self.submit('pro', user=self.other, payment_reference=reference)
        self.assertEqual(response.status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(response.data['error_code'], 'REFERENCE_ALREADY_USED')

    def test_submission_notifies_the_user(self):
        self.submit('pro')
        notification = Notification.objects.get(recipient=self.seller)
        self.assertIn('waiting for admin verification', notification.message)


# 4, 5, 6, 7, 19 — ownership and admin-only actions
@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class AuthorizationTests(GCashPaymentTestCase):

    def test_user_sees_only_their_own_payments(self):
        mine = self.submit('pro').data['request']['id']
        theirs = self.submit('premium', user=self.other).data['request']['id']
        client = self.client_for(self.seller)

        self.assertEqual([row['id'] for row in client.get(HISTORY_URL).data], [mine])
        self.assertEqual(client.get(f'{HISTORY_URL}{mine}/').status_code, status.HTTP_200_OK)
        self.assertEqual(client.get(f'{HISTORY_URL}{theirs}/').status_code, status.HTTP_404_NOT_FOUND)

    def test_user_cannot_change_a_payment_or_its_status(self):
        request_id = self.submit('pro').data['request']['id']
        client = self.client_for(self.seller)
        body = {'status': 'APPROVED', 'payment_status': 'VERIFIED', 'price': '1.00'}

        for method in (client.patch, client.put, client.post):
            method(f'{HISTORY_URL}{request_id}/', body, format='json')
        client.delete(f'{HISTORY_URL}{request_id}/')

        req = SubscriptionRequest.objects.get(pk=request_id)
        self.assertEqual((req.status, req.payment_status, req.price), ('PENDING', 'PENDING', Decimal('99.00')))

    def test_user_cannot_approve_their_own_payment(self):
        request_id = self.submit('pro').data['request']['id']

        for url in (f'/api/admin/subscriptions/{request_id}/approve/', f'/api/subscriptions/{request_id}/approve/'):
            self.assertEqual(self.client_for(self.seller).post(url).status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(SubscriptionRequest.objects.get(pk=request_id).status, 'PENDING')
        self.assertFalse(self.is_pro())

    def test_normal_user_cannot_use_admin_review(self):
        request_id = self.submit('pro').data['request']['id']
        client = self.client_for(self.other)

        self.assertEqual(client.get('/api/admin/subscriptions/').status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(client.post(f'/api/admin/subscriptions/{request_id}/reject/', {'reason': 'x'}).status_code,
                         status.HTTP_403_FORBIDDEN)
        self.assertEqual(APIClient().post(f'/api/admin/subscriptions/{request_id}/approve/').status_code in (401, 403),
                         True)

        self.client.force_login(self.other)
        self.client.post(reverse('admin:subscriptions_subscriptionrequest_approve', args=[request_id]))
        self.assertEqual(SubscriptionRequest.objects.get(pk=request_id).status, 'PENDING')

    def test_receipt_is_served_only_to_its_owner_and_admins(self):
        request_id = self.submit('pro').data['request']['id']
        url = f'{HISTORY_URL}{request_id}/receipt/'

        owner = self.client_for(self.seller).get(url)
        self.assertEqual(owner.status_code, status.HTTP_200_OK)
        self.assertEqual(owner['Content-Type'], 'image/jpeg')
        self.assertIn('no-store', owner['Cache-Control'])
        self.assertEqual(b''.join(owner.streaming_content)[:2], b'\xff\xd8')

        self.assertEqual(self.client_for(self.admin).get(url).status_code, status.HTTP_200_OK)
        self.assertEqual(self.client_for(self.other).get(url).status_code, status.HTTP_404_NOT_FOUND)
        self.assertIn(APIClient().get(url).status_code, (401, 403))

    def test_payment_payload_never_exposes_the_storage_path(self):
        request_id = self.submit('pro').data['request']['id']
        row = self.client_for(self.seller).get(f'{HISTORY_URL}{request_id}/').data
        req = SubscriptionRequest.objects.get(pk=request_id)

        self.assertTrue(row['has_receipt'])
        self.assertTrue(row['receipt_url'].endswith(f'/api/subscriptions/requests/{request_id}/receipt/'))
        self.assertNotIn(req.receipt.name, str(row))


# 11, 12, 13, 14, 15 — admin review
@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class ReviewTests(GCashPaymentTestCase):

    def test_admin_approval_verifies_the_payment_and_activates_pro(self):
        request_id = self.submit('pro').data['request']['id']
        self.assertFalse(self.is_pro())

        response = self.approve(request_id)

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        req = SubscriptionRequest.objects.get(pk=request_id)
        self.assertEqual((req.status, req.payment_status), ('APPROVED', 'VERIFIED'))
        self.assertEqual(req.reviewed_by, self.admin)
        self.assertIsNotNone(req.reviewed_at)
        self.assertIsNotNone(req.activated_at)

        # The existing entitlement row carries the plan, with its own term.
        sub = SellerSubscription.objects.get(user=self.seller)
        self.assertEqual((sub.plan_id, sub.status), ('pro', 'ACTIVE'))
        self.assertAlmostEqual(sub.end_date, timezone.now() + timedelta(days=30), delta=timedelta(minutes=1))
        self.assertEqual(req.expires_at, sub.end_date)
        self.assertTrue(self.is_pro())

        state = self.current()
        self.assertEqual((state['status'], state['is_active'], state['plan']), ('ACTIVE', True, 'pro'))
        self.assertEqual(state['limits']['max_products'], plans.PLANS['pro']['max_products'])
        self.assertTrue(state['features']['promote'])

        notification = Notification.objects.filter(recipient=self.seller).order_by('-id').first()
        self.assertIn('approved and is now active', notification.message)

    def test_premium_approval_uses_the_premium_term(self):
        request_id = self.submit('premium').data['request']['id']
        self.approve(request_id)
        sub = SellerSubscription.objects.get(user=self.seller)
        self.assertEqual(sub.plan_id, 'premium')
        self.assertAlmostEqual(sub.end_date, timezone.now() + timedelta(days=90), delta=timedelta(minutes=1))

    def test_rejection_activates_nothing_and_tells_the_user_why(self):
        request_id = self.submit('pro').data['request']['id']

        response = self.reject(request_id, reason='Payment amount does not match the selected subscription plan.')

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        req = SubscriptionRequest.objects.get(pk=request_id)
        self.assertEqual((req.status, req.payment_status), ('REJECTED', 'REJECTED'))
        self.assertEqual(req.rejection_reason, 'Payment amount does not match the selected subscription plan.')
        self.assertIsNotNone(req.reviewed_at)
        self.assertFalse(self.is_pro())

        state = self.current()
        self.assertEqual((state['status'], state['is_active']), ('REJECTED', False))
        self.assertEqual(state['rejection_reason'], req.rejection_reason)

        notification = Notification.objects.filter(recipient=self.seller).order_by('-id').first()
        self.assertIn('rejected', notification.message)
        self.assertIn(req.rejection_reason, notification.message)

    def test_rejection_requires_a_reason(self):
        request_id = self.submit('pro').data['request']['id']

        response = self.reject(request_id, reason='   ')

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data['error_code'], 'REJECTION_REASON_REQUIRED')
        self.assertEqual(SubscriptionRequest.objects.get(pk=request_id).status, 'PENDING')

    def test_admin_page_rejection_requires_a_reason(self):
        request_id = self.submit('pro').data['request']['id']
        self.client.force_login(self.admin)
        url = reverse('admin:subscriptions_subscriptionrequest_reject', args=[request_id])

        self.assertContains(self.client.get(url), '(required)')
        self.client.post(url, {'rejection_reason': ''})
        self.assertEqual(SubscriptionRequest.objects.get(pk=request_id).status, 'PENDING')

    def test_double_approval_activates_benefits_once(self):
        request_id = self.submit('pro').data['request']['id']
        self.approve(request_id)
        end = SellerSubscription.objects.get(user=self.seller).end_date

        self.assertEqual(self.approve(request_id).status_code, status.HTTP_200_OK)
        approve_subscription_request(SubscriptionRequest.objects.get(pk=request_id), self.admin)

        self.assertEqual(SellerSubscription.objects.get(user=self.seller).end_date, end)
        self.assertEqual(
            Notification.objects.filter(recipient=self.seller, event_id=f'sub_request_approved_{request_id}').count(), 1,
        )

    def test_approved_or_rejected_payments_cannot_be_reviewed_again(self):
        approved = self.submit('pro').data['request']['id']
        self.approve(approved)
        self.assertEqual(self.reject(approved).status_code, status.HTTP_409_CONFLICT)

        rejected = self.submit('pro').data['request']['id']
        self.reject(rejected)
        response = self.approve(rejected)
        self.assertEqual(response.status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(response.data['error_code'], 'NOT_PENDING')

    def test_payment_without_proof_cannot_be_approved(self):
        # e.g. a request an older app build sent before receipts were required.
        legacy = SubscriptionRequest.objects.create(user=self.seller, plan_id='pro', price=Decimal('99.00'))

        response = self.approve(legacy.id)

        self.assertEqual(response.status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(response.data['error_code'], 'PAYMENT_INCOMPLETE')
        self.assertFalse(self.is_pro())

    def test_user_can_submit_a_new_payment_after_rejection(self):
        reference = next_reference()
        first = self.submit('pro', payment_reference=reference).data['request']['id']
        self.reject(first, reason='Receipt is unreadable.')

        # The same GCash payment may be resubmitted once its rejection freed it.
        second = self.submit('pro', payment_reference=reference)

        self.assertEqual(second.status_code, status.HTTP_201_CREATED, second.data)
        self.assertNotEqual(second.data['request']['id'], first)
        old = SubscriptionRequest.objects.get(pk=first)
        self.assertEqual((old.status, old.payment_status, old.rejection_reason),
                         ('REJECTED', 'REJECTED', 'Receipt is unreadable.'))
        self.assertEqual(self.current()['status'], 'PENDING')

    def test_admin_changelist_shows_payment_columns(self):
        request_id = self.submit('pro', amount_paid='90.00').data['request']['id']
        self.client.force_login(self.admin)

        response = self.client.get(reverse('admin:subscriptions_subscriptionrequest_changelist'))

        self.assertContains(response, 'seller@gcash.test')
        self.assertContains(response, 'Payment status')
        self.assertContains(response, 'expected ₱99.00')
        self.assertContains(response, reverse('admin:subscriptions_subscriptionrequest_approve', args=[request_id]))
        self.assertContains(response, 'GCash receiving number')
        self.assertContains(response, '09171234567')
        detail = self.client.get(reverse('admin:subscriptions_subscriptionrequest_change', args=[request_id]))
        self.assertContains(detail, 'Payment receipt')
        self.assertContains(detail, '<img', html=False)

    def test_normal_approve_refuses_a_payment_without_a_receipt(self):
        req = self.pending_without_receipt()

        response = self.approve(req.id)

        self.assertEqual(response.status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(response.data['error_code'], 'RECEIPT_MISSING')
        req.refresh_from_db()
        self.assertEqual((req.status, req.payment_status), ('PENDING', 'PENDING'))
        self.assertFalse(self.is_pro())

    def test_admin_page_explains_why_an_approval_failed(self):
        request_id = self.submit('pro', amount_paid='9.00').data['request']['id']
        self.client.force_login(self.admin)

        response = self.client.post(
            reverse('admin:subscriptions_subscriptionrequest_approve', args=[request_id]), follow=True,
        )

        self.assertContains(response, 'does not match')
        self.assertEqual(SubscriptionRequest.objects.get(pk=request_id).status, 'PENDING')

    def test_payment_records_are_never_deleted_from_admin(self):
        request_id = self.submit('pro').data['request']['id']
        self.reject(request_id)
        self.client.force_login(self.admin)

        self.client.post(reverse('admin:subscriptions_subscriptionrequest_delete', args=[request_id]), {'post': 'yes'})
        self.assertTrue(SubscriptionRequest.objects.filter(pk=request_id).exists())


# 18 — history keeps the account each payment was sent to
@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class HistoryTests(GCashPaymentTestCase):

    def test_old_payments_keep_the_original_account(self):
        old_id = self.submit('pro').data['request']['id']
        self.reject(old_id)

        ensure_payment_account(account_number='09987654321', account_name='BagSakAni New')
        new_id = self.submit('pro').data['request']['id']

        rows = {row['id']: row for row in self.client_for(self.seller).get(HISTORY_URL).data}
        self.assertEqual(rows[old_id]['paid_to_account_number'], '09171234567')
        self.assertEqual(rows[old_id]['paid_to_account_name'], 'BagSakAni')
        self.assertEqual(rows[new_id]['paid_to_account_number'], '09987654321')
        self.assertEqual(self.client_for(self.seller).get(SETTINGS_URL).data['gcash_number'], '09987654321')

    def test_history_lists_every_payment_newest_first(self):
        first = self.submit('pro').data['request']['id']
        self.reject(first)
        second = self.submit('premium').data['request']['id']

        rows = self.client_for(self.seller).get(HISTORY_URL).data
        self.assertEqual([r['id'] for r in rows], [second, first])
        self.assertEqual(rows[1]['payment_status'], 'REJECTED')
        for key in ('plan_name', 'price', 'amount_paid', 'payment_method', 'payment_reference',
                    'payment_date', 'submitted_at', 'payment_status', 'status', 'rejection_reason'):
            self.assertIn(key, rows[0])

    def test_withdrawn_payment_is_kept_and_marked(self):
        request_id = self.submit('pro').data['request']['id']
        self.client_for(self.seller).post('/api/subscriptions/cancel/')

        req = SubscriptionRequest.objects.get(pk=request_id)
        self.assertEqual((req.status, req.payment_status), ('CANCELLED', 'CANCELLED'))


# 20 — the end-to-end scenario, and the rest of the plan system still works
@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class EndToEndTests(GCashPaymentTestCase):

    def test_pro_payment_from_submission_to_activation_then_a_rejected_one(self):
        # Admin configures the account; the app reads it from Django.
        settings_data = self.client_for(self.seller).get(SETTINGS_URL).data
        self.assertTrue(settings_data['gcash_enabled'])
        self.assertEqual(settings_data['pro_price'], '99.00')

        # User pays ₱99, then submits the GCash reference and the receipt.
        submitted = self.submit('pro', payment_reference='123456789', amount_paid=settings_data['pro_price'])
        self.assertEqual(submitted.status_code, status.HTTP_201_CREATED, submitted.data)
        request_id = submitted.data['request']['id']
        req = SubscriptionRequest.objects.get(pk=request_id)
        self.assertEqual((req.payment_status, req.status), ('PENDING', 'PENDING'))
        self.assertEqual(self.current()['status'], 'PENDING')
        self.assertFalse(self.is_pro())

        # Admin approves.
        self.assertEqual(self.approve(request_id).status_code, 200)
        req.refresh_from_db()
        self.assertEqual((req.payment_status, req.status), ('VERIFIED', 'APPROVED'))
        self.assertEqual(self.current()['status'], 'ACTIVE')
        self.assertTrue(self.is_pro())

        # A second user's payment is rejected.
        other_id = self.submit('pro', user=self.other).data['request']['id']
        self.assertEqual(self.reject(other_id, reason='Invalid/incorrect payment').status_code, 200)
        other_req = SubscriptionRequest.objects.get(pk=other_id)
        self.assertEqual((other_req.payment_status, other_req.status), ('REJECTED', 'REJECTED'))
        self.assertEqual(self.current(self.other)['status'], 'REJECTED')
        self.assertFalse(self.is_pro(self.other))
        self.assertTrue(
            Notification.objects.filter(recipient=self.other, message__contains='Invalid/incorrect payment').exists()
        )

    def test_trial_and_free_plan_are_unaffected(self):
        state = self.current(self.other)
        self.assertIn(state['status'], ('FREE', 'TRIAL'))

        response = self.client_for(self.seller).post(SUBSCRIBE_URL, {'plan_id': 'free'}, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertFalse(SubscriptionRequest.objects.exists())

    def test_service_refuses_a_payment_without_a_receipt(self):
        with self.assertRaises(SubscriptionRequestError) as ctx:
            submit_subscription_request(self.seller, 'pro', **gcash_payment('pro', receipt=None))
        self.assertEqual(ctx.exception.code, 'RECEIPT_REQUIRED')
        self.assertFalse(SubscriptionRequest.objects.exists())

    def test_service_refuses_a_payment_without_a_reference(self):
        with self.assertRaises(SubscriptionRequestError) as ctx:
            submit_subscription_request(self.seller, 'pro', **gcash_payment('pro', payment_reference='  '))
        self.assertEqual(ctx.exception.code, 'REFERENCE_REQUIRED')

    def test_service_rejection_needs_a_reason(self):
        req, _ = submit_subscription_request(self.seller, 'pro', **gcash_payment('pro'))
        with self.assertRaises(SubscriptionRequestError):
            reject_subscription_request(req, self.admin, '')


# 7, 9, 10, 11, 12 — the admin receipt override
@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class ReceiptOverrideTests(GCashPaymentTestCase):

    def staff(self, email, *, can_override, can_review=True):
        user = User.objects.create_user(email=email, password='TestPass123!', name='Staff', is_staff=True)
        codenames = (['change_subscriptionrequest', 'view_subscriptionrequest'] if can_review else [])
        if can_override:
            codenames.append('approve_without_receipt')
        user.user_permissions.add(*Permission.objects.filter(
            content_type__app_label='subscriptions', codename__in=codenames,
        ))
        return User.objects.get(pk=user.pk)

    def test_admin_approves_without_receipt_and_the_override_is_recorded(self):
        req = self.pending_without_receipt()

        response = self.override(req.id)

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        req.refresh_from_db()
        self.assertEqual((req.status, req.payment_status), ('APPROVED', 'VERIFIED'))
        self.assertTrue(req.receipt_override)
        self.assertEqual(req.receipt_override_reason, 'Payment verified directly through GCash transaction history.')
        self.assertEqual(req.reviewed_by, self.admin)
        self.assertIsNotNone(req.reviewed_at)
        self.assertFalse(req.receipt)
        self.assertTrue(response.data['request']['receipt_override'])

        self.assertTrue(self.is_pro())
        self.assertEqual(self.current()['status'], 'ACTIVE')
        self.assertEqual(SellerSubscription.objects.get(user=self.seller).plan_id, 'pro')

        # The user gets the normal approval message, not the admin's note.
        note = Notification.objects.get(recipient=self.seller, event_id=f'sub_request_approved_{req.id}')
        self.assertIn('approved and is now active', note.message)
        self.assertNotIn('GCash transaction history', note.message)

    def test_override_requires_a_reason(self):
        req = self.pending_without_receipt()

        for reason in ('', '   '):
            response = self.override(req.id, reason=reason)
            self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
            self.assertEqual(response.data['error_code'], 'OVERRIDE_REASON_REQUIRED')
        req.refresh_from_db()
        self.assertEqual((req.status, req.receipt_override), ('PENDING', False))
        self.assertFalse(self.is_pro())

    def test_normal_user_cannot_use_the_override(self):
        req = self.pending_without_receipt()

        for actor in (self.seller, self.other):
            self.assertEqual(self.override(req.id, actor=actor).status_code, status.HTTP_403_FORBIDDEN)
        self.assertIn(
            APIClient().post(f'/api/admin/subscriptions/{req.id}/approve-without-receipt/', {'reason': 'x'}).status_code,
            (401, 403),
        )
        self.client.force_login(self.seller)
        self.client.post(
            reverse('admin:subscriptions_subscriptionrequest_approve_no_receipt', args=[req.id]),
            {'override_reason': 'mine'},
        )
        req.refresh_from_db()
        self.assertEqual((req.status, req.receipt_override), ('PENDING', False))
        self.assertFalse(self.is_pro())

    def test_staff_need_the_override_permission(self):
        req = self.pending_without_receipt()
        reviewer = self.staff('reviewer@gcash.test', can_override=False)

        response = self.override(req.id, actor=reviewer)
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(response.data['error_code'], 'OVERRIDE_NOT_ALLOWED')
        self.client.force_login(reviewer)
        url = reverse('admin:subscriptions_subscriptionrequest_approve_no_receipt', args=[req.id])
        self.assertEqual(self.client.get(url).status_code, 403)
        self.assertEqual(SubscriptionRequest.objects.get(pk=req.id).status, 'PENDING')

        trusted = self.staff('trusted@gcash.test', can_override=True)
        self.assertEqual(self.override(req.id, actor=trusted).status_code, status.HTTP_200_OK)
        self.assertEqual(SubscriptionRequest.objects.get(pk=req.id).reviewed_by, trusted)

    def test_override_is_only_for_payments_without_a_receipt(self):
        request_id = self.submit('pro').data['request']['id']

        response = self.override(request_id)

        self.assertEqual(response.status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(response.data['error_code'], 'RECEIPT_PRESENT')
        self.assertFalse(SubscriptionRequest.objects.get(pk=request_id).receipt_override)

    def test_override_still_checks_reference_and_amount(self):
        wrong_amount = self.pending_without_receipt(amount='90.00')
        response = self.override(wrong_amount.id)
        self.assertEqual(response.data['error_code'], 'AMOUNT_MISMATCH')

        wrong_amount.status = 'REJECTED'
        wrong_amount.save()
        no_reference = self.pending_without_receipt(reference='')
        self.assertEqual(self.override(no_reference.id).data['error_code'], 'PAYMENT_INCOMPLETE')
        self.assertFalse(self.is_pro())

    def test_double_override_activates_benefits_once(self):
        req = self.pending_without_receipt()
        self.override(req.id)
        end = SellerSubscription.objects.get(user=self.seller).end_date

        self.assertEqual(self.override(req.id).status_code, status.HTTP_200_OK)
        approve_without_receipt(SubscriptionRequest.objects.get(pk=req.id), self.admin, 'again')

        self.assertEqual(SellerSubscription.objects.get(user=self.seller).end_date, end)
        self.assertEqual(SubscriptionRequest.objects.get(pk=req.id).receipt_override_reason,
                         'Payment verified directly through GCash transaction history.')
        self.assertEqual(
            Notification.objects.filter(recipient=self.seller, event_id=f'sub_request_approved_{req.id}').count(), 1,
        )

    def test_user_never_sees_the_override_reason(self):
        req = self.pending_without_receipt()
        self.override(req.id)

        row = self.client_for(self.seller).get(f'{HISTORY_URL}{req.id}/').data
        self.assertNotIn('receipt_override_reason', row)
        self.assertNotIn('GCash transaction history', str(row))
        self.assertNotIn('GCash transaction history', str(self.current()))
        self.assertFalse(row['has_receipt'])
        self.assertEqual(row['status'], 'APPROVED')

    def test_admin_page_approves_without_receipt_with_a_reason(self):
        req = self.pending_without_receipt()
        self.client.force_login(self.admin)

        changelist = self.client.get(reverse('admin:subscriptions_subscriptionrequest_changelist'))
        self.assertContains(changelist, 'Not provided')
        self.assertContains(changelist, 'Approve without receipt')
        self.assertContains(changelist, 'Override reason')
        url = reverse('admin:subscriptions_subscriptionrequest_approve_no_receipt', args=[req.id])
        page = self.client.get(url)
        self.assertContains(page, 'This payment has no receipt.')
        self.assertContains(page, 'name="override_reason"')
        self.assertContains(page, '123456789')

        self.client.post(url, {'override_reason': ''})
        self.assertEqual(SubscriptionRequest.objects.get(pk=req.id).status, 'PENDING')

        self.client.post(url, {'override_reason': 'Found ref 123456789 for PHP 99 in GCash history.'})
        req.refresh_from_db()
        self.assertEqual((req.status, req.payment_status, req.receipt_override), ('APPROVED', 'VERIFIED', True))
        self.assertEqual(req.receipt_override_reason, 'Found ref 123456789 for PHP 99 in GCash history.')
        self.assertTrue(self.is_pro())

        detail = self.client.get(reverse('admin:subscriptions_subscriptionrequest_change', args=[req.id]))
        self.assertContains(detail, 'Found ref 123456789 for PHP 99 in GCash history.')

    def test_admin_api_lists_the_override(self):
        req = self.pending_without_receipt()
        self.override(req.id)
        rows = self.client_for(self.admin).get('/api/admin/subscriptions/').data
        rows = rows['results'] if isinstance(rows, dict) else rows
        row = next(r for r in rows if r['id'] == req.id)
        self.assertTrue(row['receipt_override'])
        self.assertEqual(row['receipt_override_reason'], 'Payment verified directly through GCash transaction history.')
