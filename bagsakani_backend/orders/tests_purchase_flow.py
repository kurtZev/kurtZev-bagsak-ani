"""
Buyer purchase flow: product options, cart, checkout, transaction method,
COD payment, seller delivery capability and stock management.
"""
from decimal import Decimal

from django.urls import reverse
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.models import User
from cart.models import Cart, CartItem
from orders.models import Order
from products.models import Product, ProductVariant
from sellers.models import SellerProfile


class PurchaseFlowTestCase(APITestCase):
    """Shared fixtures: one approved seller, one buyer, one product with options."""

    def setUp(self):
        self.seller_user = User.objects.create_user(
            email='seller@flow.test', password='TestPass123!', name='Flow Seller'
        )
        self.seller_user.role = User.Role.SELLER
        self.seller_user.save()
        self.seller = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name='Flow Farm',
            address='Brgy. Tiwi, Barotac Nuevo, Iloilo',
            phone='09171234567',
            status=SellerProfile.Status.APPROVED,
        )

        self.buyer = User.objects.create_user(
            email='buyer@flow.test', password='TestPass123!', name='Flow Buyer'
        )

        self.product = Product.objects.create(
            seller=self.seller,
            name='Flow Tomatoes',
            price=Decimal('50.00'),
            quantity=Decimal('100.00'),
            unit='kg',
            municipality='Barotac Nuevo',
        )
        self.red = ProductVariant.objects.create(
            product=self.product, color='Red', size='1kg', stock=Decimal('10.00')
        )
        self.green = ProductVariant.objects.create(
            product=self.product, color='Green', size='1kg',
            stock=Decimal('5.00'), price=Decimal('60.00'),
        )
        self.sold_out = ProductVariant.objects.create(
            product=self.product, color='Yellow', size='1kg', stock=Decimal('0.00')
        )

        # A product with no options at all.
        self.plain = Product.objects.create(
            seller=self.seller,
            name='Plain Rice',
            price=Decimal('20.00'),
            quantity=Decimal('30.00'),
            unit='kg',
            municipality='Barotac Nuevo',
        )

    def as_buyer(self):
        self.client.force_authenticate(user=self.buyer)

    def as_seller(self):
        self.client.force_authenticate(user=self.seller_user)

    def enable_delivery(self, enabled=True):
        self.seller.delivery_enabled = enabled
        self.seller.save(update_fields=['delivery_enabled'])

    def order_payload(self, **overrides):
        payload = {
            'payment_method': 'COD',
            'transaction_method': Order.TransactionMethod.MEET_UP,
            'items': [
                {'product_id': self.product.id, 'variant_id': self.red.id, 'quantity': '2.00'}
            ],
        }
        payload.update(overrides)
        return payload


class SellerDeliveryCapabilityTests(PurchaseFlowTestCase):

    def test_delivery_is_off_by_default(self):
        self.assertFalse(self.seller.delivery_enabled)

    def test_seller_can_toggle_own_delivery_capability(self):
        self.as_seller()
        response = self.client.patch('/api/sellers/me/', {'delivery_enabled': True}, format='json')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertTrue(response.data['delivery_enabled'])
        self.seller.refresh_from_db()
        self.assertTrue(self.seller.delivery_enabled)

    def test_setting_persists_across_requests(self):
        self.as_seller()
        self.client.patch('/api/sellers/me/', {'delivery_enabled': True}, format='json')
        response = self.client.get('/api/sellers/me/')
        self.assertTrue(response.data['delivery_enabled'])

    def test_buyer_without_seller_profile_cannot_set_capability(self):
        self.as_buyer()
        response = self.client.patch('/api/sellers/me/', {'delivery_enabled': True}, format='json')
        self.assertIn(response.status_code, (status.HTTP_403_FORBIDDEN, status.HTTP_404_NOT_FOUND))

    def test_buyers_can_read_capability_from_product(self):
        self.enable_delivery(True)
        self.as_buyer()
        response = self.client.get(f'/api/products/{self.product.id}/')
        self.assertTrue(response.data['seller']['delivery_enabled'])


class ProductVariantTests(PurchaseFlowTestCase):

    def test_variants_are_returned_with_the_product(self):
        self.as_buyer()
        response = self.client.get(f'/api/products/{self.product.id}/')

        self.assertEqual(len(response.data['variants']), 3)
        labels = {v['label'] for v in response.data['variants']}
        self.assertEqual(labels, {'Red / 1kg', 'Green / 1kg', 'Yellow / 1kg'})

    def test_variant_price_override_and_fallback(self):
        self.assertEqual(self.green.effective_price, Decimal('60.00'))
        self.assertEqual(self.red.effective_price, Decimal('50.00'))

    def test_product_without_variants_returns_empty_list(self):
        self.as_buyer()
        response = self.client.get(f'/api/products/{self.plain.id}/')
        self.assertEqual(response.data['variants'], [])

    def test_seller_can_create_product_with_variants_as_json_string(self):
        # Mirrors the Flutter multipart upload, which sends variants encoded.
        self.as_seller()
        response = self.client.post('/api/products/', {
            'name': 'Variant Upload',
            'price': '15.00',
            'quantity': '10.00',
            'unit': 'kg',
            'municipality': 'Barotac Nuevo',
            'variants': '[{"color": "Blue", "size": "500g", "stock": "4.00"}]',
        }, format='multipart')

        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        self.assertEqual(len(response.data['variants']), 1)
        self.assertEqual(response.data['variants'][0]['label'], 'Blue / 500g')

    def test_editing_a_product_without_sending_variants_keeps_them(self):
        self.as_seller()
        response = self.client.patch(
            f'/api/products/{self.product.id}/', {'name': 'Renamed'}, format='json'
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(self.product.variants.count(), 3)


class CartVariantTests(PurchaseFlowTestCase):

    def test_option_is_required_when_product_has_variants(self):
        self.as_buyer()
        response = self.client.post(
            '/api/cart/items/', {'product_id': self.product.id, 'quantity': 1}, format='json'
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_product_without_variants_needs_no_option(self):
        self.as_buyer()
        response = self.client.post(
            '/api/cart/items/', {'product_id': self.plain.id, 'quantity': 1}, format='json'
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)

    def test_out_of_stock_option_is_rejected(self):
        self.as_buyer()
        response = self.client.post('/api/cart/items/', {
            'product_id': self.product.id, 'variant_id': self.sold_out.id, 'quantity': 1
        }, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_quantity_above_option_stock_is_rejected(self):
        self.as_buyer()
        response = self.client.post('/api/cart/items/', {
            'product_id': self.product.id, 'variant_id': self.green.id, 'quantity': 6
        }, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_same_product_in_two_options_are_separate_lines(self):
        self.as_buyer()
        first = self.client.post('/api/cart/items/', {
            'product_id': self.product.id, 'variant_id': self.red.id, 'quantity': 2
        }, format='json')
        second = self.client.post('/api/cart/items/', {
            'product_id': self.product.id, 'variant_id': self.green.id, 'quantity': 1
        }, format='json')

        self.assertEqual(first.status_code, status.HTTP_201_CREATED)
        self.assertEqual(second.status_code, status.HTTP_201_CREATED)
        self.assertNotEqual(first.data['id'], second.data['id'])
        self.assertEqual(CartItem.objects.filter(cart__user=self.buyer).count(), 2)

    def test_cart_prices_come_from_the_database(self):
        self.as_buyer()
        self.client.post('/api/cart/items/', {
            'product_id': self.product.id, 'variant_id': self.green.id, 'quantity': 2
        }, format='json')

        response = self.client.get('/api/cart/')
        item = response.data['items'][0]
        self.assertEqual(Decimal(item['unit_price']), Decimal('60.00'))
        self.assertEqual(Decimal(item['subtotal']), Decimal('120.00'))
        self.assertEqual(item['variant_label'], 'Green / 1kg')

    def test_cart_exposes_seller_delivery_capability_for_checkout(self):
        self.enable_delivery(True)
        self.as_buyer()
        self.client.post('/api/cart/items/', {
            'product_id': self.product.id, 'variant_id': self.red.id, 'quantity': 1
        }, format='json')

        response = self.client.get('/api/cart/')
        product_payload = response.data['items'][0]['product']
        self.assertTrue(product_payload['seller_delivery_enabled'])
        # Before an order only the pickup area (owner 2026-12-10).
        self.assertNotIn('seller_address', product_payload)
        self.assertTrue(product_payload['seller_pickup_area'].startswith('Brgy. Tiwi'))

    def test_cart_requires_authentication(self):
        response = self.client.get('/api/cart/')
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)

    def test_buyer_cannot_touch_another_buyers_cart_item(self):
        other = User.objects.create_user(email='other@flow.test', password='TestPass123!', name='Other')
        other_cart = Cart.objects.create(user=other)
        other_item = CartItem.objects.create(cart=other_cart, product=self.plain, quantity=1)

        self.as_buyer()
        response = self.client.patch(
            f'/api/cart/items/{other_item.id}/', {'quantity': 5}, format='json'
        )
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)


class TransactionMethodTests(PurchaseFlowTestCase):

    def test_meet_up_order_is_created_without_delivery_fee(self):
        self.as_buyer()
        response = self.client.post('/api/orders/', self.order_payload(
            transaction_method=Order.TransactionMethod.MEET_UP,
            meetup_details='Public market, 8am',
        ), format='json')

        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        order = response.data['order']
        self.assertEqual(order['transaction_method'], 'MEET_UP')
        self.assertEqual(Decimal(order['shipping_fee']), Decimal('0.00'))
        self.assertEqual(order['meetup_details'], 'Public market, 8am')

    def test_pickup_order_is_created_without_delivery_fee(self):
        self.as_buyer()
        response = self.client.post('/api/orders/', self.order_payload(
            transaction_method=Order.TransactionMethod.PICKUP,
        ), format='json')

        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(Decimal(response.data['order']['shipping_fee']), Decimal('0.00'))

    def test_delivery_order_requires_seller_capability(self):
        self.enable_delivery(False)
        self.as_buyer()
        response = self.client.post('/api/orders/', self.order_payload(
            transaction_method=Order.TransactionMethod.DELIVERY,
            recipient_name='Flow Buyer',
            delivery_address='Brgy. Tiwi',
        ), format='json')

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('transaction_method', response.data)
        self.assertEqual(Order.objects.count(), 0)

    def test_delivery_order_succeeds_when_seller_delivers(self):
        self.enable_delivery(True)
        self.as_buyer()
        response = self.client.post('/api/orders/', self.order_payload(
            transaction_method=Order.TransactionMethod.DELIVERY,
            recipient_name='Flow Buyer',
            recipient_phone='09170000000',
            delivery_address='Brgy. Tiwi, Barotac Nuevo',
            delivery_latitude='10.894000',
            delivery_longitude='122.703400',
            delivery_notes='Near the chapel',
        ), format='json')

        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        order = response.data['order']
        self.assertEqual(order['transaction_method'], 'DELIVERY')
        self.assertEqual(Decimal(order['shipping_fee']), Decimal('45.00'))
        self.assertEqual(order['delivery_notes'], 'Near the chapel')

    def test_delivery_requires_an_address(self):
        self.enable_delivery(True)
        self.as_buyer()
        response = self.client.post('/api/orders/', self.order_payload(
            transaction_method=Order.TransactionMethod.DELIVERY,
            recipient_name='Flow Buyer',
        ), format='json')

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('delivery_address', response.data)

    def test_delivery_requires_a_selected_map_location(self):
        self.enable_delivery(True)
        self.as_buyer()
        response = self.client.post('/api/orders/', self.order_payload(
            transaction_method=Order.TransactionMethod.DELIVERY,
            recipient_name='Flow Buyer',
            delivery_address='Brgy. Tiwi, Barotac Nuevo',
        ), format='json')

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('delivery_latitude', response.data)
        self.assertEqual(Order.objects.count(), 0)

    def test_meet_up_order_does_not_need_coordinates(self):
        self.as_buyer()
        response = self.client.post('/api/orders/', self.order_payload(), format='json')

        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        self.assertIsNone(response.data['order']['delivery_latitude'])
        self.assertFalse(response.data['order']['has_delivery_location'])

    def test_payment_and_transaction_method_are_independent_fields(self):
        self.as_buyer()
        self.client.post('/api/orders/', self.order_payload(
            transaction_method=Order.TransactionMethod.PICKUP,
        ), format='json')

        order = Order.objects.get()
        self.assertEqual(order.payment_method, Order.PaymentMethod.COD)
        self.assertEqual(order.transaction_method, Order.TransactionMethod.PICKUP)

    def test_only_cod_is_accepted_for_now(self):
        self.as_buyer()
        response = self.client.post(
            '/api/orders/', self.order_payload(payment_method='GCASH'), format='json'
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)


class OrderValidationTests(PurchaseFlowTestCase):

    def test_order_requires_authentication(self):
        response = self.client.post('/api/orders/', self.order_payload(), format='json')
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)

    def test_order_is_priced_from_the_database_not_the_client(self):
        self.as_buyer()
        response = self.client.post('/api/orders/', self.order_payload(
            subtotal='1.00', shipping_fee='0.00', total_amount='1.00',
        ), format='json')

        order = response.data['order']
        # 2 x 50.00, meet up so no delivery fee.
        self.assertEqual(Decimal(order['subtotal']), Decimal('100.00'))
        self.assertEqual(Decimal(order['total_amount']), Decimal('100.00'))

    def test_variant_price_override_is_used_for_pricing(self):
        self.as_buyer()
        response = self.client.post('/api/orders/', self.order_payload(items=[
            {'product_id': self.product.id, 'variant_id': self.green.id, 'quantity': '2.00'}
        ]), format='json')

        self.assertEqual(Decimal(response.data['order']['subtotal']), Decimal('120.00'))

    def test_option_is_required_at_checkout_when_product_has_variants(self):
        self.as_buyer()
        response = self.client.post('/api/orders/', self.order_payload(items=[
            {'product_id': self.product.id, 'quantity': '1.00'}
        ]), format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_ordering_more_than_stock_is_rejected(self):
        self.as_buyer()
        response = self.client.post('/api/orders/', self.order_payload(items=[
            {'product_id': self.product.id, 'variant_id': self.red.id, 'quantity': '999.00'}
        ]), format='json')

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(Order.objects.count(), 0)

    def test_missing_product_is_rejected(self):
        self.as_buyer()
        response = self.client.post('/api/orders/', self.order_payload(items=[
            {'product_id': 999999, 'quantity': '1.00'}
        ]), format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_unavailable_product_is_rejected(self):
        self.product.is_available = False
        self.product.save(update_fields=['is_available'])

        self.as_buyer()
        response = self.client.post('/api/orders/', self.order_payload(), format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_empty_order_is_rejected(self):
        self.as_buyer()
        response = self.client.post('/api/orders/', self.order_payload(items=[]), format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)


class StockAndCartCleanupTests(PurchaseFlowTestCase):

    def test_stock_is_deducted_from_the_variant_and_product(self):
        self.as_buyer()
        self.client.post('/api/orders/', self.order_payload(), format='json')

        self.red.refresh_from_db()
        self.product.refresh_from_db()
        self.assertEqual(self.red.stock, Decimal('8.00'))
        self.assertEqual(self.product.quantity, Decimal('98.00'))

    def test_stock_never_goes_negative(self):
        self.as_buyer()
        self.client.post('/api/orders/', self.order_payload(items=[
            {'product_id': self.product.id, 'variant_id': self.red.id, 'quantity': '10.00'}
        ]), format='json')

        self.red.refresh_from_db()
        self.assertEqual(self.red.stock, Decimal('0.00'))
        self.assertGreaterEqual(self.product.quantity, Decimal('0.00'))

    def test_purchased_lines_are_cleared_and_others_kept(self):
        self.as_buyer()
        # Two options of the same product plus an unrelated product in the cart.
        self.client.post('/api/cart/items/', {
            'product_id': self.product.id, 'variant_id': self.red.id, 'quantity': 2
        }, format='json')
        self.client.post('/api/cart/items/', {
            'product_id': self.product.id, 'variant_id': self.green.id, 'quantity': 1
        }, format='json')
        self.client.post('/api/cart/items/', {
            'product_id': self.plain.id, 'quantity': 1
        }, format='json')
        self.assertEqual(CartItem.objects.filter(cart__user=self.buyer).count(), 3)

        # Check out only the red line.
        self.client.post('/api/orders/', self.order_payload(), format='json')

        remaining = CartItem.objects.filter(cart__user=self.buyer)
        self.assertEqual(remaining.count(), 2)
        remaining_variants = {i.variant.label if i.variant else i.product.name for i in remaining}
        self.assertEqual(remaining_variants, {'Green / 1kg', 'Plain Rice'})


class OrderVisibilityTests(PurchaseFlowTestCase):

    def test_buyer_sees_own_order_with_both_methods(self):
        self.as_buyer()
        self.client.post('/api/orders/', self.order_payload(
            transaction_method=Order.TransactionMethod.PICKUP
        ), format='json')

        response = self.client.get('/api/orders/')
        order = response.data[0] if isinstance(response.data, list) else response.data['results'][0]
        self.assertEqual(order['transaction_method'], 'PICKUP')
        self.assertEqual(order['transaction_method_display'], 'Store Pickup')
        self.assertEqual(order['payment_method_display'], 'Cash on Delivery')

    def test_order_item_snapshots_the_chosen_option(self):
        self.as_buyer()
        response = self.client.post('/api/orders/', self.order_payload(), format='json')
        item = response.data['order']['items'][0]

        self.assertEqual(item['variant_label'], 'Red / 1kg')
        self.assertEqual(item['product_name'], 'Flow Tomatoes')
        self.assertEqual(item['seller_name'], 'Flow Farm')

    def test_variant_label_survives_variant_deletion(self):
        self.as_buyer()
        self.client.post('/api/orders/', self.order_payload(), format='json')
        self.red.delete()

        order = Order.objects.get()
        self.assertEqual(order.items.first().variant_label, 'Red / 1kg')

    def test_seller_sees_incoming_order_with_fulfillment_details(self):
        self.enable_delivery(True)
        self.as_buyer()
        self.client.post('/api/orders/', self.order_payload(
            transaction_method=Order.TransactionMethod.DELIVERY,
            recipient_name='Flow Buyer',
            delivery_address='Brgy. Tiwi',
            delivery_latitude='10.894000',
            delivery_longitude='122.703400',
        ), format='json')

        self.as_seller()
        response = self.client.get('/api/orders/seller/')
        order = response.data[0] if isinstance(response.data, list) else response.data['results'][0]

        self.assertEqual(order['transaction_method'], 'DELIVERY')
        self.assertEqual(order['user']['name'], 'Flow Buyer')
        self.assertEqual(order['items'][0]['variant_label'], 'Red / 1kg')
        self.assertEqual(order['delivery_address'], 'Brgy. Tiwi')

    def test_other_seller_does_not_see_the_order(self):
        self.as_buyer()
        self.client.post('/api/orders/', self.order_payload(), format='json')

        stranger = User.objects.create_user(
            email='stranger@flow.test', password='TestPass123!', name='Stranger'
        )
        SellerProfile.objects.create(
            user=stranger, shop_name='Other Farm', status=SellerProfile.Status.APPROVED
        )
        self.client.force_authenticate(user=stranger)

        response = self.client.get('/api/orders/seller/')
        results = response.data if isinstance(response.data, list) else response.data['results']
        self.assertEqual(len(results), 0)
