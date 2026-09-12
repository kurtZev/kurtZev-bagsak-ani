import io
import shutil
import tempfile
from PIL import Image
from django.conf import settings
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase, override_settings
from django.contrib.auth import get_user_model
from rest_framework.test import APIClient
from rest_framework import status
from rest_framework_simplejwt.tokens import RefreshToken

from sellers.models import SellerProfile
from products.models import Category, Product
from .models import Conversation, Message

User = get_user_model()


def create_test_image(format='JPEG', size=(100, 100)):
    file = io.BytesIO()
    img = Image.new('RGB', size, color='green')
    img.save(file, format=format)
    file.seek(0)
    ext = 'jpg' if format == 'JPEG' else format.lower()
    return SimpleUploadedFile(f"test_image.{ext}", file.read(), content_type=f"image/{format.lower()}")


class ChatFixtureMixin:
    """Shared users, seller profile and product for the chat test cases."""

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(settings.MEDIA_ROOT, ignore_errors=True)
        super().tearDownClass()

    def setUp(self):
        # 1. Create Buyer
        self.buyer = User.objects.create_user(
            email='buyer@test.com',
            name='Juan Buyer',
            password='TestPassword123!',
            role=User.Role.BUYER
        )

        # 2. Create Farmer User & SellerProfile
        self.farmer_user = User.objects.create_user(
            email='farmer@test.com',
            name='Mang Mario',
            password='TestPassword123!',
            role=User.Role.SELLER
        )
        self.seller_profile = SellerProfile.objects.create(
            user=self.farmer_user,
            shop_name="Mario's Farm",
            owner_name="Mang Mario",
            seller_type=SellerProfile.SellerType.FARMER,
            status=SellerProfile.Status.APPROVED
        )

        # 3. Create Another User (Third Party)
        self.other_user = User.objects.create_user(
            email='other@test.com',
            name='Pedro Intruder',
            password='TestPassword123!',
            role=User.Role.BUYER
        )

        # 4. Create Product
        self.category = Category.objects.create(name='Vegetables')
        self.product = Product.objects.create(
            seller=self.seller_profile,
            category=self.category,
            name='Fresh Tomatoes',
            price=80.00,
            quantity=100,
            unit='kg'
        )

        # Clients
        self.buyer_client = APIClient()
        self.farmer_client = APIClient()
        self.other_client = APIClient()

        # Auth Tokens
        self.buyer_token = str(RefreshToken.for_user(self.buyer).access_token)
        self.farmer_token = str(RefreshToken.for_user(self.farmer_user).access_token)
        self.other_token = str(RefreshToken.for_user(self.other_user).access_token)

        self.buyer_client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.buyer_token}')
        self.farmer_client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.farmer_token}')
        self.other_client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.other_token}')


@override_settings(MEDIA_ROOT=tempfile.mkdtemp(prefix='bagsakani-test-media-chat-'))
class ChatTests(ChatFixtureMixin, TestCase):
    def test_create_conversation_via_seller_id(self):
        """Buyer starts conversation using seller_id."""
        response = self.buyer_client.post('/api/chat/conversations/', {
            'seller_id': self.seller_profile.id,
            'product_id': self.product.id,
        })
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        data = response.json()
        self.assertIn('id', data)
        self.assertEqual(data['buyer']['id'], self.buyer.id)
        self.assertEqual(data['farmer']['id'], self.farmer_user.id)
        self.assertEqual(data['product']['id'], self.product.id)

    def test_start_conversation_with_self_rejected(self):
        """User cannot start a conversation with themselves."""
        response = self.buyer_client.post('/api/chat/conversations/', {
            'farmer_id': self.buyer.id,
        })
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_conversation_authorization(self):
        """Third party user cannot access or view another user's conversation."""
        conv = Conversation.objects.create(
            buyer=self.buyer,
            farmer=self.farmer_user,
            product=self.product
        )

        # Other user tries to GET conversation
        response = self.other_client.get(f'/api/chat/conversations/{conv.id}/')
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

        # Other user tries to GET messages
        response = self.other_client.get(f'/api/chat/conversations/{conv.id}/messages/')
        self.assertEqual(len(response.json().get('results', [])), 0)

        # Other user tries to POST message
        response = self.other_client.post(f'/api/chat/conversations/{conv.id}/messages/', {
            'message_type': 'text',
            'content': 'I am spying',
        })
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

    def test_send_text_message_and_persistence(self):
        """Buyer sends text message and it is saved in DB with correct ordering."""
        conv = Conversation.objects.create(
            buyer=self.buyer,
            farmer=self.farmer_user
        )

        response = self.buyer_client.post(f'/api/chat/conversations/{conv.id}/messages/', {
            'message_type': 'text',
            'content': 'Hello Mang Mario, are the tomatoes fresh?',
        })
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        msg_data = response.json()
        self.assertEqual(msg_data['content'], 'Hello Mang Mario, are the tomatoes fresh?')
        self.assertEqual(msg_data['sender_id'], self.buyer.id)
        self.assertFalse(msg_data['is_read'])

        # Check DB
        self.assertEqual(conv.messages.count(), 1)
        db_msg = conv.messages.first()
        self.assertEqual(db_msg.content, 'Hello Mang Mario, are the tomatoes fresh?')

    def test_send_image_message(self):
        """Farmer sends an image attachment with caption."""
        conv = Conversation.objects.create(
            buyer=self.buyer,
            farmer=self.farmer_user
        )

        test_image = create_test_image()
        response = self.farmer_client.post(
            f'/api/chat/conversations/{conv.id}/messages/',
            {
                'message_type': 'image',
                'content': 'Here is the harvest from this morning.',
                'image': test_image,
            },
            format='multipart'
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        data = response.json()
        self.assertEqual(data['message_type'], 'image')
        self.assertIsNotNone(data['image'])
        self.assertEqual(data['content'], 'Here is the harvest from this morning.')

    def test_reject_invalid_image(self):
        """Upload of a non-image file is rejected with 400 Bad Request."""
        conv = Conversation.objects.create(
            buyer=self.buyer,
            farmer=self.farmer_user
        )
        bad_file = SimpleUploadedFile("script.sh", b"echo hello", content_type="text/x-sh")
        response = self.farmer_client.post(
            f'/api/chat/conversations/{conv.id}/messages/',
            {
                'message_type': 'image',
                'image': bad_file,
            },
            format='multipart'
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_read_receipts_and_unread_count(self):
        """Unread counts accurately reflect only other party's unread messages, and marking read works."""
        conv = Conversation.objects.create(
            buyer=self.buyer,
            farmer=self.farmer_user
        )

        # Buyer sends 2 messages
        m1 = Message.objects.create(conversation=conv, sender=self.buyer, content="Message 1")
        m2 = Message.objects.create(conversation=conv, sender=self.buyer, content="Message 2")

        # Farmer unread count should be 2; Buyer unread count should be 0
        self.assertEqual(conv.unread_count_for(self.farmer_user), 2)
        self.assertEqual(conv.unread_count_for(self.buyer), 0)

        # Farmer marks messages as read
        response = self.farmer_client.post(f'/api/chat/conversations/{conv.id}/read/', {
            'message_ids': [m1.id, m2.id]
        })
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.json()['marked_count'], 2)

        # Verify DB updated
        m1.refresh_from_db()
        m2.refresh_from_db()
        self.assertTrue(m1.is_read)
        self.assertIsNotNone(m1.read_at)
        self.assertTrue(m2.is_read)
        self.assertEqual(conv.unread_count_for(self.farmer_user), 0)


@override_settings(MEDIA_ROOT=tempfile.mkdtemp(prefix='bagsakani-test-media-chat-'))
class ConversationResolutionTests(ChatFixtureMixin, TestCase):
    """
    Regression cover for how the other participant is resolved, which is where
    "Could not start conversation" originated.
    """

    def test_seller_profile_id_does_not_shadow_user_id(self):
        """
        SellerProfile IDs and User IDs share a number space, and here they
        genuinely collide: the buyer's User id equals the shop's SellerProfile
        id. `participant_id` must resolve to the User, not to whoever owns the
        SellerProfile with that number - resolving one field against both tables
        is what pointed chats at the wrong person, or at the caller themselves.
        """
        self.assertEqual(self.seller_profile.id, self.buyer.id, 'expected an id collision')

        response = self.other_client.post('/api/chat/conversations/', {
            'participant_id': self.buyer.id,
        })

        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        data = response.json()
        participants = {data['buyer']['id'], data['farmer']['id']}
        self.assertEqual(participants, {self.other_user.id, self.buyer.id})
        self.assertNotIn(self.farmer_user.id, participants)

    def test_legacy_seller_id_still_means_seller_profile(self):
        """
        seller_id keeps its original SellerProfile meaning for older clients, so
        the same number resolves to the shop owner rather than to the User with
        that id. This is exactly why participant_id exists.
        """
        response = self.other_client.post('/api/chat/conversations/', {
            'seller_id': self.seller_profile.id,
        })

        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        data = response.json()
        self.assertEqual(data['farmer']['id'], self.farmer_user.id)
        self.assertEqual(data['buyer']['id'], self.other_user.id)

    def test_create_conversation_via_participant_id(self):
        """participant_id (a User id) starts a conversation with that user."""
        response = self.buyer_client.post('/api/chat/conversations/', {
            'participant_id': self.farmer_user.id,
        })
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        data = response.json()
        self.assertEqual(data['buyer']['id'], self.buyer.id)
        self.assertEqual(data['farmer']['id'], self.farmer_user.id)

    def test_seller_to_buyer_reuses_the_same_conversation(self):
        """
        A seller opening a chat with a buyer must land in the buyer's existing
        thread, with roles the right way round - not a mirrored second one.
        """
        first = self.buyer_client.post('/api/chat/conversations/', {
            'seller_id': self.seller_profile.id,
        })
        self.assertEqual(first.status_code, status.HTTP_201_CREATED)

        second = self.farmer_client.post('/api/chat/conversations/', {
            'participant_id': self.buyer.id,
        })
        self.assertEqual(second.status_code, status.HTTP_200_OK)
        self.assertEqual(second.json()['id'], first.json()['id'])
        self.assertEqual(Conversation.objects.count(), 1)

        # Roles stay meaningful regardless of who opened the chat.
        conv = Conversation.objects.get()
        self.assertEqual(conv.buyer_id, self.buyer.id)
        self.assertEqual(conv.farmer_id, self.farmer_user.id)

    def test_seller_initiating_first_still_assigns_roles_correctly(self):
        """The seller occupies the farmer column even when they message first."""
        response = self.farmer_client.post('/api/chat/conversations/', {
            'participant_id': self.other_user.id,
        })
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        conv = Conversation.objects.get()
        self.assertEqual(conv.farmer_id, self.farmer_user.id)
        self.assertEqual(conv.buyer_id, self.other_user.id)

    def test_repeated_opens_never_duplicate(self):
        """Opening the same seller repeatedly yields exactly one conversation."""
        ids = set()
        for _ in range(4):
            r = self.buyer_client.post('/api/chat/conversations/', {
                'seller_id': self.seller_profile.id,
                'product_id': self.product.id,
            })
            self.assertIn(r.status_code, (status.HTTP_200_OK, status.HTTP_201_CREATED))
            ids.add(r.json()['id'])

        self.assertEqual(len(ids), 1)
        self.assertEqual(Conversation.objects.count(), 1)

    def test_unique_constraint_blocks_duplicate_pair(self):
        """The database refuses a second row for the same participant pair."""
        from django.db import IntegrityError, transaction

        Conversation.objects.create(buyer=self.buyer, farmer=self.farmer_user)
        with self.assertRaises(IntegrityError):
            with transaction.atomic():
                Conversation.objects.create(buyer=self.buyer, farmer=self.farmer_user)

    def test_missing_participant_returns_400(self):
        """An empty payload is a clear 400, not a 500."""
        response = self.buyer_client.post('/api/chat/conversations/', {})
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_unknown_participant_returns_400(self):
        """A participant_id that matches no user is reported against that field."""
        response = self.buyer_client.post('/api/chat/conversations/', {
            'participant_id': 999999,
        })
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('participant_id', response.json())

    def test_unauthenticated_start_returns_401(self):
        """No credentials means 401, which the client maps to a re-login prompt."""
        response = APIClient().post('/api/chat/conversations/', {
            'participant_id': self.farmer_user.id,
        })
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)


@override_settings(MEDIA_ROOT=tempfile.mkdtemp(prefix='bagsakani-test-media-chat-'))
class MessagePayloadTests(ChatFixtureMixin, TestCase):
    """Message creation accepts both payload shapes and survives push failures."""

    def setUp(self):
        super().setUp()
        self.conv = Conversation.objects.create(
            buyer=self.buyer, farmer=self.farmer_user, product=self.product
        )

    def test_message_alias_accepted(self):
        """{"message": "..."} is accepted as an alias for {"content": "..."}."""
        response = self.buyer_client.post(
            f'/api/chat/conversations/{self.conv.id}/messages/',
            {'message': 'Magkano po ang kilo?'},
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.json()['content'], 'Magkano po ang kilo?')
        self.assertEqual(response.json()['sender_id'], self.buyer.id)

    def test_sender_comes_from_the_token_not_the_body(self):
        """A spoofed sender_id in the body is ignored."""
        response = self.buyer_client.post(
            f'/api/chat/conversations/{self.conv.id}/messages/',
            {'content': 'Hello', 'sender_id': self.farmer_user.id},
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.json()['sender_id'], self.buyer.id)

    def test_message_is_saved_even_when_push_fails(self):
        """
        FCM is a notification channel, never a dependency of persistence: a
        failing push must not lose the message or fail the request.
        """
        from unittest.mock import patch

        with patch(
            'notifications.services.NotificationService.notify_chat_message',
            side_effect=RuntimeError('FCM token invalid'),
        ):
            response = self.buyer_client.post(
                f'/api/chat/conversations/{self.conv.id}/messages/',
                {'message': 'Still delivered'},
            )

        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertTrue(
            Message.objects.filter(conversation=self.conv, content='Still delivered').exists()
        )

    def test_messages_persist_and_are_readable_by_both_sides(self):
        """History survives for both participants, in order."""
        self.buyer_client.post(
            f'/api/chat/conversations/{self.conv.id}/messages/', {'message': 'First'})
        self.farmer_client.post(
            f'/api/chat/conversations/{self.conv.id}/messages/', {'message': 'Second'})

        for client in (self.buyer_client, self.farmer_client):
            response = client.get(f'/api/chat/conversations/{self.conv.id}/messages/')
            self.assertEqual(response.status_code, status.HTTP_200_OK)
            contents = [m['content'] for m in response.json()['results']]
            self.assertEqual(contents, ['First', 'Second'])
