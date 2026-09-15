"""
Order lifecycle after checkout: buyer cancellation before shipping, the
seller's TO_SHIP -> TO_RECEIVE hand-off, the buyer confirming receipt, and the
meeting place both parties can agree on.
"""
from decimal import Decimal

from rest_framework import status
from rest_framework.test import APITestCase

from accounts.models import User
from orders.models import Order, OrderItem
from products.models import Product
from sellers.models import SellerProfile


class OrderLifecycleTestCase(APITestCase):

    def setUp(self):
        self.seller_user = User.objects.create_user(
            email='seller@life.test', password='TestPass123!', name='Life Seller'
        )
        self.seller = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name='Life Farm',
            status=SellerProfile.Status.APPROVED,
        )
        self.buyer = User.objects.create_user(
            email='buyer@life.test', password='TestPass123!', name='Life Buyer'
        )
        self.stranger = User.objects.create_user(
            email='stranger@life.test', password='TestPass123!', name='Stranger'
        )
        self.product = Product.objects.create(
            seller=self.seller,
            name='Life Eggs',
            price=Decimal('8.00'),
            quantity=Decimal('50.00'),
            unit='piece',
        )

    def make_order(self, order_status=Order.Status.TO_SHIP,
                   method=Order.TransactionMethod.MEET_UP):
        order = Order.objects.create(
            user=self.buyer,
            status=order_status,
            transaction_method=method,
            subtotal=Decimal('8.00'),
            shipping_fee=Decimal('0.00'),
            total_amount=Decimal('8.00'),
        )
        OrderItem.objects.create(
            order=order, product=self.product, seller=self.seller,
            product_name=self.product.name, quantity=Decimal('1.00'),
            price=Decimal('8.00'), unit='piece',
        )
        return order

    def post(self, user, url, data=None):
        self.client.force_authenticate(user=user)
        return self.client.post(url, data or {}, format='json')

    def patch(self, user, url, data):
        self.client.force_authenticate(user=user)
        return self.client.patch(url, data, format='json')


class BuyerCancelTests(OrderLifecycleTestCase):

    def test_buyer_can_cancel_before_shipping(self):
        for order_status in (Order.Status.PREORDER, Order.Status.TO_PAY, Order.Status.TO_SHIP):
            order = self.make_order(order_status)
            response = self.post(self.buyer, f'/api/orders/{order.id}/cancel/')
            self.assertEqual(response.status_code, status.HTTP_200_OK, order_status)
            order.refresh_from_db()
            self.assertEqual(order.status, Order.Status.CANCELLED)

    def test_shipped_order_cannot_be_cancelled(self):
        # The seller shipped while the buyer's confirmation dialog was open.
        order = self.make_order(Order.Status.TO_RECEIVE)
        response = self.post(self.buyer, f'/api/orders/{order.id}/cancel/')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data['order']['status'], Order.Status.TO_RECEIVE)
        order.refresh_from_db()
        self.assertEqual(order.status, Order.Status.TO_RECEIVE)

    def test_seller_cannot_revive_a_cancelled_order(self):
        order = self.make_order(Order.Status.CANCELLED)
        response = self.patch(
            self.seller_user, f'/api/orders/seller/{order.id}/status/', {'status': 'TO_SHIP'}
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        order.refresh_from_db()
        self.assertEqual(order.status, Order.Status.CANCELLED)

    def test_seller_sees_the_cancellation(self):
        order = self.make_order()
        self.post(self.buyer, f'/api/orders/{order.id}/cancel/')
        self.client.force_authenticate(user=self.seller_user)
        response = self.client.get('/api/orders/seller/')
        self.assertEqual(response.data[0]['status'], Order.Status.CANCELLED)


class BuyerReceiveTests(OrderLifecycleTestCase):

    def test_seller_ship_then_buyer_receive_completes_and_opens_review(self):
        order = self.make_order(Order.Status.TO_SHIP)

        shipped = self.patch(
            self.seller_user, f'/api/orders/seller/{order.id}/status/', {'status': 'TO_RECEIVE'}
        )
        self.assertEqual(shipped.status_code, status.HTTP_200_OK)

        received = self.post(self.buyer, f'/api/orders/{order.id}/receive/')
        self.assertEqual(received.status_code, status.HTTP_200_OK)
        self.assertEqual(received.data['order']['status'], Order.Status.COMPLETED)
        self.assertTrue(received.data['order']['review_status']['can_review'])

    def test_order_not_yet_shipped_cannot_be_received(self):
        order = self.make_order(Order.Status.TO_SHIP)
        response = self.post(self.buyer, f'/api/orders/{order.id}/receive/')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        order.refresh_from_db()
        self.assertEqual(order.status, Order.Status.TO_SHIP)

    def test_only_the_buyer_can_receive(self):
        order = self.make_order(Order.Status.TO_RECEIVE)
        for user in (self.seller_user, self.stranger):
            response = self.post(user, f'/api/orders/{order.id}/receive/')
            self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)
        order.refresh_from_db()
        self.assertEqual(order.status, Order.Status.TO_RECEIVE)


class MeetingPlaceTests(OrderLifecycleTestCase):

    def test_buyer_and_seller_share_one_meeting_place(self):
        order = self.make_order()

        by_buyer = self.patch(
            self.buyer, f'/api/orders/{order.id}/meetup/', {'meetup_details': 'Plaza, 3 PM'}
        )
        self.assertEqual(by_buyer.status_code, status.HTTP_200_OK)

        by_seller = self.patch(
            self.seller_user, f'/api/orders/{order.id}/meetup/', {'meetup_details': 'Church gate, 4 PM'}
        )
        self.assertEqual(by_seller.status_code, status.HTTP_200_OK)

        order.refresh_from_db()
        self.assertEqual(order.meetup_details, 'Church gate, 4 PM')

    def test_stranger_cannot_set_meeting_place(self):
        order = self.make_order()
        response = self.patch(
            self.stranger, f'/api/orders/{order.id}/meetup/', {'meetup_details': 'Anywhere'}
        )
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

    def test_rejects_blank_non_meetup_and_closed_orders(self):
        order = self.make_order()
        blank = self.patch(self.buyer, f'/api/orders/{order.id}/meetup/', {'meetup_details': '  '})
        self.assertEqual(blank.status_code, status.HTTP_400_BAD_REQUEST)

        delivery = self.make_order(method=Order.TransactionMethod.PICKUP)
        response = self.patch(
            self.buyer, f'/api/orders/{delivery.id}/meetup/', {'meetup_details': 'Plaza'}
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

        closed = self.make_order(Order.Status.COMPLETED)
        response = self.patch(
            self.buyer, f'/api/orders/{closed.id}/meetup/', {'meetup_details': 'Plaza'}
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
