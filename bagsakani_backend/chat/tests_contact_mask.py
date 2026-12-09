"""Phone numbers and emails in chat are hidden until the pair has a paid order."""
from decimal import Decimal
from unittest import mock

from asgiref.sync import sync_to_async
from channels.testing import WebsocketCommunicator
from django.test import SimpleTestCase, TestCase
from rest_framework.test import APIClient, APITestCase
from rest_framework_simplejwt.tokens import AccessToken

from config.asgi import application
from market.testing import commodity, product, seller, user
from orders.models import Order, OrderItem

from .contact_mask import EMAIL_HIDDEN, PHONE_HIDDEN, mask_contacts, paid_order_between
from .models import Conversation, Message

MOBILE = [
    '09171234567', '0917 123 4567', '0917-123-4567', '0917.123.4567', '0917/123/4567',
    '+63 917 123 4567', '+639171234567', '639171234567', '(+63) 917-123-4567', '63-917-123-4567',
    '9171234567', '917 123 4567', '917.123.4567', '0 9 1 7 1 2 3 4 5 6 7', '09 17 12 34 567',
]
LANDLINE = ['(033) 320 1234', '033-320-1234', '033 320 1234', '+63 33 320 1234', '02 8123 4567', '(02) 8123-4567']
EMAILS = [
    'juan@gmail.com', 'juan.dela.cruz@yahoo.com.ph', 'Juan_Farm+1@outlook.com',
    'juan (at) gmail (dot) com', 'juan [at] gmail.com', 'juan at gmail dot com', 'juan at yahoo.com',
]
NOT_CONTACTS = [
    '₱120', '50 kg', '2026-12-09', 'Dec 9, 2026', '₱1,250.50', '3 sacks at 1500 each',
    'order BA-20261209-0001', '12/09/2026', '100 200 300', 'price is 120 per kg, 50 kg',
    'I have 1000 2000 pcs', 'meet at 5pm. See you', 'ok @ 5pm. See you', '₱9,500', 'Order #4521',
    '10:30 AM', 'I need 25 trays of 30 eggs', '1.9171234567', '₱150-200', '250-1000 pesos',
    '9000 1500 200', 'Total: 9500 1000 50', '0.5 kg', 'Php 12000', 'P 950 per sack',
    '2 sacks @ ₱1,500', 'meet at the market at 7', 'Tomorrow 6 AM, 20 kg', '₱91,712,345.67',
]


class MaskTextTests(SimpleTestCase):

    def test_mobile_numbers_in_every_shape(self):
        for number in MOBILE:
            with self.subTest(number=number):
                self.assertEqual(mask_contacts(f'Text me {number} po'), f'Text me {PHONE_HIDDEN} po')

    def test_landlines_with_area_code(self):
        for number in LANDLINE:
            with self.subTest(number=number):
                self.assertEqual(mask_contacts(f'Call {number}.'), f'Call {PHONE_HIDDEN}.')

    def test_emails(self):
        for email in EMAILS:
            with self.subTest(email=email):
                self.assertEqual(mask_contacts(f'Email {email} ok'), f'Email {EMAIL_HIDDEN} ok')

    def test_ordinary_numbers_are_left_alone(self):
        for text in NOT_CONTACTS:
            with self.subTest(text=text):
                self.assertEqual(mask_contacts(text), text)

    def test_number_next_to_punctuation_and_words(self):
        self.assertEqual(mask_contacts('Tel.09171234567, salamat'), f'Tel.{PHONE_HIDDEN}, salamat')
        self.assertEqual(mask_contacts('0917 123 4567, 20 kg'), f'{PHONE_HIDDEN}, 20 kg')
        self.assertEqual(mask_contacts('09171234567 2 kg'), f'{PHONE_HIDDEN} 2 kg')
        self.assertEqual(mask_contacts('a 09171234567 b 09189876543'), f'a {PHONE_HIDDEN} b {PHONE_HIDDEN}')

    def test_empty(self):
        self.assertEqual(mask_contacts(''), '')
        self.assertIsNone(mask_contacts(None))


def make_order(buyer, farm, p, status=Order.Status.TO_SHIP, method=Order.PaymentMethod.COD, n=[0]):
    n[0] += 1
    order = Order.objects.create(user=buyer, order_number=f'MASK-{n[0]}', status=status, payment_method=method,
                                 transaction_method='PICKUP')
    OrderItem.objects.create(order=order, product=p, seller=farm, product_name='Tomato',
                             quantity=Decimal('1'), price=Decimal('100.00'))
    return order


class UnlockRuleTests(TestCase):

    def setUp(self):
        self.farm = seller('farm@mask.test')
        self.p = product(self.farm, commodity())
        self.buyer = user('buyer@mask.test')

    def test_unpaid_cash_order_does_not_unlock(self):
        make_order(self.buyer, self.farm, self.p, Order.Status.TO_RECEIVE)
        self.assertFalse(paid_order_between(self.buyer.pk, self.farm.user_id))

    def test_completed_cash_order_unlocks_both_ways(self):
        make_order(self.buyer, self.farm, self.p, Order.Status.COMPLETED)
        self.assertTrue(paid_order_between(self.buyer.pk, self.farm.user_id))
        self.assertTrue(paid_order_between(self.farm.user_id, self.buyer.pk))

    def test_online_order_unlocks_once_the_money_is_held(self):
        from escrow.models import OrderEscrow

        order = make_order(self.buyer, self.farm, self.p, Order.Status.TO_PAY, Order.PaymentMethod.ONLINE)
        escrow = OrderEscrow.objects.create(order=order, state=OrderEscrow.State.PENDING)
        self.assertFalse(paid_order_between(self.buyer.pk, self.farm.user_id))
        escrow.state = OrderEscrow.State.PAID_HELD
        escrow.save()
        self.assertTrue(paid_order_between(self.buyer.pk, self.farm.user_id))
        escrow.state = OrderEscrow.State.REFUNDED
        escrow.save()
        self.assertFalse(paid_order_between(self.buyer.pk, self.farm.user_id))

    def test_order_with_another_farm_does_not_unlock(self):
        other = seller('other@mask.test')
        make_order(self.buyer, other, product(other, commodity('eggplant', 'Eggplant')), Order.Status.COMPLETED)
        self.assertFalse(paid_order_between(self.buyer.pk, self.farm.user_id))


class ChatReadPathTests(TestCase):

    def setUp(self):
        self.farm = seller('farm2@mask.test')
        self.p = product(self.farm, commodity())
        self.buyer = user('buyer2@mask.test')
        self.conv = Conversation.objects.create(buyer=self.buyer, farmer=self.farm.user)
        self.api = APIClient()
        self.api.force_authenticate(self.buyer)

    def _send(self, client, text):
        with mock.patch('notifications.services.NotificationService.send_notification') as push:
            r = client.post(f'/api/chat/conversations/{self.conv.pk}/messages/', {'content': text}, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        return r, push

    def test_rest_send_list_preview_and_push_are_masked_but_the_original_is_kept(self):
        farmer = APIClient()
        farmer.force_authenticate(self.farm.user)
        r, push = self._send(farmer, 'Text me 0917 123 4567 or juan@gmail.com')
        shown = f'Text me {PHONE_HIDDEN} or {EMAIL_HIDDEN}'
        self.assertEqual(r.data['content'], shown)
        self.assertIn(PHONE_HIDDEN[:20], push.call_args.kwargs['message'])
        self.assertNotIn('4567', push.call_args.kwargs['message'])
        self.assertEqual(Message.objects.get().content, 'Text me 0917 123 4567 or juan@gmail.com')

        listed = self.api.get(f'/api/chat/conversations/{self.conv.pk}/messages/').data
        rows = listed['results'] if isinstance(listed, dict) else listed
        self.assertEqual(rows[0]['content'], shown)
        convs = self.api.get('/api/chat/conversations/').data
        conv = (convs['results'] if isinstance(convs, dict) else convs)[0]
        self.assertEqual(conv['latest_message']['content'], shown)
        self.assertFalse(conv['contacts_visible'])

    def test_after_a_paid_order_numbers_show(self):
        self._send(self.api, 'My number 09171234567')
        make_order(self.buyer, self.farm, self.p, Order.Status.COMPLETED)
        listed = self.api.get(f'/api/chat/conversations/{self.conv.pk}/messages/').data
        rows = listed['results'] if isinstance(listed, dict) else listed
        self.assertEqual(rows[0]['content'], 'My number 09171234567')
        self.assertTrue(self.api.get(f'/api/chat/conversations/{self.conv.pk}/').data['contacts_visible'])

    def test_staff_see_the_original(self):
        from .contact_mask import shown_text

        Message.objects.create(conversation=self.conv, sender=self.buyer, content='09171234567')
        staff = user('staff@mask.test', is_staff=True)
        msg = Message.objects.get()
        self.assertEqual(shown_text(msg, staff), '09171234567')
        self.assertEqual(shown_text(msg, self.buyer), PHONE_HIDDEN)


class ChatSocketMaskTests(APITestCase):

    def setUp(self):
        self.farm = seller('farm3@mask.test')
        self.buyer = user('buyer3@mask.test', is_verified=True)
        self.conv = Conversation.objects.create(buyer=self.buyer, farmer=self.farm.user)

    async def test_websocket_broadcast_is_masked(self):
        token = await sync_to_async(lambda: str(AccessToken.for_user(self.buyer)))()
        ws = WebsocketCommunicator(application, f'/ws/chat/{self.conv.pk}/?token={token}')
        connected, _ = await ws.connect()
        self.assertTrue(connected)
        await ws.receive_json_from()
        with mock.patch('notifications.services.NotificationService.send_notification'):
            await ws.send_json_to({'type': 'message', 'message_type': 'text', 'content': 'Call 0917-123-4567'})
            got = await ws.receive_json_from(timeout=5)
        self.assertEqual(got['message']['content'], f'Call {PHONE_HIDDEN}')
        await ws.disconnect()
        saved = await sync_to_async(lambda: Message.objects.get().content)()
        self.assertEqual(saved, 'Call 0917-123-4567')
