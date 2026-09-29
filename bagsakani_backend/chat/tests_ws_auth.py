"""
Chat WebSocket authentication through the real ASGI stack
(config.asgi.application -> JWTAuthMiddleware -> ChatConsumer).

The socket accepts the Django SimpleJWT access token only -- the same token
whether the user logged in with a password or through the Firebase exchange.
Firebase is never contacted (the token verifier is patched).
"""
from datetime import timedelta
from unittest import mock

from asgiref.sync import sync_to_async
from channels.testing import WebsocketCommunicator
from rest_framework.test import APIClient, APITestCase
from rest_framework_simplejwt.tokens import AccessToken, RefreshToken

from accounts.models import User
from accounts.tests_firebase_auth import claims
from chat.models import Conversation, Message
from config.asgi import application

PASSWORD = 'StrongPassword123!'


class ChatWebSocketAuthTests(APITestCase):

    def setUp(self):
        self.buyer = User.objects.create_user(
            is_verified=True,
            email='buyer@example.com', name='Juan Buyer', password=PASSWORD,
        )
        # Registered through Firebase: linked, and no Django password.
        self.seller = User.objects.create_user(
            is_verified=True,
            email='seller@example.com', name='Maria Seller', firebase_uid='maria-uid',
        )
        self.stranger = User.objects.create_user(
            is_verified=True,
            email='stranger@example.com', name='Stranger', password=PASSWORD,
        )
        self.conversation = Conversation.objects.create(buyer=self.buyer, farmer=self.seller)

    # --- helpers ---------------------------------------------------------------

    def firebase_login(self, uid, email):
        with mock.patch(
            'accounts.firebase_auth.verify_firebase_id_token',
            return_value=claims(uid=uid, email=email),
        ):
            res = APIClient().post('/api/auth/firebase/', {'id_token': 'tok'}, format='json')
        self.assertEqual(res.status_code, 200, res.data)
        return res.data['access']

    def password_login(self, email):
        res = APIClient().post('/api/auth/login/', {'email': email, 'password': PASSWORD}, format='json')
        self.assertEqual(res.status_code, 200, res.data)
        return res.data['access']

    def socket(self, token=None, headers=None, conversation_id=None):
        path = f'/ws/chat/{conversation_id or self.conversation.id}/'
        if token is not None:
            path += f'?token={token}'
        return WebsocketCommunicator(application, path, headers=headers or [])

    async def open(self, token=None, headers=None, conversation_id=None):
        communicator = self.socket(token, headers, conversation_id)
        connected, detail = await communicator.connect()
        return communicator, connected, detail

    async def assert_refused(self, code, **kwargs):
        communicator, connected, detail = await self.open(**kwargs)
        self.assertFalse(connected)
        self.assertEqual(detail, code)
        await communicator.disconnect()

    # --- accepted ------------------------------------------------------------

    async def test_firebase_login_token_opens_the_chat(self):
        access = await sync_to_async(self.firebase_login)('maria-uid', 'seller@example.com')
        communicator, connected, _ = await self.open(token=access)
        self.assertTrue(connected)
        hello = await communicator.receive_json_from()
        self.assertEqual(hello['type'], 'connection')
        self.assertEqual(hello['user_id'], self.seller.id)
        await communicator.disconnect()

    async def test_password_login_token_still_opens_the_chat(self):
        access = await sync_to_async(self.password_login)('buyer@example.com')
        communicator, connected, _ = await self.open(token=access)
        self.assertTrue(connected)
        self.assertEqual((await communicator.receive_json_from())['user_id'], self.buyer.id)
        await communicator.disconnect()

    async def test_authorization_header_is_still_accepted(self):
        access = str(AccessToken.for_user(self.buyer))
        communicator, connected, _ = await self.open(headers=[(b'authorization', f'Bearer {access}'.encode())])
        self.assertTrue(connected)
        await communicator.disconnect()

    async def test_buyer_and_firebase_seller_exchange_messages(self):
        buyer_access = await sync_to_async(self.password_login)('buyer@example.com')
        seller_access = await sync_to_async(self.firebase_login)('maria-uid', 'seller@example.com')

        buyer, ok_buyer, _ = await self.open(token=buyer_access)
        seller, ok_seller, _ = await self.open(token=seller_access)
        self.assertTrue(ok_buyer and ok_seller)
        await buyer.receive_json_from()
        await seller.receive_json_from()

        await buyer.send_json_to({'type': 'message', 'message_type': 'text', 'content': 'Is the rice fresh?'})
        to_seller = await seller.receive_json_from()
        self.assertEqual(to_seller['type'], 'message')
        self.assertEqual(to_seller['message']['content'], 'Is the rice fresh?')
        self.assertEqual((await buyer.receive_json_from())['type'], 'message')

        await seller.send_json_to({'type': 'message', 'message_type': 'text', 'content': 'Harvested today.'})
        to_buyer = await buyer.receive_json_from()
        self.assertEqual(to_buyer['message']['content'], 'Harvested today.')

        senders = await sync_to_async(
            lambda: list(Message.objects.filter(conversation=self.conversation)
                         .order_by('id').values_list('sender_id', flat=True))
        )()
        self.assertEqual(senders, [self.buyer.id, self.seller.id])
        await buyer.disconnect()
        await seller.disconnect()

    async def test_reconnect_with_a_renewed_token_works(self):
        first = await sync_to_async(self.firebase_login)('maria-uid', 'seller@example.com')
        communicator, connected, _ = await self.open(token=first)
        self.assertTrue(connected)
        await communicator.disconnect()

        renewed = await sync_to_async(self.firebase_login)('maria-uid', 'seller@example.com')
        communicator, connected, _ = await self.open(token=renewed)
        self.assertTrue(connected)
        await communicator.disconnect()

    # --- refused -------------------------------------------------------------

    async def test_expired_access_token_is_refused_as_unauthenticated(self):
        token = AccessToken.for_user(self.buyer)
        token.set_exp(lifetime=-timedelta(minutes=1))
        await self.assert_refused(4401, token=str(token))

    async def test_missing_malformed_and_refresh_tokens_are_refused(self):
        await self.assert_refused(4401)
        await self.assert_refused(4401, token='not-a-jwt')
        await self.assert_refused(4401, token=str(RefreshToken.for_user(self.buyer)))

    async def test_a_firebase_id_token_itself_is_not_accepted(self):
        # The protocol is unchanged: only Django JWTs open the socket.
        firebase_like = 'eyJhbGciOiJSUzI1NiIsImtpZCI6ImZpcmViYXNlIn0.eyJ1aWQiOiJtYXJpYS11aWQifQ.sig'
        await self.assert_refused(4401, token=firebase_like)

    async def test_deactivated_user_is_refused(self):
        access = str(AccessToken.for_user(self.buyer))
        await sync_to_async(User.objects.filter(pk=self.buyer.pk).update)(is_active=False)
        await self.assert_refused(4401, token=access)

    async def test_non_participant_is_refused_as_forbidden(self):
        access = await sync_to_async(self.password_login)('stranger@example.com')
        await self.assert_refused(4403, token=access)
