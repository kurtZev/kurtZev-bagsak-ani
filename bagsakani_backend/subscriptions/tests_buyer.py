"""
Buyer subscriptions: admin-configured plans, GCash receipt, admin approval.

    SUBMIT (plan + receipt) -> PENDING -> ADMIN APPROVES -> ACTIVE -> EXPIRED
                                       -> ADMIN REJECTS  -> REJECTED

Nothing a client sends can activate a plan, and buyer rows never touch the
seller subscription held by the same account.
"""

import io
import shutil
import tempfile
from datetime import timedelta
from decimal import Decimal

from django.contrib.auth import get_user_model
from django.core.cache import caches
from django.core.files.uploadedfile import SimpleUploadedFile
from django.core.management import call_command
from django.test import override_settings
from django.urls import reverse
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APIClient, APITestCase

from notifications.models import Notification
from products.tests_product_image import make_image_bytes
from sellers.models import SellerProfile
from subscriptions.buyer_services import expire_lapsed_buyer_subscriptions
from subscriptions.models import (
    BuyerPlan,
    BuyerSubscription,
    BuyerSubscriptionRequest,
    SellerSubscription,
    SubscriptionPaymentAccount,
    SubscriptionRequest,
)
from subscriptions.services import approve_subscription_request, submit_subscription_request
from subscriptions.tests_gcash_payments import gcash_payment

User = get_user_model()

STATE_URL = '/api/subscriptions/buyer/'
PLANS_URL = '/api/subscriptions/buyer/plans/'
SUBSCRIBE_URL = '/api/subscriptions/buyer/subscribe/'
CANCEL_URL = '/api/subscriptions/buyer/cancel-request/'
REQUESTS_URL = '/api/subscriptions/buyer/requests/'
ACCOUNT_URL = '/api/subscriptions/payment-account/'
SELLER_CURRENT_URL = '/api/subscriptions/current/'


def receipt(name='receipt.jpg'):
    return SimpleUploadedFile(name, make_image_bytes(), content_type='image/jpeg')


@override_settings(MEDIA_ROOT=tempfile.mkdtemp(prefix='bagsakani-test-media-buyer-subs-'))
class BuyerSubscriptionTestCase(APITestCase):

    @classmethod
    def tearDownClass(cls):
        from django.conf import settings
        shutil.rmtree(settings.MEDIA_ROOT, ignore_errors=True)
        super().tearDownClass()

    def setUp(self):
        for cache in caches.all():
            try:
                cache.clear()
            except Exception:
                pass
        self.admin = User.objects.create_superuser(email='admin@buyer.test', password='TestPass123!', name='Admin')
        self.buyer = User.objects.create_user(email='buyer@buyer.test', password='TestPass123!', name='Buyer')
        self.other = User.objects.create_user(email='other@buyer.test', password='TestPass123!', name='Other')
        self.free = BuyerPlan.objects.get(code='buyer-free')  # seeded by migration 0007
        self.premium = BuyerPlan.objects.create(
            code='buyer-premium', name='Buyer Premium', price=Decimal('49.00'), duration_days=30,
            benefits='Everything in Free\nPremium buyer badge', badge='Premium Buyer', sort_order=1,
        )
        self.plus = BuyerPlan.objects.create(
            code='buyer-plus', name='Buyer Plus', price=Decimal('99.00'), duration_days=90, sort_order=2,
        )
        self.account = SubscriptionPaymentAccount.objects.create(
            account_name='BagSakAni Admin', account_number='09171234567',
        )

    # ── helpers ─────────────────────────────────────────────────────────

    def client_for(self, user):
        client = APIClient()
        client.force_authenticate(user=User.objects.get(pk=user.pk))
        return client

    def subscribe(self, plan_id, user=None, file=True, **extra):
        data = {'plan_id': plan_id, **extra}
        if file:
            data['receipt'] = receipt() if file is True else file
        return self.client_for(user or self.buyer).post(SUBSCRIBE_URL, data, format='multipart')

    def state(self, user=None):
        response = self.client_for(user or self.buyer).get(STATE_URL)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        return response.data

    def approve(self, req_id, actor=None):
        return self.client_for(actor or self.admin).post(f'/api/admin/subscriptions/buyer/{req_id}/approve/')

    def reject(self, req_id, reason='', actor=None):
        return self.client_for(actor or self.admin).post(
            f'/api/admin/subscriptions/buyer/{req_id}/reject/', {'reason': reason}, format='json',
        )

    def plan_action(self, data, plan):
        return next(p['action'] for p in data['plans'] if p['id'] == plan.id)

    # ── authentication ──────────────────────────────────────────────────

    def test_endpoints_require_authentication(self):
        client = APIClient()
        for url in (STATE_URL, PLANS_URL, REQUESTS_URL, ACCOUNT_URL):
            self.assertEqual(client.get(url).status_code, status.HTTP_401_UNAUTHORIZED, url)
        for url in (SUBSCRIBE_URL, CANCEL_URL):
            self.assertEqual(client.post(url).status_code, status.HTTP_401_UNAUTHORIZED, url)

    def test_buyers_cannot_use_admin_review_endpoints(self):
        req_id = self.subscribe(self.premium.id).data['request']['id']
        self.assertEqual(self.approve(req_id, actor=self.buyer).status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(self.reject(req_id, actor=self.buyer).status_code, status.HTTP_403_FORBIDDEN)
        response = self.client_for(self.buyer).get('/api/admin/subscriptions/buyer/')
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertFalse(BuyerSubscription.objects.filter(user=self.buyer).exists())

    # ── reading plans and state ─────────────────────────────────────────

    def test_new_buyer_is_on_free_with_configured_plans_and_account(self):
        data = self.state()
        self.assertEqual(data['status'], 'NONE')
        self.assertFalse(data['is_active'])
        self.assertEqual(data['current_plan']['code'], 'buyer-free')
        self.assertIsNone(data['expires_at'])
        self.assertEqual([p['code'] for p in data['plans']], ['buyer-free', 'buyer-premium', 'buyer-plus'])
        self.assertEqual(self.plan_action(data, self.free), 'CURRENT')
        self.assertEqual(self.plan_action(data, self.premium), 'SUBSCRIBE')
        premium = next(p for p in data['plans'] if p['id'] == self.premium.id)
        self.assertEqual(premium['price'], '49.00')
        self.assertEqual(premium['duration_days'], 30)
        self.assertEqual(premium['benefits'], ['Everything in Free', 'Premium buyer badge'])
        self.assertEqual(data['payment_account']['account_number'], '09171234567')

    def test_inactive_plans_are_not_offered(self):
        self.plus.is_active = False
        self.plus.save()
        codes = [p['code'] for p in self.client_for(self.buyer).get(PLANS_URL).data['plans']]
        self.assertNotIn('buyer-plus', codes)
        self.assertEqual(self.subscribe(self.plus.id).status_code, status.HTTP_400_BAD_REQUEST)

    def test_payment_account_comes_from_backend_and_can_be_switched_off(self):
        response = self.client_for(self.buyer).get(ACCOUNT_URL)
        self.assertEqual(response.data['payment_account']['account_name'], 'BagSakAni Admin')

        self.account.account_number = '09998887777'
        self.account.save()
        response = self.client_for(self.buyer).get(ACCOUNT_URL)
        self.assertEqual(response.data['payment_account']['account_number'], '09998887777')

        self.account.is_active = False
        self.account.save()
        self.assertIsNone(self.client_for(self.buyer).get(ACCOUNT_URL).data['payment_account'])
        response = self.subscribe(self.premium.id)
        self.assertEqual(response.status_code, status.HTTP_503_SERVICE_UNAVAILABLE)
        self.assertEqual(response.data['error_code'], 'PAYMENT_ACCOUNT_UNAVAILABLE')

    # ── submitting ──────────────────────────────────────────────────────

    def test_subscribing_creates_a_pending_request_and_grants_nothing(self):
        response = self.subscribe(self.premium.id, payment_reference=' 1234567890123 ')
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data['status'], 'PENDING')
        self.assertFalse(response.data['is_active'])
        self.assertEqual(response.data['request']['payment_reference'], '1234567890123')
        self.assertTrue(response.data['request']['has_receipt'])
        self.assertEqual(self.plan_action(response.data, self.premium), 'PENDING')
        self.assertEqual(self.plan_action(response.data, self.plus), 'UNAVAILABLE')

        req = BuyerSubscriptionRequest.objects.get(user=self.buyer)
        self.assertEqual(req.status, BuyerSubscriptionRequest.Status.PENDING)
        self.assertEqual(req.price, Decimal('49.00'))
        self.assertEqual(req.paid_to_account_number, '09171234567')
        self.assertTrue(req.receipt.name.startswith('subscription_receipts/buyer/'))
        self.assertFalse(BuyerSubscription.objects.filter(user=self.buyer).exists())

    def test_client_cannot_set_status_or_dates(self):
        response = self.subscribe(
            self.premium.id, status='APPROVED', is_active='true',
            expires_at='2099-01-01T00:00:00Z', price='0',
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        req = BuyerSubscriptionRequest.objects.get(user=self.buyer)
        self.assertEqual(req.status, BuyerSubscriptionRequest.Status.PENDING)
        self.assertEqual(req.price, Decimal('49.00'))
        self.assertIsNone(req.expires_at)
        self.assertFalse(self.state()['is_active'])

    def test_invalid_plan_ids_are_rejected(self):
        for plan_id in (999999, 'abc', ''):
            response = self.subscribe(plan_id)
            self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST, plan_id)
        response = self.subscribe(self.free.id)
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data['error_code'], 'FREE_PLAN_NOT_SUBSCRIBABLE')
        self.assertFalse(BuyerSubscriptionRequest.objects.exists())

    def test_receipt_is_required_and_must_be_an_image(self):
        self.assertEqual(self.subscribe(self.premium.id, file=False).status_code, status.HTTP_400_BAD_REQUEST)
        fake = SimpleUploadedFile('receipt.jpg', b'not an image', content_type='image/jpeg')
        self.assertEqual(self.subscribe(self.premium.id, file=fake).status_code, status.HTTP_400_BAD_REQUEST)
        pdf = SimpleUploadedFile('receipt.pdf', b'%PDF-1.4', content_type='application/pdf')
        self.assertEqual(self.subscribe(self.premium.id, file=pdf).status_code, status.HTTP_400_BAD_REQUEST)
        self.assertFalse(BuyerSubscriptionRequest.objects.exists())

    def test_duplicate_pending_request_is_refused(self):
        self.assertEqual(self.subscribe(self.premium.id).status_code, status.HTTP_201_CREATED)
        for plan in (self.premium, self.plus):
            response = self.subscribe(plan.id)
            self.assertEqual(response.status_code, status.HTTP_409_CONFLICT)
            self.assertEqual(response.data['error_code'], 'SUBSCRIPTION_PENDING_APPROVAL')
        self.assertEqual(BuyerSubscriptionRequest.objects.filter(user=self.buyer).count(), 1)

    def test_buyer_can_withdraw_a_pending_request(self):
        self.subscribe(self.premium.id)
        response = self.client_for(self.buyer).post(CANCEL_URL)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['status'], 'CANCELLED')
        self.assertEqual(self.client_for(self.buyer).post(CANCEL_URL).status_code, status.HTTP_404_NOT_FOUND)
        # A new request is allowed after withdrawing.
        self.assertEqual(self.subscribe(self.premium.id).status_code, status.HTTP_201_CREATED)

    def test_request_history_is_private_to_its_owner(self):
        self.subscribe(self.premium.id)
        self.assertEqual(len(self.client_for(self.buyer).get(REQUESTS_URL).data), 1)
        self.assertEqual(self.client_for(self.other).get(REQUESTS_URL).data, [])
        self.assertEqual(self.state(self.other)['status'], 'NONE')
        # The receipt URL is never exposed to buyers.
        self.assertNotIn('receipt_url', self.client_for(self.buyer).get(REQUESTS_URL).data[0])

    # ── admin review ────────────────────────────────────────────────────

    def test_approval_activates_with_server_computed_expiry(self):
        req_id = self.subscribe(self.premium.id).data['request']['id']
        before = timezone.now()
        response = self.approve(req_id)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIsNotNone(response.data['request']['receipt_url'])

        sub = BuyerSubscription.objects.get(user=self.buyer)
        self.assertEqual(sub.plan, self.premium)
        self.assertEqual(sub.status, BuyerSubscription.Status.ACTIVE)
        self.assertGreaterEqual(sub.end_date, before + timedelta(days=30))
        self.assertLessEqual(sub.end_date, timezone.now() + timedelta(days=30))

        data = self.state()
        self.assertEqual(data['status'], 'ACTIVE')
        self.assertTrue(data['is_active'])
        self.assertEqual(data['current_plan']['code'], 'buyer-premium')
        self.assertEqual(data['badge'], 'Premium Buyer')
        self.assertIsNotNone(data['expires_at'])
        self.assertEqual(self.plan_action(data, self.premium), 'CURRENT')
        self.assertEqual(self.plan_action(data, self.free), 'UNAVAILABLE')
        self.assertEqual(self.plan_action(data, self.plus), 'UPGRADE')
        self.assertTrue(Notification.objects.filter(recipient=self.buyer, title__icontains='Approved').exists())

        # Approving again is a no-op; rejecting an approved request is refused.
        self.assertEqual(self.approve(req_id).status_code, status.HTTP_200_OK)
        self.assertEqual(self.reject(req_id).status_code, status.HTTP_409_CONFLICT)

    def test_active_plan_cannot_be_subscribed_again_or_downgraded(self):
        self.approve(self.subscribe(self.plus.id).data['request']['id'])
        response = self.subscribe(self.plus.id)
        self.assertEqual(response.status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(response.data['error_code'], 'ALREADY_SUBSCRIBED')
        response = self.subscribe(self.premium.id)
        self.assertEqual(response.status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(response.data['error_code'], 'DOWNGRADE_NOT_ALLOWED')

    def test_upgrade_keeps_current_plan_until_approved(self):
        self.approve(self.subscribe(self.premium.id).data['request']['id'])
        req_id = self.subscribe(self.plus.id).data['request']['id']
        data = self.state()
        self.assertEqual(data['status'], 'ACTIVE')
        self.assertEqual(data['current_plan']['code'], 'buyer-premium')
        self.assertEqual(data['pending_request']['plan_id'], self.plus.id)

        self.approve(req_id)
        sub = BuyerSubscription.objects.get(user=self.buyer)
        self.assertEqual(sub.plan, self.plus)
        self.assertGreater(sub.end_date, timezone.now() + timedelta(days=89))
        self.assertEqual(BuyerSubscription.objects.filter(user=self.buyer).count(), 1)

    def test_rejection_shows_reason_and_allows_a_new_request(self):
        req_id = self.subscribe(self.premium.id).data['request']['id']
        self.assertEqual(self.reject(req_id, reason='Receipt unreadable').status_code, status.HTTP_200_OK)
        data = self.state()
        self.assertEqual(data['status'], 'REJECTED')
        self.assertEqual(data['rejection_reason'], 'Receipt unreadable')
        self.assertFalse(data['is_active'])
        self.assertFalse(BuyerSubscription.objects.filter(user=self.buyer).exists())
        self.assertEqual(self.approve(req_id).status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(self.subscribe(self.premium.id).status_code, status.HTTP_201_CREATED)

    def test_unknown_request_id_is_404(self):
        self.assertEqual(self.approve(424242).status_code, status.HTTP_404_NOT_FOUND)

    def test_price_change_after_submission_does_not_alter_the_request(self):
        req_id = self.subscribe(self.premium.id).data['request']['id']
        self.premium.price = Decimal('149.00')
        self.premium.duration_days = 7
        self.premium.save()
        self.approve(req_id)
        sub = BuyerSubscription.objects.get(user=self.buyer)
        self.assertEqual(sub.price, Decimal('49.00'))
        self.assertGreater(sub.end_date, timezone.now() + timedelta(days=29))

    # ── expiry ──────────────────────────────────────────────────────────

    def test_lapsed_plan_reads_as_expired(self):
        self.approve(self.subscribe(self.premium.id).data['request']['id'])
        BuyerSubscription.objects.filter(user=self.buyer).update(end_date=timezone.now() - timedelta(minutes=1))

        data = self.state()
        self.assertEqual(data['status'], 'EXPIRED')
        self.assertFalse(data['is_active'])
        self.assertIsNone(data['badge'])
        self.assertEqual(data['current_plan']['code'], 'buyer-free')
        self.assertEqual(self.plan_action(data, self.premium), 'SUBSCRIBE')
        self.assertEqual(BuyerSubscription.objects.get(user=self.buyer).status, BuyerSubscription.Status.EXPIRED)
        # Renewing after expiry is a normal new request.
        self.assertEqual(self.subscribe(self.premium.id).status_code, status.HTTP_201_CREATED)

    def test_periodic_sweep_persists_expiry(self):
        self.approve(self.subscribe(self.premium.id).data['request']['id'])
        BuyerSubscription.objects.filter(user=self.buyer).update(end_date=timezone.now() - timedelta(days=1))
        self.assertEqual(expire_lapsed_buyer_subscriptions(), 1)
        self.assertEqual(BuyerSubscription.objects.get(user=self.buyer).status, BuyerSubscription.Status.EXPIRED)

    def test_renewing_the_same_plan_adds_to_the_remaining_term(self):
        self.approve(self.subscribe(self.premium.id).data['request']['id'])
        first_end = BuyerSubscription.objects.get(user=self.buyer).end_date
        # The API refuses a second request for the active plan; a renewal
        # approved by the admin still extends rather than resets the term.
        req = BuyerSubscriptionRequest.objects.create(
            user=self.buyer, plan=self.premium, plan_name=self.premium.name,
            price=self.premium.price, duration_days=30, receipt=receipt(),
        )
        self.approve(req.id)
        self.assertEqual(BuyerSubscription.objects.get(user=self.buyer).end_date, first_end + timedelta(days=30))

    def test_admin_cancelled_subscription_reads_as_cancelled(self):
        self.approve(self.subscribe(self.premium.id).data['request']['id'])
        BuyerSubscription.objects.filter(user=self.buyer).update(status=BuyerSubscription.Status.CANCELLED)
        data = self.state()
        self.assertEqual(data['status'], 'CANCELLED')
        self.assertFalse(data['is_active'])

    # ── buyer / seller separation ───────────────────────────────────────

    def _make_pro_seller(self, user):
        SellerProfile.objects.create(
            user=user, shop_name='Mode Switch Farm', address='Iloilo',
            status=SellerProfile.Status.APPROVED,
        )
        seller_req, _ = submit_subscription_request(user, 'pro', **gcash_payment('pro'))
        approve_subscription_request(seller_req, self.admin)
        return SellerSubscription.objects.get(user=user)

    def test_buyer_and_seller_subscriptions_stay_separate_on_one_account(self):
        seller_sub = self._make_pro_seller(self.buyer)
        seller_end = seller_sub.end_date
        users_before = User.objects.count()

        # Buyer mode: request and get approved.
        self.approve(self.subscribe(self.premium.id).data['request']['id'])

        # Seller side untouched.
        seller_sub.refresh_from_db()
        self.assertEqual(seller_sub.plan_id, 'pro')
        self.assertEqual(seller_sub.end_date, seller_end)
        seller_state = self.client_for(self.buyer).get(SELLER_CURRENT_URL).data
        self.assertEqual(seller_state['status'], 'ACTIVE')
        self.assertEqual(seller_state['active_plan'], 'pro')

        # Buyer side reflects only the buyer plan.
        self.assertEqual(self.state()['current_plan']['code'], 'buyer-premium')
        self.assertEqual(User.objects.count(), users_before)

    def test_seller_and_buyer_requests_can_be_pending_together(self):
        SellerProfile.objects.create(
            user=self.buyer, shop_name='Pending Farm', address='Iloilo', status=SellerProfile.Status.APPROVED,
        )
        submit_subscription_request(self.buyer, 'premium', **gcash_payment('premium'))
        self.assertEqual(self.subscribe(self.premium.id).status_code, status.HTTP_201_CREATED)
        self.assertEqual(SubscriptionRequest.objects.filter(user=self.buyer, status='PENDING').count(), 1)
        self.assertEqual(BuyerSubscriptionRequest.objects.filter(user=self.buyer, status='PENDING').count(), 1)

        # Rejecting the buyer request leaves the seller request pending.
        self.reject(BuyerSubscriptionRequest.objects.get(user=self.buyer).id)
        self.assertEqual(SubscriptionRequest.objects.get(user=self.buyer).status, 'PENDING')

    def test_seller_expiry_does_not_affect_buyer_plan(self):
        self._make_pro_seller(self.buyer)
        self.approve(self.subscribe(self.premium.id).data['request']['id'])
        SellerSubscription.objects.filter(user=self.buyer).update(end_date=timezone.now() - timedelta(days=1))
        call_command('run_subscription_jobs', stdout=io.StringIO())
        self.assertTrue(self.state()['is_active'])

    # ── Django admin ────────────────────────────────────────────────────

    def test_django_admin_review_pages_work_for_buyer_requests(self):
        req_id = self.subscribe(self.premium.id).data['request']['id']
        self.client.force_login(self.admin)

        changelist = self.client.get(reverse('admin:subscriptions_buyersubscriptionrequest_changelist'))
        self.assertEqual(changelist.status_code, 200)
        page = self.client.get(reverse('admin:subscriptions_buyersubscriptionrequest_approve', args=[req_id]))
        self.assertContains(page, 'Buyer Premium')
        self.assertContains(page, 'View receipt')

        self.client.post(reverse('admin:subscriptions_buyersubscriptionrequest_approve', args=[req_id]))
        self.assertTrue(BuyerSubscription.objects.get(user=self.buyer).is_active)

        # The seller review page names are unchanged.
        self.assertTrue(reverse('admin:subscriptions_subscriptionrequest_approve', args=[1]))

    def test_payment_account_admin_edit_and_validation(self):
        self.client.force_login(self.admin)
        url = reverse('admin:subscriptions_subscriptionpaymentaccount_change', args=[1])
        response = self.client.post(url, {
            'provider': 'GCash', 'account_name': 'New Name', 'account_number': '0917 555 1234',
            'instructions': '', 'is_active': 'on',
        })
        self.assertEqual(response.status_code, 302)
        account = SubscriptionPaymentAccount.objects.get()
        self.assertEqual(account.account_number, '09175551234')
        self.assertEqual(account.updated_by, self.admin)

        response = self.client.post(url, {
            'provider': 'GCash', 'account_name': 'New Name', 'account_number': '12345', 'is_active': 'on',
        })
        self.assertEqual(response.status_code, 200)  # form re-rendered with the error
        self.assertEqual(SubscriptionPaymentAccount.objects.get().account_number, '09175551234')
