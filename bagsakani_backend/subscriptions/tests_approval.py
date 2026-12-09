"""
Admin approval gates every paid benefit.

    SUBMITTED -> PENDING -> ADMIN APPROVES -> ACTIVE -> EXPIRED
    SUBMITTED -> PENDING -> ADMIN REJECTS  -> REJECTED

Submitting (or paying for) a plan must never unlock anything. Only an
administrator's approval of a pending request, while the resulting plan is
ACTIVE and unexpired, grants Pro or Premium — and every paid API re-checks that
on the server.
"""

import shutil
import tempfile
from datetime import timedelta
from decimal import Decimal

from django.apps import apps
from django.contrib.auth import get_user_model
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import override_settings
from django.urls import reverse
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APIClient, APITestCase

from products.models import Category, Product
from products.tests_product_image import make_image_bytes
from sellers.models import SellerProfile
from subscriptions.models import SellerSubscription, SubscriptionRequest
from subscriptions.tests_gcash_payments import gcash_payment_form
from subscriptions.services import (
    active_pro_subscription_filter,
    has_active_subscription,
    user_has_active_premium_subscription,
    user_has_active_pro_subscription,
)

User = get_user_model()

SUBSCRIBE_URL = '/api/subscriptions/subscribe/'
CURRENT_URL = '/api/subscriptions/current/'
LAT, LON = '10.894000', '122.703400'


def image_file(name):
    return SimpleUploadedFile(name, make_image_bytes(), content_type='image/jpeg')


@override_settings(MEDIA_ROOT=tempfile.mkdtemp(prefix='bagsakani-test-media-subs-'))
@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class SubscriptionApprovalTestCase(APITestCase):

    @classmethod
    def tearDownClass(cls):
        from django.conf import settings
        shutil.rmtree(settings.MEDIA_ROOT, ignore_errors=True)
        super().tearDownClass()

    def setUp(self):
        self.admin = User.objects.create_superuser(
            email='admin@subs.test', password='TestPass123!', name='Admin'
        )
        self.seller_user = User.objects.create_user(
            email='seller@subs.test', password='TestPass123!', name='Seller',
            role=User.Role.SELLER,
        )
        self.seller = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name='Approval Farm',
            address='Barotac Nuevo, Iloilo',
            status=SellerProfile.Status.APPROVED,
            latitude=Decimal(LAT),
            longitude=Decimal(LON),
        )
        self.other_user = User.objects.create_user(
            email='other@subs.test', password='TestPass123!', name='Other'
        )
        self.category = Category.objects.create(name='Vegetables')

    # ── helpers ─────────────────────────────────────────────────────────

    def client_for(self, user):
        client = APIClient()
        # A fresh instance per request, as production rebuilds request.user.
        client.force_authenticate(user=User.objects.get(pk=user.pk))
        return client

    def submit(self, plan, user=None, **extra):
        # A real GCash payment (receipt, reference, the plan's own price).
        return self.client_for(user or self.seller_user).post(
            SUBSCRIBE_URL, gcash_payment_form(plan, **extra), format='multipart'
        )

    def approve(self, request_id, actor=None):
        return self.client_for(actor or self.admin).post(
            f'/api/admin/subscriptions/{request_id}/approve/'
        )

    def reject(self, request_id, reason='Payment not received.', actor=None):
        return self.client_for(actor or self.admin).post(
            f'/api/admin/subscriptions/{request_id}/reject/', {'reason': reason}, format='json'
        )

    def current(self, user=None):
        response = self.client_for(user or self.seller_user).get(CURRENT_URL)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        return response.data

    def fresh(self, user):
        return User.objects.get(pk=user.pk)

    def backdate_expiry(self, user):
        SellerSubscription.objects.filter(user=user).update(
            end_date=timezone.now() - timedelta(minutes=1)
        )

    # Paid benefits, exercised through the real APIs.

    def can_set_store_hours(self, user=None):
        # Store customization is Pro; the shop map pin itself is open to every plan.
        response = self.client_for(user or self.seller_user).patch(
            '/api/sellers/me/',
            {'opening_time': '06:00:00', 'closing_time': '18:00:00'},
            format='json',
        )
        self.assertIn(response.status_code, (status.HTTP_200_OK, status.HTTP_403_FORBIDDEN))
        return response.status_code == status.HTTP_200_OK

    def can_create_product_with_images(self, count):
        payload = {
            'name': f'Tomatoes x{count}', 'price': '55.00', 'quantity': '10.00', 'unit': 'kg',
            'category_id': self.category.id, 'municipality': 'Barotac Nuevo',
            'latitude': LAT, 'longitude': LON,
            'new_images': [image_file(f'{i}.jpg') for i in range(count)],
        }
        response = self.client_for(self.seller_user).post('/api/products/', payload, format='multipart')
        self.assertIn(response.status_code, (status.HTTP_201_CREATED, status.HTTP_400_BAD_REQUEST), response.data)
        return response.status_code == status.HTTP_201_CREATED

    def can_exceed_free_product_limit(self):
        # The 14-day trial has Pro's product limit, so end it: only an
        # approved paid plan may lift the Free limit here.
        from subscriptions.entitlements import get_subscription
        from subscriptions.models import TrialRedemption

        get_subscription(self.fresh(self.seller_user))
        past = timezone.now() - timedelta(days=20), timezone.now() - timedelta(days=6)
        SellerSubscription.objects.filter(user=self.seller_user).update(trial_started_at=past[0], trial_ends_at=past[1])
        TrialRedemption.objects.filter(user=self.seller_user).update(started_at=past[0], ends_at=past[1])
        existing = Product.objects.filter(seller=self.seller).count()
        for i in range(existing, 10):
            Product.objects.create(
                seller=self.seller, category=self.category, name=f'Stock {i}',
                price=Decimal('10.00'), quantity=Decimal('1'), unit='kg',
            )
        response = self.client_for(self.seller_user).post('/api/products/', {
            'name': 'Eleventh', 'price': '10.00', 'quantity': '1', 'unit': 'kg',
            'category_id': self.category.id,
        }, format='json')
        self.assertIn(response.status_code, (status.HTTP_201_CREATED, status.HTTP_403_FORBIDDEN), response.data)
        if response.status_code == status.HTTP_403_FORBIDDEN:
            self.assertEqual(response.data['error_code'], 'PRODUCT_LIMIT_REACHED')
            self.assertIn('max_products', response.data)
        return response.status_code == status.HTTP_201_CREATED

    def assert_no_paid_benefits(self, user=None):
        user = self.fresh(user or self.seller_user)
        self.assertFalse(user_has_active_pro_subscription(user))
        self.assertFalse(user_has_active_premium_subscription(user))
        self.assertFalse(self.client_for(user).get('/api/users/me/').data['is_pro'])
        if user.pk == self.seller_user.pk:
            self.assertFalse(self.can_set_store_hours())
            self.assertFalse(self.can_create_product_with_images(4))


@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class SubmissionIsNotAccessTests(SubscriptionApprovalTestCase):

    def test_new_user_is_free(self):
        state = self.current(self.other_user)
        self.assertEqual(state['status'], 'FREE')
        self.assertEqual(state['plan'], 'free')
        self.assertFalse(state['is_active'])
        self.assertIsNone(state['expires_at'])

    def test_submitting_pro_is_pending_with_no_benefits(self):
        response = self.submit('pro', payment_method='GCASH', payment_reference='1234567890123')

        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        self.assertEqual(response.data['status'], 'PENDING')
        self.assertFalse(response.data['is_active'])

        state = self.current()
        self.assertEqual(state['plan'], 'pro')
        self.assertEqual(state['status'], 'PENDING')
        self.assertFalse(state['is_active'])
        self.assertIsNone(state['expires_at'])
        self.assertEqual(state['active_plan'], 'free')
        self.assertEqual(state['subscription']['plan_id'], 'free')
        self.assertEqual(state['pending_request']['payment_reference'], '1234567890123')

        self.assert_no_paid_benefits()
        self.assertFalse(self.can_exceed_free_product_limit())

    def test_submitting_premium_is_pending_with_no_benefits(self):
        self.assertEqual(self.submit('premium').status_code, status.HTTP_201_CREATED)

        state = self.current()
        self.assertEqual((state['plan'], state['status'], state['is_active']), ('premium', 'PENDING', False))
        self.assert_no_paid_benefits()
        self.assertFalse(self.can_create_product_with_images(11))

    def test_client_supplied_status_is_ignored(self):
        response = self.submit('premium', status='ACTIVE', is_active=True, end_date='2099-01-01T00:00:00Z')

        self.assertEqual(response.data['status'], 'PENDING')
        self.assert_no_paid_benefits()

    def test_resubmitting_the_same_plan_does_not_duplicate(self):
        first = self.submit('pro', payment_reference='1111222233334')
        second = self.submit('pro', payment_reference='1111222233334')

        self.assertEqual(second.status_code, status.HTTP_200_OK)
        self.assertEqual(first.data['request']['id'], second.data['request']['id'])
        self.assertEqual(SubscriptionRequest.objects.filter(user=self.seller_user).count(), 1)

    def test_switching_plan_while_pending_needs_the_first_payment_withdrawn(self):
        # A paid request is never silently replaced: the user withdraws it first.
        first = self.submit('pro')
        refused = self.submit('premium')

        self.assertEqual(refused.status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(refused.data['error_code'], 'SUBSCRIPTION_PENDING_APPROVAL')
        self.assertEqual(SubscriptionRequest.objects.get(pk=first.data['request']['id']).status, 'PENDING')

        self.client_for(self.seller_user).post('/api/subscriptions/cancel/')
        self.assertEqual(self.submit('premium').status_code, status.HTTP_201_CREATED)
        self.assertEqual(
            SubscriptionRequest.objects.get(pk=first.data['request']['id']).status, 'CANCELLED'
        )
        self.assertEqual(self.current()['plan'], 'premium')

    def test_cancel_withdraws_a_pending_request(self):
        request_id = self.submit('pro').data['request']['id']

        self.client_for(self.seller_user).post('/api/subscriptions/cancel/')

        self.assertEqual(SubscriptionRequest.objects.get(pk=request_id).status, 'CANCELLED')
        self.assertEqual(self.approve(request_id).status_code, status.HTTP_409_CONFLICT)
        self.assert_no_paid_benefits()


@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class ApprovalTests(SubscriptionApprovalTestCase):

    def test_approving_pro_activates_pro_benefits(self):
        request_id = self.submit('pro').data['request']['id']

        response = self.approve(request_id)

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        req = SubscriptionRequest.objects.get(pk=request_id)
        self.assertEqual(req.status, 'APPROVED')
        self.assertEqual(req.reviewed_by, self.admin)
        self.assertIsNotNone(req.activated_at)

        state = self.current()
        self.assertEqual((state['plan'], state['status'], state['is_active']), ('pro', 'ACTIVE', True))
        self.assertTrue(state['is_pro'])
        self.assertFalse(state['is_premium'])
        self.assertIsNotNone(state['approved_at'])
        expires = SellerSubscription.objects.get(user=self.seller_user).end_date
        self.assertAlmostEqual(expires, timezone.now() + timedelta(days=30), delta=timedelta(minutes=1))
        self.assertEqual(req.expires_at, expires)

        self.assertTrue(self.can_set_store_hours())
        self.assertTrue(self.can_create_product_with_images(10))
        self.assertTrue(self.can_exceed_free_product_limit())
        # Premium-only limits stay locked for Pro.
        self.assertFalse(self.can_create_product_with_images(11))
        self.assertFalse(user_has_active_premium_subscription(self.fresh(self.seller_user)))

    def test_approving_premium_activates_premium_and_inherits_pro(self):
        request_id = self.submit('premium').data['request']['id']
        self.approve(request_id)

        state = self.current()
        self.assertEqual((state['plan'], state['status'], state['is_active']), ('premium', 'ACTIVE', True))
        self.assertTrue(state['is_pro'])
        self.assertTrue(state['is_premium'])

        user = self.fresh(self.seller_user)
        self.assertTrue(user_has_active_premium_subscription(user))
        self.assertTrue(user_has_active_pro_subscription(user))
        self.assertTrue(self.can_set_store_hours())
        self.assertTrue(self.can_create_product_with_images(20))

    def test_seller_is_on_nearby_map_before_and_after_plan_approval(self):
        request_id = self.submit('pro').data['request']['id']
        nearby = lambda: [  # noqa: E731
            row['store_name'] for row in self.client_for(self.other_user).get(
                '/api/sellers/nearby/', {'latitude': LAT, 'longitude': LON, 'radius': 'all'}
            ).data['results']
        ]
        # An approved, pinned seller is listed whatever their plan.
        self.assertIn('Approval Farm', nearby())

        self.approve(request_id)
        self.assertIn('Approval Farm', nearby())

    def test_active_pro_keeps_pro_while_premium_upgrade_is_pending(self):
        self.approve(self.submit('pro').data['request']['id'])
        upgrade_id = self.submit('premium').data['request']['id']

        state = self.current()
        self.assertEqual((state['plan'], state['status']), ('pro', 'ACTIVE'))
        self.assertEqual(state['pending_request']['plan'], 'premium')
        self.assertFalse(self.can_create_product_with_images(11))

        self.approve(upgrade_id)
        self.assertEqual(self.current()['plan'], 'premium')

    def test_renewal_requires_approval_and_extends_the_term(self):
        self.approve(self.submit('pro').data['request']['id'])
        first_end = SellerSubscription.objects.get(user=self.seller_user).end_date

        renewal_id = self.submit('pro').data['request']['id']
        self.assertEqual(SellerSubscription.objects.get(user=self.seller_user).end_date, first_end)

        self.approve(renewal_id)
        self.assertEqual(
            SellerSubscription.objects.get(user=self.seller_user).end_date,
            first_end + timedelta(days=30),
        )

    def test_approving_twice_is_idempotent(self):
        request_id = self.submit('pro').data['request']['id']
        self.approve(request_id)
        end = SellerSubscription.objects.get(user=self.seller_user).end_date

        self.assertEqual(self.approve(request_id).status_code, status.HTTP_200_OK)
        self.assertEqual(SellerSubscription.objects.get(user=self.seller_user).end_date, end)

    def test_state_survives_relogin(self):
        request_id = self.submit('pro').data['request']['id']
        self.assertEqual(self.current()['status'], 'PENDING')
        self.assertEqual(self.current()['status'], 'PENDING')  # new session, same answer

        self.approve(request_id)
        for _ in range(2):
            state = self.current()
            self.assertEqual((state['status'], state['is_active']), ('ACTIVE', True))
            self.assertTrue(self.client_for(self.seller_user).get('/api/users/me/').data['is_pro'])


@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class RejectionTests(SubscriptionApprovalTestCase):

    def _reject_plan(self, plan):
        request_id = self.submit(plan).data['request']['id']
        response = self.reject(request_id, reason='Payment reference not found.')
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        return request_id

    def test_rejecting_pro_grants_nothing(self):
        request_id = self._reject_plan('pro')

        req = SubscriptionRequest.objects.get(pk=request_id)
        self.assertEqual((req.status, req.reviewed_by), ('REJECTED', self.admin))

        state = self.current()
        self.assertEqual((state['plan'], state['status'], state['is_active']), ('pro', 'REJECTED', False))
        self.assertEqual(state['rejection_reason'], 'Payment reference not found.')
        self.assert_no_paid_benefits()

    def test_rejecting_premium_grants_nothing(self):
        self._reject_plan('premium')

        state = self.current()
        self.assertEqual((state['plan'], state['status'], state['is_active']), ('premium', 'REJECTED', False))
        self.assert_no_paid_benefits()
        self.assertFalse(self.can_create_product_with_images(11))

    def test_a_rejected_request_cannot_later_be_approved(self):
        request_id = self._reject_plan('pro')

        self.assertEqual(self.approve(request_id).status_code, status.HTTP_409_CONFLICT)
        self.assert_no_paid_benefits()

    def test_an_approved_request_cannot_be_rejected(self):
        request_id = self.submit('pro').data['request']['id']
        self.approve(request_id)

        self.assertEqual(self.reject(request_id).status_code, status.HTTP_409_CONFLICT)
        self.assertTrue(user_has_active_pro_subscription(self.fresh(self.seller_user)))

    def test_user_can_resubmit_after_rejection(self):
        self._reject_plan('pro')

        self.assertEqual(self.submit('pro').status_code, status.HTTP_201_CREATED)
        self.assertEqual(self.current()['status'], 'PENDING')


@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class ExpirationTests(SubscriptionApprovalTestCase):

    def _expire(self, plan):
        self.approve(self.submit(plan).data['request']['id'])
        self.assertTrue(has_active_subscription(self.fresh(self.seller_user)))
        self.backdate_expiry(self.seller_user)

    def test_expired_pro_loses_benefits(self):
        self._expire('pro')

        state = self.current()
        self.assertEqual((state['plan'], state['status'], state['is_active']), ('pro', 'EXPIRED', False))
        self.assert_no_paid_benefits()

    def test_expired_premium_loses_benefits(self):
        self._expire('premium')

        state = self.current()
        self.assertEqual((state['plan'], state['status'], state['is_active']), ('premium', 'EXPIRED', False))
        self.assert_no_paid_benefits()
        self.assertFalse(self.can_create_product_with_images(11))

    def test_active_status_past_expiry_is_not_active_before_any_sweep(self):
        self._expire('pro')
        sub = SellerSubscription.objects.get(user=self.seller_user)
        self.assertEqual(sub.status, 'ACTIVE')  # not rewritten yet

        self.assertFalse(sub.is_paid_plan_active)
        self.assertEqual(sub.max_images_per_product, 3)
        self.assertFalse(
            SellerProfile.objects.filter(pk=self.seller.pk).filter(active_pro_subscription_filter('user')).exists()
        )

    def test_paid_plan_without_an_end_date_is_not_active(self):
        SellerSubscription.objects.create(
            user=self.seller_user, plan_id='premium', plan_name='Premium', status='ACTIVE', end_date=None,
        )
        self.assert_no_paid_benefits()


@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class AuthorizationTests(SubscriptionApprovalTestCase):

    def test_normal_user_cannot_approve_or_reject(self):
        request_id = self.submit('pro').data['request']['id']

        for actor in (self.seller_user, self.other_user):
            for url in (
                f'/api/admin/subscriptions/{request_id}/approve/',
                f'/api/admin/subscriptions/{request_id}/reject/',
                f'/api/subscriptions/{request_id}/approve/',
                f'/api/subscriptions/{request_id}/reject/',
            ):
                response = self.client_for(actor).post(url)
                self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN, url)

        self.assertEqual(SubscriptionRequest.objects.get(pk=request_id).status, 'PENDING')
        self.assert_no_paid_benefits()

    def test_only_django_staff_can_approve(self):
        request_id = self.submit('premium').data['request']['id']
        # The app-level ADMIN role alone is not a Django administrator.
        role_admin = User.objects.create_user(
            email='roleadmin@subs.test', password='TestPass123!', name='Role Admin', role=User.Role.ADMIN,
        )
        self.assertFalse(role_admin.is_staff)

        self.assertEqual(self.approve(request_id, actor=role_admin).status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(SubscriptionRequest.objects.get(pk=request_id).status, 'PENDING')

        staff = User.objects.create_user(
            email='staff@subs.test', password='TestPass123!', name='Staff', is_staff=True,
        )
        self.assertEqual(self.approve(request_id, actor=staff).status_code, status.HTTP_200_OK)

    def test_approval_flags_in_user_payloads_are_ignored(self):
        response = self.submit(
            'premium', approved=True, status='APPROVED', tier='premium', is_active=True,
        )
        self.assertEqual(response.data['status'], 'PENDING')

        request_id = response.data['request']['id']
        client = self.client_for(self.seller_user)
        for url in ('/api/subscriptions/requests/', CURRENT_URL):
            client.post(url, {'id': request_id, 'approved': True, 'status': 'APPROVED'}, format='json')

        self.assertEqual(SubscriptionRequest.objects.get(pk=request_id).status, 'PENDING')
        self.assert_no_paid_benefits()

    def test_user_sees_only_their_own_requests(self):
        self.submit('pro')
        self.submit('premium', user=self.other_user)

        rows = self.client_for(self.seller_user).get('/api/subscriptions/requests/').data
        self.assertEqual([r['plan_id'] for r in rows], ['pro'])

    def test_normal_user_cannot_list_requests(self):
        self.submit('pro')
        for url in ('/api/admin/subscriptions/', '/api/admin/subscriptions/pending/',
                    '/api/subscriptions/admin/pending/'):
            self.assertEqual(
                self.client_for(self.seller_user).get(url).status_code, status.HTTP_403_FORBIDDEN, url
            )

    def test_anonymous_cannot_approve(self):
        request_id = self.submit('pro').data['request']['id']
        response = APIClient().post(f'/api/admin/subscriptions/{request_id}/approve/')
        self.assertIn(response.status_code, (status.HTTP_401_UNAUTHORIZED, status.HTTP_403_FORBIDDEN))

    def test_admin_can_list_pending_requests(self):
        self.submit('pro', payment_reference='9999999999999')
        self.submit('premium', user=self.other_user)

        response = self.client_for(self.admin).get('/api/admin/subscriptions/pending/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        rows = response.data['results'] if isinstance(response.data, dict) else response.data
        self.assertEqual(len(rows), 2)
        row = next(r for r in rows if r['user_email'] == 'seller@subs.test')
        for key in ('plan_id', 'status', 'submitted_at', 'payment_method', 'payment_reference', 'expires_at'):
            self.assertIn(key, row)
        self.assertEqual(row['payment_reference'], '9999999999999')

    def test_user_cannot_modify_their_own_subscription_status(self):
        self.submit('pro')
        client = self.client_for(self.seller_user)
        body = {'plan_id': 'premium', 'status': 'ACTIVE', 'end_date': '2099-01-01T00:00:00Z'}

        self.assertEqual(client.patch(CURRENT_URL, body, format='json').status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(client.put(CURRENT_URL, body, format='json').status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(client.delete(CURRENT_URL).status_code, status.HTTP_403_FORBIDDEN)

        # Read-only profile fields are ignored rather than trusted.
        client.patch('/api/users/me/', {
            'is_pro': True, 'subscription': {'plan': 'premium', 'status': 'ACTIVE', 'is_active': True},
        }, format='json')

        self.assertEqual(self.current()['status'], 'PENDING')
        self.assert_no_paid_benefits()

    def test_paid_apis_refuse_unapproved_users(self):
        self.submit('pro')
        client = self.client_for(self.seller_user)

        self.assertEqual(
            client.patch('/api/sellers/me/', {'banner_image': None}, format='json').status_code,
            status.HTTP_403_FORBIDDEN,
        )
        self.assertFalse(self.can_set_store_hours())
        for url in ('/api/subscriptions/use-promotion/', '/api/subscriptions/use-featured/'):
            response = client.post(url)
            self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN, url)
            self.assertEqual(response.data['error_code'], 'SUBSCRIPTION_PENDING_APPROVAL', url)


@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class DjangoAdminReviewTests(SubscriptionApprovalTestCase):

    def setUp(self):
        super().setUp()
        self.request_id = self.submit('pro', payment_reference='4242424242424').data['request']['id']
        self.client.force_login(self.admin)

    def test_changelist_shows_review_actions(self):
        response = self.client.get(reverse('admin:subscriptions_subscriptionrequest_changelist'))

        self.assertEqual(response.status_code, 200)
        self.assertContains(response, 'seller@subs.test')
        self.assertContains(response, '4242424242424')
        self.assertContains(response, 'Current subscription')
        self.assertContains(response, 'Approve selected')
        self.assertContains(response, 'Reject selected')
        self.assertContains(response, reverse('admin:subscriptions_subscriptionrequest_approve', args=[self.request_id]))

    def test_approve_asks_for_confirmation_first(self):
        url = reverse('admin:subscriptions_subscriptionrequest_approve', args=[self.request_id])

        response = self.client.get(url)
        self.assertContains(response, 'Yes, approve')
        self.assertEqual(SubscriptionRequest.objects.get(pk=self.request_id).status, 'PENDING')

        response = self.client.post(url)
        self.assertRedirects(response, reverse('admin:subscriptions_subscriptionrequest_changelist'))
        self.assertEqual(SubscriptionRequest.objects.get(pk=self.request_id).status, 'APPROVED')
        self.assertTrue(user_has_active_pro_subscription(self.fresh(self.seller_user)))

    def test_reject_records_the_reason(self):
        url = reverse('admin:subscriptions_subscriptionrequest_reject', args=[self.request_id])

        self.assertContains(self.client.get(url), 'rejection_reason')
        self.client.post(url, {'rejection_reason': 'Unverified payment'})

        req = SubscriptionRequest.objects.get(pk=self.request_id)
        self.assertEqual((req.status, req.rejection_reason, req.reviewed_by), ('REJECTED', 'Unverified payment', self.admin))
        self.assert_no_paid_benefits()

    def test_bulk_approve_action_confirms_then_applies(self):
        changelist = reverse('admin:subscriptions_subscriptionrequest_changelist')
        data = {'action': 'approve_selected_requests', '_selected_action': [self.request_id]}

        self.assertContains(self.client.post(changelist, data), 'Yes, approve')
        self.assertEqual(SubscriptionRequest.objects.get(pk=self.request_id).status, 'PENDING')

        self.client.post(changelist, {**data, 'confirm': 'yes'})
        self.assertEqual(SubscriptionRequest.objects.get(pk=self.request_id).status, 'APPROVED')

    def test_staff_without_change_permission_cannot_review(self):
        viewer = User.objects.create_user(
            email='viewer@subs.test', password='TestPass123!', name='Viewer', is_staff=True,
        )
        self.client.force_login(viewer)

        response = self.client.post(
            reverse('admin:subscriptions_subscriptionrequest_approve', args=[self.request_id])
        )

        self.assertEqual(response.status_code, 403)
        self.assertEqual(SubscriptionRequest.objects.get(pk=self.request_id).status, 'PENDING')

    def test_non_staff_cannot_reach_admin_review(self):
        self.client.force_login(self.seller_user)
        url = reverse('admin:subscriptions_subscriptionrequest_approve', args=[self.request_id])

        response = self.client.post(url)

        self.assertNotEqual(response.status_code, 200)
        self.assertEqual(SubscriptionRequest.objects.get(pk=self.request_id).status, 'PENDING')

    def test_entitlement_plan_is_read_only_in_admin(self):
        sub = SellerSubscription.objects.get(user=self.seller_user)
        url = reverse('admin:subscriptions_sellersubscription_change', args=[sub.pk])

        self.client.post(url, {'plan_id': 'premium', 'status': 'ACTIVE', 'promotions_used': 0,
                               'featured_products_used': 0, 'usage_period_start_0': '2026-01-01',
                               'usage_period_start_1': '00:00:00'})

        sub.refresh_from_db()
        self.assertEqual(sub.plan_id, 'free')


@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class LegacyDataMigrationTests(SubscriptionApprovalTestCase):

    def _migration(self):
        import importlib
        return importlib.import_module('subscriptions.migrations.0003_legacy_paid_subscriptions_to_pending')

    def test_self_activated_paid_plans_become_pending_requests(self):
        start = timezone.now() - timedelta(days=5)
        end = timezone.now() + timedelta(days=25)
        SellerSubscription.objects.create(
            user=self.seller_user, plan_id='premium', plan_name='Premium', price=Decimal('199.00'),
            status='ACTIVE', start_date=start, end_date=end,
        )

        self._migration().forwards(apps, None)

        sub = SellerSubscription.objects.get(user=self.seller_user)
        self.assertEqual((sub.plan_id, sub.end_date), ('free', None))
        req = SubscriptionRequest.objects.get(user=self.seller_user)
        self.assertEqual((req.plan_id, req.status, req.price), ('premium', 'PENDING', Decimal('199.00')))
        self.assertEqual(req.submitted_at, start)
        self.assert_no_paid_benefits()
        self.assertEqual(self.current()['status'], 'PENDING')

        # Reversible: the original plan and term come back.
        self._migration().backwards(apps, None)
        sub.refresh_from_db()
        self.assertEqual((sub.plan_id, sub.status, sub.end_date), ('premium', 'ACTIVE', end))
        self.assertFalse(SubscriptionRequest.objects.filter(user=self.seller_user).exists())

    def test_free_subscriptions_are_untouched(self):
        SellerSubscription.objects.create(user=self.other_user)

        self._migration().forwards(apps, None)

        self.assertFalse(SubscriptionRequest.objects.exists())
