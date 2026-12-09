"""
Rate limiting, exercised through the real endpoints.

The regular test run disables the throttle cache (see CACHES in settings) so
unrelated suites never trip a limit. Every class here switches it back on
with a real LocMemCache and pins the limiter's clock to the start of a window,
so counts never straddle a window boundary.
"""
from unittest import mock

from asgiref.sync import sync_to_async
from channels.testing import WebsocketCommunicator
from django.conf import settings
from django.core import mail
from django.core.cache import caches
from django.test import RequestFactory, SimpleTestCase, TestCase, override_settings
from rest_framework import status
from rest_framework.test import APIClient, APITestCase
from rest_framework_simplejwt.tokens import RefreshToken

from accounts.models import User
from accounts.verification_fixtures import direct_registration_proof
from chat.consumers import ChatConsumer
from chat.models import Conversation
from config import throttling
from products.models import Category
from sellers.models import SellerProfile

PASSWORD = 'StrongPassword123!'
GENERIC_429 = {'detail': 'Too many requests. Please try again later.'}

THROTTLE_ON = override_settings(
    CACHES={
        'default': {'BACKEND': 'django.core.cache.backends.locmem.LocMemCache', 'LOCATION': 'rl-default'},
        'throttle': {'BACKEND': 'django.core.cache.backends.locmem.LocMemCache', 'LOCATION': 'rl-throttle'},
    },
    # These tests make dozens of login attempts; a fast hasher keeps them quick.
    PASSWORD_HASHERS=['django.contrib.auth.hashers.MD5PasswordHasher'],
)

# Start of a UTC day, so it is also the start of every minute/15m/hour window.
WINDOW_START = 86400 * 20000 + 1


def with_rates(**overrides):
    """Lowers selected limits so a test does not need hundreds of requests."""
    rates = {**settings.REST_FRAMEWORK['DEFAULT_THROTTLE_RATES'], **overrides}
    return override_settings(REST_FRAMEWORK={**settings.REST_FRAMEWORK, 'DEFAULT_THROTTLE_RATES': rates})


class RateLimitTestMixin:
    def setUp(self):
        super().setUp()
        caches['throttle'].clear()
        self.clock = WINDOW_START
        patcher = mock.patch('config.throttling._now', side_effect=lambda: self.clock)
        patcher.start()
        self.addCleanup(patcher.stop)

    def advance(self, seconds):
        self.clock += seconds

    def assertRateLimited(self, response):
        self.assertEqual(response.status_code, status.HTTP_429_TOO_MANY_REQUESTS)
        self.assertEqual(response.json(), GENERIC_429)
        self.assertGreater(int(response['Retry-After']), 0)

    def authed(self, user):
        client = APIClient()
        client.credentials(HTTP_AUTHORIZATION=f'Bearer {RefreshToken.for_user(user).access_token}')
        return client


# ---------------------------------------------------------------------------
# Login
# ---------------------------------------------------------------------------

@THROTTLE_ON
class LoginRateLimitTests(RateLimitTestMixin, APITestCase):
    url = '/api/auth/login/'

    def setUp(self):
        super().setUp()
        self.user = User.objects.create_user(
            email='farmer@example.com', name='Farmer', password=PASSWORD, is_verified=True,
        )

    def login(self, email='farmer@example.com', password=PASSWORD, ip='203.0.113.10'):
        return self.client.post(self.url, {'email': email, 'password': password},
                                format='json', REMOTE_ADDR=ip)

    def test_successful_login(self):
        response = self.login()
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIn('access', response.data)
        self.assertIn('refresh', response.data)

    def test_failed_login_is_generic(self):
        wrong_password = self.login(password='WrongPassword999!')
        unknown_email = self.login(email='nobody@example.com')
        self.assertEqual(wrong_password.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(wrong_password.json(), unknown_email.json())

    def test_disabled_account_gets_same_message_as_wrong_password(self):
        self.user.is_active = False
        self.user.save()
        disabled = self.login()
        wrong = self.login(email='nobody@example.com')
        self.assertEqual(disabled.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(disabled.json(), wrong.json())

    def test_repeated_failed_logins_trigger_429(self):
        for _ in range(10):
            self.assertEqual(self.login(password='WrongPassword999!').status_code, 400)
        response = self.login(password='WrongPassword999!')
        self.assertRateLimited(response)
        # Roughly until the oldest attempts age out of the 15-minute window.
        self.assertGreater(int(response['Retry-After']), 15 * 60)
        self.assertLess(int(response['Retry-After']), 30 * 60)

    def test_lock_does_not_end_at_a_clock_boundary(self):
        # Ten failures in the last seconds of a window...
        self.advance(15 * 60 - 5)
        for _ in range(10):
            self.login(password='WrongPassword999!')
        # ...must not buy ten fresh guesses a few seconds later.
        self.advance(10)
        self.assertRateLimited(self.login(password='WrongPassword999!'))

    def test_blocked_retries_do_not_extend_the_lock(self):
        for _ in range(10):
            self.login(password='WrongPassword999!')
        first = int(self.login().get('Retry-After'))
        self.advance(60)
        for _ in range(20):
            self.login()
        self.assertEqual(int(self.login()['Retry-After']), first - 60)

    def test_locked_account_rejects_even_the_correct_password(self):
        # Otherwise the lock would still tell an attacker which guess was right.
        for _ in range(10):
            self.login(password='WrongPassword999!')
        self.assertRateLimited(self.login())

    def test_account_lock_applies_across_ips(self):
        for i in range(10):
            self.login(password='WrongPassword999!', ip=f'198.51.100.{i + 1}')
        self.assertRateLimited(self.login(ip='192.0.2.200'))

    def test_account_lock_matches_email_case_insensitively(self):
        for _ in range(10):
            self.login(email='FARMER@Example.com ', password='WrongPassword999!')
        self.assertRateLimited(self.login())

    def test_successful_login_after_cooldown(self):
        for _ in range(11):
            self.login(password='WrongPassword999!')
        locked = self.login()
        self.assertRateLimited(locked)

        # Honouring Retry-After is enough; the user is never locked permanently.
        self.advance(int(locked['Retry-After']))
        self.assertEqual(self.login().status_code, status.HTTP_200_OK)

    def test_success_clears_the_account_counter(self):
        for _ in range(9):
            self.login(password='WrongPassword999!')
        self.assertEqual(self.login().status_code, status.HTTP_200_OK)
        # A fresh allowance: the user is not locked by earlier typos.
        for _ in range(9):
            self.assertEqual(self.login(password='WrongPassword999!').status_code, 400)
        self.assertEqual(self.login().status_code, status.HTTP_200_OK)

    def test_other_accounts_are_not_locked_by_one_account(self):
        User.objects.create_user(email='buyer@example.com', name='Buyer', password=PASSWORD, is_verified=True)
        for _ in range(11):
            self.login(password='WrongPassword999!')
        self.assertEqual(self.login(email='buyer@example.com').status_code, status.HTTP_200_OK)

    def test_one_ip_spraying_many_accounts_is_limited(self):
        for i in range(30):
            self.login(email=f'target{i}@example.com', password='Summer2026')
        self.assertRateLimited(self.login(email='target99@example.com', password='Summer2026'))
        # A different client is unaffected.
        self.assertEqual(self.login(ip='203.0.113.99').status_code, status.HTTP_200_OK)


@THROTTLE_ON
class AdminLoginRateLimitTests(RateLimitTestMixin, TestCase):
    def test_admin_login_form_is_rate_limited(self):
        User.objects.create_superuser(email='admin@example.com', name='Admin', password=PASSWORD)
        for _ in range(10):
            response = self.client.post('/admin/login/', {'username': 'admin@example.com', 'password': 'nope'})
            self.assertEqual(response.status_code, 200)  # form redisplayed with an error
        response = self.client.post('/admin/login/', {'username': 'admin@example.com', 'password': PASSWORD})
        self.assertEqual(response.status_code, 429)
        self.assertEqual(response.json(), GENERIC_429)
        self.assertIn('Retry-After', response)


# ---------------------------------------------------------------------------
# Client IP handling
# ---------------------------------------------------------------------------

class ClientIPTests(SimpleTestCase):
    def ip(self, **meta):
        return throttling.get_client_ip(RequestFactory().get('/', **meta))

    @override_settings(TRUSTED_PROXY_COUNT=0, CLIENT_IP_HEADER='')
    def test_forwarded_header_ignored_without_trusted_proxies(self):
        self.assertEqual(self.ip(REMOTE_ADDR='10.0.0.5', HTTP_X_FORWARDED_FOR='1.2.3.4'), '10.0.0.5')

    @override_settings(TRUSTED_PROXY_COUNT=1, CLIENT_IP_HEADER='')
    def test_client_supplied_entries_are_ignored(self):
        # The proxy appends the real address; the spoofed entries sit to its left.
        self.assertEqual(
            self.ip(REMOTE_ADDR='10.0.0.1', HTTP_X_FORWARDED_FOR='6.6.6.6, 7.7.7.7, 203.0.113.9'),
            '203.0.113.9',
        )

    @override_settings(TRUSTED_PROXY_COUNT=1, CLIENT_IP_HEADER='HTTP_CF_CONNECTING_IP')
    def test_trusted_single_value_header_wins(self):
        self.assertEqual(
            self.ip(REMOTE_ADDR='10.0.0.1', HTTP_CF_CONNECTING_IP='198.51.100.7', HTTP_X_FORWARDED_FOR='6.6.6.6'),
            '198.51.100.7',
        )

    @override_settings(TRUSTED_PROXY_COUNT=1, CLIENT_IP_HEADER='')
    def test_garbage_falls_back_to_remote_addr(self):
        self.assertEqual(self.ip(REMOTE_ADDR='10.0.0.1', HTTP_X_FORWARDED_FOR='not-an-ip'), '10.0.0.1')

    @override_settings(TRUSTED_PROXY_COUNT=0, CLIENT_IP_HEADER='')
    def test_ipv6_is_grouped_by_64(self):
        self.assertEqual(self.ip(REMOTE_ADDR='2001:db8:1:2::abcd'), '2001:db8:1:2::/64')
        self.assertEqual(self.ip(REMOTE_ADDR='2001:db8:1:2:ffff::1'), '2001:db8:1:2::/64')

    def test_parse_rate(self):
        self.assertEqual(throttling.parse_rate('10/15m'), (10, 900))
        self.assertEqual(throttling.parse_rate('5/min'), (5, 60))
        self.assertEqual(throttling.parse_rate('3/h'), (3, 3600))


@THROTTLE_ON
@override_settings(TRUSTED_PROXY_COUNT=1, CLIENT_IP_HEADER='')
class SpoofedForwardedForTests(RateLimitTestMixin, APITestCase):
    def test_rotating_a_fake_forwarded_for_does_not_reset_the_limit(self):
        for i in range(30):
            self.client.post('/api/auth/login/', {'email': f'x{i}@example.com', 'password': 'guess'},
                             format='json', HTTP_X_FORWARDED_FOR=f'10.9.{i}.1, 203.0.113.50')
        response = self.client.post('/api/auth/login/', {'email': 'y@example.com', 'password': 'guess'},
                                    format='json', HTTP_X_FORWARDED_FOR='10.99.99.99, 203.0.113.50')
        self.assertRateLimited(response)


# ---------------------------------------------------------------------------
# Other authentication endpoints
# ---------------------------------------------------------------------------

@THROTTLE_ON
class AccountEndpointRateLimitTests(RateLimitTestMixin, APITestCase):
    def register(self, n, ip='203.0.113.20'):
        return self.client.post('/api/auth/register/', {
            'name': f'Farmer {n}', 'email': f'new{n}@example.com',
            'password': 'Harvest#2026season', 'password_confirm': 'Harvest#2026season',
            'role': 'BUYER', 'birth_date': '1990-05-17',
            'email_verification_token': direct_registration_proof(f'new{n}@example.com'),
        }, format='json', REMOTE_ADDR=ip)

    def test_registration_abuse(self):
        for n in range(10):
            self.assertEqual(self.register(n).status_code, status.HTTP_201_CREATED)
        self.assertRateLimited(self.register(10))
        self.assertEqual(User.objects.count(), 10)
        # Legitimate users elsewhere can still sign up.
        self.assertEqual(self.register(11, ip='203.0.113.21').status_code, status.HTTP_201_CREATED)

    def test_password_reset_cannot_mail_bomb_one_inbox(self):
        User.objects.create_user(email='victim@example.com', name='Victim', password=PASSWORD)
        for i in range(3):
            response = self.client.post('/api/auth/password/forgot/', {'email': 'victim@example.com'},
                                        format='json', REMOTE_ADDR=f'198.51.100.{i + 1}')
            self.assertEqual(response.status_code, status.HTTP_200_OK)
        response = self.client.post('/api/auth/password/forgot/', {'email': 'victim@example.com'},
                                    format='json', REMOTE_ADDR='198.51.100.50')
        self.assertRateLimited(response)
        self.assertEqual(len(mail.outbox), 3)

    def test_password_reset_limit_does_not_reveal_account_existence(self):
        for _ in range(3):
            self.client.post('/api/auth/password/forgot/', {'email': 'ghost@example.com'}, format='json')
        # Unknown emails are limited exactly like real ones.
        self.assertRateLimited(
            self.client.post('/api/auth/password/forgot/', {'email': 'ghost@example.com'}, format='json')
        )

    def test_password_reset_per_ip_limit(self):
        for i in range(10):
            self.client.post('/api/auth/password/forgot/', {'email': f'p{i}@example.com'}, format='json')
        self.assertRateLimited(
            self.client.post('/api/auth/password/forgot/', {'email': 'p99@example.com'}, format='json')
        )

    def test_reset_token_submission_is_limited(self):
        payload = {'token': 'guess', 'new_password': 'Harvest#2026season', 'new_password_confirm': 'Harvest#2026season'}
        for _ in range(20):
            self.assertEqual(self.client.post('/api/auth/password/reset/', payload, format='json').status_code, 400)
        self.assertRateLimited(self.client.post('/api/auth/password/reset/', payload, format='json'))

    def test_resend_verification_is_limited_per_email(self):
        User.objects.create_user(email='new@example.com', name='New', password=PASSWORD)
        for _ in range(5):
            response = self.client.post('/api/auth/resend-verification/', {'email': 'new@example.com'},
                                        format='json')
            self.assertEqual(response.status_code, status.HTTP_200_OK)
            self.advance(61)  # past the per-code resend cooldown
        self.assertRateLimited(
            self.client.post('/api/auth/resend-verification/', {'email': 'new@example.com'}, format='json')
        )
        self.assertEqual(len(mail.outbox), 5)

    def test_resend_cooldown_does_not_reveal_account_existence(self):
        User.objects.create_user(email='new@example.com', name='New', password=PASSWORD)
        answers = []
        for email in ('new@example.com', 'ghost@example.com'):
            first = self.client.post('/api/auth/resend-verification/', {'email': email}, format='json')
            again = self.client.post('/api/auth/resend-verification/', {'email': email}, format='json')
            answers.append((first.status_code, first.data, again.status_code, again.data))
        self.assertEqual(answers[0], answers[1])
        self.assertEqual(answers[0][2], status.HTTP_429_TOO_MANY_REQUESTS)
        self.assertEqual(answers[0][3]['error_code'], 'RESEND_COOLDOWN')

    def test_sign_up_codes_are_limited_per_email(self):
        for i in range(5):
            response = self.client.post('/api/auth/register/send-code/', {'email': 'fresh@example.com'},
                                        format='json', REMOTE_ADDR=f'198.51.100.{i + 1}')
            self.assertEqual(response.status_code, status.HTTP_200_OK)
            self.advance(61)
        self.assertRateLimited(
            self.client.post('/api/auth/register/send-code/', {'email': 'fresh@example.com'},
                             format='json', REMOTE_ADDR='198.51.100.50')
        )
        self.assertEqual(len(mail.outbox), 5)

    def test_change_password_brute_force_is_limited(self):
        user = User.objects.create_user(email='stolen@example.com', name='Stolen', password=PASSWORD)
        client = self.authed(user)
        payload = {'current_password': 'guess', 'new_password': 'Harvest#2026season',
                   'new_password_confirm': 'Harvest#2026season'}
        for _ in range(10):
            self.assertEqual(client.post('/api/auth/password/change/', payload, format='json').status_code, 400)
        self.assertRateLimited(client.post('/api/auth/password/change/', payload, format='json'))

    @with_rates(token_refresh='3/h')
    def test_token_refresh_is_limited(self):
        user = User.objects.create_user(email='refresh@example.com', name='Refresh', password=PASSWORD)
        refresh = str(RefreshToken.for_user(user))
        for _ in range(3):
            self.assertEqual(
                self.client.post('/api/auth/token/refresh/', {'refresh': refresh}, format='json').status_code, 200
            )
        self.assertRateLimited(self.client.post('/api/auth/token/refresh/', {'refresh': refresh}, format='json'))


# ---------------------------------------------------------------------------
# Marketplace, chat, payments
# ---------------------------------------------------------------------------

@THROTTLE_ON
@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class MarketplaceRateLimitTests(RateLimitTestMixin, APITestCase):
    def setUp(self):
        super().setUp()
        self.buyer = User.objects.create_user(email='buyer@example.com', name='Buyer', password=PASSWORD)
        self.other_buyer = User.objects.create_user(email='buyer2@example.com', name='Buyer Two', password=PASSWORD)
        self.seller_user = User.objects.create_user(
            email='seller@example.com', name='Seller', password=PASSWORD, role=User.Role.SELLER
        )
        self.seller = SellerProfile.objects.create(
            user=self.seller_user, shop_name='Farm', status=SellerProfile.Status.APPROVED
        )
        self.category = Category.objects.create(name='Vegetables')

    @with_rates(product_create='3/h')
    def test_product_creation_spam(self):
        client = self.authed(self.seller_user)
        for n in range(3):
            response = client.post('/api/products/', {
                'name': f'Tomato {n}', 'price': '50.00', 'quantity': '10', 'unit': 'kg',
                'category_id': self.category.id,
            }, format='json')
            self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        self.assertRateLimited(client.post('/api/products/', {
            'name': 'Tomato spam', 'price': '50.00', 'quantity': '10', 'unit': 'kg',
            'category_id': self.category.id,
        }, format='json'))
        # The same budget covers the /mine/ create route.
        self.assertRateLimited(client.post('/api/products/mine/', {'name': 'x'}, format='json'))

    @with_rates(product_create='2/h', browse='1000/m')
    def test_browsing_does_not_consume_the_write_budget(self):
        client = self.authed(self.seller_user)
        for _ in range(20):
            self.assertEqual(client.get('/api/products/').status_code, status.HTTP_200_OK)
        payload = {'name': 'Kangkong', 'price': '20.00', 'quantity': '5', 'unit': 'bundle',
                   'category_id': self.category.id}
        self.assertEqual(client.post('/api/products/', payload, format='json').status_code, 201)

    @with_rates(review_create='2/h')
    def test_review_spam(self):
        client = self.authed(self.buyer)
        for _ in range(2):
            # Rejected (no completed order), but every attempt still counts.
            self.assertEqual(client.post('/api/reviews/', {'rating': 5}, format='json').status_code, 400)
        self.assertRateLimited(client.post('/api/reviews/', {'rating': 5}, format='json'))

    def test_subscription_abuse(self):
        client = self.authed(self.seller_user)
        for _ in range(10):
            # Refused (no GCash receipt), but every attempt still counts.
            self.assertEqual(
                client.post('/api/subscriptions/subscribe/', {'plan_id': 'pro'}, format='json').status_code, 400
            )
        self.assertRateLimited(client.post('/api/subscriptions/subscribe/', {'plan_id': 'pro'}, format='json'))
        # Cancelling shares the plan-change budget.
        self.assertRateLimited(client.post('/api/subscriptions/cancel/', format='json'))

    @with_rates(order_create='2/h')
    def test_order_creation_spam(self):
        client = self.authed(self.buyer)
        for _ in range(2):
            client.post('/api/orders/', {}, format='json')
        self.assertRateLimited(client.post('/api/orders/', {}, format='json'))

    @with_rates(payment_method='2/h')
    def test_payment_method_abuse(self):
        client = self.authed(self.buyer)
        for _ in range(2):
            client.post('/api/payment-methods/', {}, format='json')
        self.assertRateLimited(client.post('/api/payment-methods/', {}, format='json'))

    @with_rates(bagsak_presyo='2/h')
    def test_bagsak_presyo_notification_trigger_is_limited(self):
        client = self.authed(self.seller_user)
        for _ in range(2):
            client.post('/api/products/999999/activate-bagsak-presyo/', {}, format='json')
        self.assertRateLimited(client.post('/api/products/999999/activate-bagsak-presyo/', {}, format='json'))

    @with_rates(write_default='3/m')
    def test_authenticated_limits_are_per_user(self):
        first, second = self.authed(self.buyer), self.authed(self.other_buyer)
        for _ in range(3):
            first.post('/api/addresses/', {}, format='json')
        blocked = first.post('/api/addresses/', {}, format='json')
        self.assertRateLimited(blocked)
        # Another account is unaffected.
        self.assertNotEqual(second.post('/api/addresses/', {}, format='json').status_code, 429)
        # And the first recovers after Retry-After.
        self.advance(int(blocked['Retry-After']))
        self.assertNotEqual(first.post('/api/addresses/', {}, format='json').status_code, 429)

    @with_rates(browse='3/m')
    def test_anonymous_listing_throttled_per_ip(self):
        for _ in range(3):
            self.assertEqual(self.client.get('/api/products/', REMOTE_ADDR='203.0.113.30').status_code, 200)
        self.assertRateLimited(self.client.get('/api/products/', REMOTE_ADDR='203.0.113.30'))
        self.assertEqual(self.client.get('/api/products/', REMOTE_ADDR='203.0.113.31').status_code, 200)

    @with_rates(browse='3/m')
    def test_cheap_reads_are_not_throttled(self):
        for _ in range(10):
            self.assertEqual(self.client.get('/api/categories/').status_code, 200)

    @with_rates(nearby_stores='2/m')
    def test_nearby_store_queries_are_limited(self):
        client = self.authed(self.buyer)
        for _ in range(2):
            self.assertEqual(client.get('/api/sellers/nearby/').status_code, 200)
        self.assertRateLimited(client.get('/api/sellers/nearby/'))


@THROTTLE_ON
@with_rates(chat_message='3/m')
class ChatRateLimitTests(RateLimitTestMixin, TestCase):
    def setUp(self):
        super().setUp()
        self.buyer = User.objects.create_user(email='buyer@example.com', name='Buyer', password=PASSWORD)
        self.farmer = User.objects.create_user(
            email='farmer@example.com', name='Farmer', password=PASSWORD, role=User.Role.SELLER
        )
        SellerProfile.objects.create(user=self.farmer, shop_name='Farm', status=SellerProfile.Status.APPROVED)
        self.conversation = Conversation.objects.create(buyer=self.buyer, farmer=self.farmer)
        self.url = f'/api/chat/conversations/{self.conversation.id}/messages/'

    def test_message_spam_over_rest(self):
        client = self.authed(self.buyer)
        for n in range(3):
            response = client.post(self.url, {'message_type': 'text', 'content': f'hi {n}'})
            self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertRateLimited(client.post(self.url, {'message_type': 'text', 'content': 'spam'}))
        self.assertEqual(self.conversation.messages.count(), 3)
        # The farmer can still reply.
        reply = self.authed(self.farmer).post(self.url, {'message_type': 'text', 'content': 'hello'})
        self.assertEqual(reply.status_code, status.HTTP_201_CREATED)

    async def test_websocket_shares_the_message_budget(self):
        client = await sync_to_async(self.authed)(self.buyer)
        for n in range(2):
            response = await sync_to_async(client.post)(self.url, {'message_type': 'text', 'content': f'rest {n}'})
            self.assertEqual(response.status_code, status.HTTP_201_CREATED)

        communicator = WebsocketCommunicator(ChatConsumer.as_asgi(), f'/ws/chat/{self.conversation.id}/')
        communicator.scope['user'] = self.buyer
        communicator.scope['url_route'] = {'kwargs': {'conversation_id': str(self.conversation.id)}}
        connected, _ = await communicator.connect()
        self.assertTrue(connected)
        await communicator.receive_json_from()  # connection confirmation

        await communicator.send_json_to({'type': 'message', 'content': 'third, allowed'})
        self.assertEqual((await communicator.receive_json_from())['type'], 'message')

        await communicator.send_json_to({'type': 'message', 'content': 'fourth, blocked'})
        blocked = await communicator.receive_json_from()
        self.assertEqual(blocked['type'], 'error')
        self.assertEqual(blocked['message'], GENERIC_429['detail'])
        self.assertGreater(blocked['retry_after'], 0)
        await communicator.disconnect()

        count = await sync_to_async(self.conversation.messages.count)()
        self.assertEqual(count, 3)
