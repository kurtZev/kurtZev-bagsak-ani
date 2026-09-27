"""
Firebase Authentication and Firebase Cloud Messaging share one Firebase
project and one Firebase Admin app. These tests check the two never get in
each other's way:

* Firebase Admin is initialized once, by whichever runs first -- a login's
  token verification or a push -- and the other reuses it.
* Users who log in through Firebase register, unregister and re-register
  their FCM device token exactly like password users, with their Django JWT.
* Every notification category still reaches their active devices.

Firebase is never contacted (Admin SDK calls are patched); runs on the
in-memory SQLite test DB.
"""
from decimal import Decimal
from unittest import mock

from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient, APITestCase

from accounts.firebase_auth import verify_firebase_id_token
from accounts.models import User
from accounts.tests_firebase_auth import claims
from chat.models import Conversation, Message
from notifications import fcm_service
from notifications.models import DeviceToken, Notification, NotificationPreference
from notifications.services import NotificationService
from orders.models import Order, OrderItem
from products.models import Product
from reviews.models import Review
from sellers.models import SellerProfile
from subscriptions.models import SellerSubscription

DEVICE = 'fcm-device-token-of-this-phone'
TOKEN_URL = '/api/notifications/device-token/'


@override_settings(FIREBASE_SERVICE_ACCOUNT_JSON='{"type": "service_account", "project_id": "bagsakani-app"}')
class SharedFirebaseAdminAppTests(TestCase):
    """One Firebase Admin app for both token verification and pushes."""

    def setUp(self):
        self.apps = {}
        fcm_service._firebase_app_initialized = False
        self.addCleanup(setattr, fcm_service, '_firebase_app_initialized', False)

        def initialize_app(cred, *args, **kwargs):
            if '[DEFAULT]' in self.apps:
                raise ValueError('The default Firebase app already exists.')
            self.apps['[DEFAULT]'] = mock.Mock(name='default-app')
            return self.apps['[DEFAULT]']

        patches = [
            mock.patch('firebase_admin._apps', self.apps),
            mock.patch('firebase_admin.credentials.Certificate', return_value=mock.Mock()),
            mock.patch('firebase_admin.initialize_app', side_effect=initialize_app),
            mock.patch('firebase_admin.auth.verify_id_token', return_value=claims()),
            mock.patch(
                'firebase_admin.messaging.send_each_for_multicast',
                return_value=mock.Mock(success_count=1, failure_count=0, responses=[mock.Mock(success=True)]),
            ),
        ]
        self.mocks = [p.start() for p in patches]
        for p in patches:
            self.addCleanup(p.stop)
        self.initialize_app = self.mocks[2]
        self.send = self.mocks[4]

    def push(self):
        return fcm_service.send_push_multicast([DEVICE], 'Order shipped', 'On the way', data={'order_id': 1})

    def test_login_first_then_push_share_one_app(self):
        verify_firebase_id_token('id-token')
        result = self.push()
        self.assertEqual(result['mode'], 'firebase')
        self.assertEqual(result['success_count'], 1)
        self.initialize_app.assert_called_once()
        self.send.assert_called_once()

    def test_push_first_then_login_share_one_app(self):
        self.push()
        self.assertEqual(verify_firebase_id_token('id-token'), claims())
        self.initialize_app.assert_called_once()

    def test_many_logins_and_pushes_never_initialize_twice(self):
        for _ in range(3):
            verify_firebase_id_token('id-token')
            self.push()
        self.initialize_app.assert_called_once()
        self.assertEqual(self.send.call_count, 3)


class FirebaseUserDeviceTokenTests(APITestCase):
    """The device-token lifecycle for a user who logs in through Firebase."""

    def setUp(self):
        # Registered through Firebase: linked, no Django password.
        self.user = User.objects.create_user(
            email='ana@example.com', name='Ana Reyes', firebase_uid='ana-uid',
        )
        push = mock.patch('notifications.services.send_push_multicast',
                          return_value={'mode': 'mock', 'success_count': 1, 'failure_count': 0, 'invalid_tokens': []})
        self.push = push.start()
        self.addCleanup(push.stop)

    def firebase_login(self, uid='ana-uid', email='ana@example.com'):
        client = APIClient()
        with mock.patch('accounts.firebase_auth.verify_firebase_id_token',
                        return_value=claims(uid=uid, email=email)):
            res = client.post('/api/auth/firebase/', {'id_token': 'tok'}, format='json')
        self.assertEqual(res.status_code, 200, res.data)
        client.credentials(HTTP_AUTHORIZATION=f"Bearer {res.data['access']}")
        return client

    def notify(self, user=None):
        return NotificationService.send_notification(
            recipient=user or self.user,
            title='Order update',
            message='Your order was confirmed.',
            notification_type=Notification.NotificationType.ORDER_CONFIRMED,
        )

    def test_login_registers_the_token_with_the_django_jwt(self):
        client = self.firebase_login()
        res = client.post(TOKEN_URL, {'token': DEVICE, 'platform': 'android'}, format='json')
        self.assertEqual(res.status_code, 201)
        self.assertTrue(DeviceToken.objects.get(user=self.user, token=DEVICE).is_active)

    def test_registering_needs_the_django_jwt_not_a_firebase_token(self):
        client = APIClient()
        client.credentials(HTTP_AUTHORIZATION='Bearer firebase-id-token-not-a-django-jwt')
        res = client.post(TOKEN_URL, {'token': DEVICE, 'platform': 'android'}, format='json')
        self.assertEqual(res.status_code, 401)
        self.assertFalse(DeviceToken.objects.exists())

    def test_logout_unregisters_and_relogin_registers_again(self):
        client = self.firebase_login()
        client.post(TOKEN_URL, {'token': DEVICE, 'platform': 'android'}, format='json')
        self.notify()
        self.assertEqual(self.push.call_args.kwargs['tokens'], [DEVICE])

        # Logout: unregistered while the Django JWT still works.
        res = client.delete(TOKEN_URL, {'token': DEVICE}, format='json')
        self.assertEqual(res.data['deactivated_count'], 1)
        self.push.reset_mock()
        notif = self.notify()
        self.push.assert_not_called()
        self.assertEqual(notif.push_status, Notification.PushStatus.SKIPPED)
        self.assertTrue(Notification.objects.filter(recipient=self.user).exists(), 'in-app list still filled')

        # Re-login on the same phone: the same row comes back to life.
        client = self.firebase_login()
        res = client.post(TOKEN_URL, {'token': DEVICE, 'platform': 'android'}, format='json')
        self.assertEqual(res.status_code, 200)
        self.assertEqual(DeviceToken.objects.filter(user=self.user).count(), 1)
        self.notify()
        self.assertEqual(self.push.call_args.kwargs['tokens'], [DEVICE])

    def test_switching_accounts_on_one_phone_never_leaks_pushes(self):
        # Ana's logout could not reach the server (offline), so her row stayed.
        self.firebase_login().post(TOKEN_URL, {'token': DEVICE, 'platform': 'android'}, format='json')
        juan = User.objects.create_user(email='juan@example.com', name='Juan', firebase_uid='juan-uid')
        self.firebase_login('juan-uid', 'juan@example.com').post(
            TOKEN_URL, {'token': DEVICE, 'platform': 'android'}, format='json')

        self.assertFalse(DeviceToken.objects.get(user=self.user, token=DEVICE).is_active)
        self.push.reset_mock()
        self.notify(self.user)
        self.push.assert_not_called()
        self.notify(juan)
        self.assertEqual(self.push.call_args.kwargs['tokens'], [DEVICE])

    def test_notification_preferences_still_apply(self):
        self.firebase_login().post(TOKEN_URL, {'token': DEVICE, 'platform': 'android'}, format='json')
        NotificationPreference.objects.update_or_create(
            user=self.user, defaults={'order_updates_enabled': False})
        self.assertIsNone(self.notify())
        self.push.assert_not_called()


class NotificationCategoriesForFirebaseUsersTests(TestCase):
    """Order, seller, message, review and subscription events all push to
    Firebase-registered users' active devices."""

    def setUp(self):
        self.buyer = User.objects.create_user(email='ana@example.com', name='Ana', firebase_uid='ana-uid')
        self.seller_user = User.objects.create_user(email='juan@example.com', name='Juan', firebase_uid='juan-uid')
        DeviceToken.objects.create(user=self.buyer, token='ana-phone')
        DeviceToken.objects.create(user=self.seller_user, token='juan-phone')

        self.shop = SellerProfile.objects.create(
            user=self.seller_user, shop_name='Juan Farm', status=SellerProfile.Status.APPROVED,
        )
        self.product = Product.objects.create(
            seller=self.shop, name='Eggs', price=Decimal('8.00'), quantity=Decimal('50.00'), unit='piece',
        )
        self.order = Order.objects.create(
            user=self.buyer, subtotal=Decimal('8.00'), shipping_fee=Decimal('0.00'), total_amount=Decimal('8.00'),
        )
        OrderItem.objects.create(
            order=self.order, product=self.product, seller=self.shop, product_name='Eggs',
            quantity=Decimal('1.00'), price=Decimal('8.00'), unit='piece',
        )

        push = mock.patch('notifications.services.send_push_multicast',
                          return_value={'mode': 'mock', 'success_count': 1, 'failure_count': 0, 'invalid_tokens': []})
        self.push = push.start()
        self.addCleanup(push.stop)

    def pushed(self):
        """(tokens, notification_type) of every push sent so far."""
        return [(c.kwargs['tokens'], c.kwargs['notification_type']) for c in self.push.call_args_list]

    def test_order_events(self):
        NotificationService.notify_order_placed(self.order)
        NotificationService.notify_order_status_updated(self.order, 'TO_RECEIVE')
        self.assertIn((['juan-phone'], Notification.NotificationType.NEW_ORDER), self.pushed())
        self.assertIn('ana-phone', [t for tokens, _ in self.pushed() for t in tokens])

    def test_chat_messages(self):
        conversation = Conversation.objects.create(buyer=self.buyer, farmer=self.seller_user)
        message = Message.objects.create(conversation=conversation, sender=self.buyer, content='Fresh?')
        NotificationService.notify_chat_message(message, self.seller_user)
        self.assertEqual(self.pushed(), [(['juan-phone'], Notification.NotificationType.NEW_CHAT_MESSAGE)])

    def test_seller_review_event(self):
        review = Review.objects.create(order=self.order, buyer=self.buyer, seller=self.shop, rating=5)
        NotificationService.notify_new_review(review)
        self.assertEqual(self.pushed(), [(['juan-phone'], Notification.NotificationType.NEW_REVIEW)])

    def test_subscription_events(self):
        subscription, _ = SellerSubscription.objects.get_or_create(user=self.seller_user)
        NotificationService.notify_subscription_renewal(subscription, days_left=3)
        NotificationService.notify_subscription_expired(subscription)
        types = [kind for tokens, kind in self.pushed() if tokens == ['juan-phone']]
        self.assertIn(Notification.NotificationType.SUBSCRIPTION_EXPIRED, types)
        self.assertEqual(len(types), 2)

    def test_system_notifications(self):
        NotificationService.send_notification(
            recipient=self.buyer, title='Welcome', message='Hello from BagsakAni.',
            notification_type=Notification.NotificationType.SYSTEM,
            event_id=f'welcome-{timezone.now().date()}',
        )
        self.assertEqual(self.pushed(), [(['ana-phone'], Notification.NotificationType.SYSTEM)])
