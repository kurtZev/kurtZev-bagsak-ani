from decimal import Decimal
from django.contrib.auth import get_user_model
from rest_framework import status
from rest_framework.test import APITestCase
from rest_framework_simplejwt.tokens import RefreshToken

from accounts.models import User
from sellers.models import SellerProfile
from products.models import Category, Product
from cart.models import Cart, CartItem

User = get_user_model()


class CartAPITestCase(APITestCase):
    """
    Test suite for Cart backend operations and validations.
    """

    def setUp(self):
        # 1. Create Seller User & Profile
        self.seller_user = User.objects.create_user(
            email='farmer.juan@example.com',
            name='Juan Dela Cruz',
            password='TestPassword123!',
            role=User.Role.SELLER,
            is_verified=True
        )
        self.seller_profile = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name="Juan's Organic Farm",
            address='La Trinidad, Benguet',
            phone='09171234567',
            status=SellerProfile.Status.APPROVED
        )

        # 2. Create Category
        self.category = Category.objects.create(
            name='Vegetables',
            description='Fresh highland vegetables'
        )

        # 3. Create Products
        self.product1 = Product.objects.create(
            seller=self.seller_profile,
            category=self.category,
            name='Benguet Fresh Tomatoes',
            description='Freshly harvested plump tomatoes.',
            price=Decimal('50.00'),
            quantity=Decimal('10.00'),  # 10 kg in stock
            unit='kg',
            is_available=True
        )

        self.product2 = Product.objects.create(
            seller=self.seller_profile,
            category=self.category,
            name='Highland Carrots',
            description='Sweet and crunchy carrots.',
            price=Decimal('75.00'),
            quantity=Decimal('5.00'),  # 5 kg in stock
            unit='kg',
            is_available=True
        )

        self.unavailable_product = Product.objects.create(
            seller=self.seller_profile,
            category=self.category,
            name='Out of Season Strawberries',
            price=Decimal('120.00'),
            quantity=Decimal('10.00'),
            unit='kg',
            is_available=False
        )

        self.out_of_stock_product = Product.objects.create(
            seller=self.seller_profile,
            category=self.category,
            name='Fresh Broccoli',
            price=Decimal('90.00'),
            quantity=Decimal('0.00'),  # 0 stock
            unit='kg',
            is_available=True
        )

        # 4. Create Buyer 1
        self.buyer1 = User.objects.create_user(
            email='buyer1@example.com',
            name='Maria Santos',
            password='TestPassword123!',
            role=User.Role.BUYER,
            is_verified=True
        )
        self.buyer1_token = str(RefreshToken.for_user(self.buyer1).access_token)

        # 5. Create Buyer 2
        self.buyer2 = User.objects.create_user(
            email='buyer2@example.com',
            name='Pedro Penduko',
            password='TestPassword123!',
            role=User.Role.BUYER,
            is_verified=True
        )
        self.buyer2_token = str(RefreshToken.for_user(self.buyer2).access_token)

        # Seller Token
        self.seller_token = str(RefreshToken.for_user(self.seller_user).access_token)

    def auth_buyer1(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.buyer1_token}')

    def auth_buyer2(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.buyer2_token}')

    def auth_seller(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.seller_token}')

    # =========================================================================
    # 1. AUTHENTICATION & ROLE RESTRICTIONS
    # =========================================================================

    def test_unauthenticated_cart_access_fails(self):
        """All cart endpoints must reject unauthenticated requests with 401."""
        endpoints = [
            ('GET', '/api/cart/'),
            ('POST', '/api/cart/items/'),
            ('PATCH', '/api/cart/items/1/'),
            ('DELETE', '/api/cart/items/1/'),
            ('DELETE', '/api/cart/clear/'),
        ]
        for method, url in endpoints:
            if method == 'GET':
                response = self.client.get(url)
            elif method == 'POST':
                response = self.client.post(url, {'product_id': self.product1.id, 'quantity': 1})
            elif method == 'PATCH':
                response = self.client.patch(url, {'quantity': 2})
            elif method == 'DELETE':
                response = self.client.delete(url)
            self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED, f"Failed on {method} {url}")

    def test_seller_can_also_buy(self):
        """One account has both sides: a seller can use the cart to buy."""
        self.auth_seller()
        response = self.client.get('/api/cart/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)

    # =========================================================================
    # 2. GET /api/cart/
    # =========================================================================

    def test_get_empty_cart(self):
        """Authenticated buyer retrieves an empty cart successfully."""
        self.auth_buyer1()
        response = self.client.get('/api/cart/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['items'], [])
        self.assertEqual(response.data['total_items'], 0)
        self.assertEqual(response.data['total_unique_items'], 0)
        self.assertEqual(Decimal(str(response.data['subtotal'])), Decimal('0.00'))

    def test_get_populated_cart_with_server_calculated_subtotal(self):
        """Cart subtotal, unit prices, and quantities are calculated from database."""
        self.auth_buyer1()
        # Add 2 kg Tomatoes @ 50 = 100
        self.client.post('/api/cart/items/', {'product_id': self.product1.id, 'quantity': 2})
        # Add 3 kg Carrots @ 75 = 225
        self.client.post('/api/cart/items/', {'product_id': self.product2.id, 'quantity': 3})

        response = self.client.get('/api/cart/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['total_items'], 5)
        self.assertEqual(response.data['total_unique_items'], 2)
        self.assertEqual(Decimal(str(response.data['subtotal'])), Decimal('325.00'))
        self.assertEqual(len(response.data['items']), 2)

    def test_cart_lines_carry_the_farmers_harvest_day_and_condition_note(self):
        """Checkout shows these before the buyer orders fresh goods."""
        import datetime
        self.product1.harvest_date = datetime.date(2026, 12, 10)
        self.product1.condition_note = 'A few small marks on the skin'
        self.product1.save(update_fields=['harvest_date', 'condition_note'])
        self.auth_buyer1()
        self.client.post('/api/cart/items/', {'product_id': self.product1.id, 'quantity': 1})
        line = self.client.get('/api/cart/').data['items'][0]['product']
        self.assertEqual(str(line['harvest_date']), '2026-12-10')
        self.assertEqual(line['condition_note'], 'A few small marks on the skin')

    # =========================================================================
    # 3. POST /api/cart/items/
    # =========================================================================

    def test_add_item_to_cart_success(self):
        """Buyer adds an available product to the cart with valid quantity."""
        self.auth_buyer1()
        response = self.client.post('/api/cart/items/', {
            'product_id': self.product1.id,
            'quantity': 3
        })
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data['quantity'], 3)
        self.assertEqual(Decimal(str(response.data['unit_price'])), Decimal('50.00'))
        self.assertEqual(Decimal(str(response.data['subtotal'])), Decimal('150.00'))
        self.assertEqual(response.data['product']['id'], self.product1.id)
        self.assertEqual(response.data['product']['name'], 'Benguet Fresh Tomatoes')
        self.assertEqual(response.data['product']['seller_name'], "Juan's Organic Farm")

    def test_add_existing_item_increments_quantity(self):
        """Adding the same product increments quantity rather than creating duplicate row."""
        self.auth_buyer1()
        self.client.post('/api/cart/items/', {'product_id': self.product1.id, 'quantity': 2})
        response = self.client.post('/api/cart/items/', {'product_id': self.product1.id, 'quantity': 3})

        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data['quantity'], 5)
        self.assertEqual(Decimal(str(response.data['subtotal'])), Decimal('250.00'))

        # Check DB only has 1 CartItem
        cart = Cart.objects.get(user=self.buyer1)
        self.assertEqual(cart.items.count(), 1)
        self.assertEqual(cart.total_items, 5)

    def test_add_nonexistent_product_fails(self):
        """Adding a non-existent product returns 400 Bad Request."""
        self.auth_buyer1()
        response = self.client.post('/api/cart/items/', {
            'product_id': 99999,
            'quantity': 1
        })
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_add_unavailable_product_fails(self):
        """Adding an unavailable product returns 400 Bad Request."""
        self.auth_buyer1()
        response = self.client.post('/api/cart/items/', {
            'product_id': self.unavailable_product.id,
            'quantity': 1
        })
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_add_out_of_stock_product_fails(self):
        """Adding a product with 0 stock returns 400 Bad Request."""
        self.auth_buyer1()
        response = self.client.post('/api/cart/items/', {
            'product_id': self.out_of_stock_product.id,
            'quantity': 1
        })
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_add_zero_or_negative_quantity_fails(self):
        """Quantity must be > 0."""
        self.auth_buyer1()
        # Zero
        response_zero = self.client.post('/api/cart/items/', {
            'product_id': self.product1.id,
            'quantity': 0
        })
        self.assertEqual(response_zero.status_code, status.HTTP_400_BAD_REQUEST)

        # Negative
        response_neg = self.client.post('/api/cart/items/', {
            'product_id': self.product1.id,
            'quantity': -5
        })
        self.assertEqual(response_neg.status_code, status.HTTP_400_BAD_REQUEST)

    def test_add_quantity_exceeding_stock_fails(self):
        """Adding more quantity than available in stock returns 400 Bad Request."""
        self.auth_buyer1()
        # product2 stock is 5.00. Requesting 6 fails.
        response = self.client.post('/api/cart/items/', {
            'product_id': self.product2.id,
            'quantity': 6
        })
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

        # Add 4 (succeeds), then add 2 more (total 6 > 5 stock, fails)
        res1 = self.client.post('/api/cart/items/', {'product_id': self.product2.id, 'quantity': 4})
        self.assertEqual(res1.status_code, status.HTTP_201_CREATED)

        res2 = self.client.post('/api/cart/items/', {'product_id': self.product2.id, 'quantity': 2})
        self.assertEqual(res2.status_code, status.HTTP_400_BAD_REQUEST)

    def test_client_price_subtotal_and_stock_are_ignored(self):
        """Client-provided prices/subtotals are completely ignored in favor of DB values."""
        self.auth_buyer1()
        response = self.client.post('/api/cart/items/', {
            'product_id': self.product1.id,
            'quantity': 2,
            'price': '1.00',
            'unit_price': '1.00',
            'subtotal': '2.00',
            'stock': 9999
        })
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        # Server must use actual product price (50.00), so subtotal must be 100.00, not 2.00!
        self.assertEqual(Decimal(str(response.data['unit_price'])), Decimal('50.00'))
        self.assertEqual(Decimal(str(response.data['subtotal'])), Decimal('100.00'))

    # =========================================================================
    # 4. PATCH /api/cart/items/{id}/
    # =========================================================================

    def test_patch_cart_item_quantity_success(self):
        """Buyer updates quantity of an item within available stock."""
        self.auth_buyer1()
        res_create = self.client.post('/api/cart/items/', {'product_id': self.product1.id, 'quantity': 2})
        item_id = res_create.data['id']

        response = self.client.patch(f'/api/cart/items/{item_id}/', {'quantity': 4})
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['quantity'], 4)
        self.assertEqual(Decimal(str(response.data['subtotal'])), Decimal('200.00'))

    def test_patch_cart_item_exceeding_stock_fails(self):
        """Updating item quantity above product stock returns 400 Bad Request."""
        self.auth_buyer1()
        res_create = self.client.post('/api/cart/items/', {'product_id': self.product2.id, 'quantity': 2})
        item_id = res_create.data['id']

        # product2 stock is 5
        response = self.client.patch(f'/api/cart/items/{item_id}/', {'quantity': 10})
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_patch_cart_item_zero_or_negative_quantity_fails(self):
        """Updating item quantity to 0 or negative returns 400 Bad Request."""
        self.auth_buyer1()
        res_create = self.client.post('/api/cart/items/', {'product_id': self.product1.id, 'quantity': 2})
        item_id = res_create.data['id']

        response_zero = self.client.patch(f'/api/cart/items/{item_id}/', {'quantity': 0})
        self.assertEqual(response_zero.status_code, status.HTTP_400_BAD_REQUEST)

        response_neg = self.client.patch(f'/api/cart/items/{item_id}/', {'quantity': -1})
        self.assertEqual(response_neg.status_code, status.HTTP_400_BAD_REQUEST)

    def test_patch_other_users_cart_item_fails(self):
        """Buyer cannot update another buyer's cart item."""
        self.auth_buyer1()
        res_create = self.client.post('/api/cart/items/', {'product_id': self.product1.id, 'quantity': 2})
        item_id = res_create.data['id']

        # Buyer 2 attempts to patch Buyer 1's cart item
        self.auth_buyer2()
        response = self.client.patch(f'/api/cart/items/{item_id}/', {'quantity': 3})
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

    # =========================================================================
    # 5. DELETE /api/cart/items/{id}/
    # =========================================================================

    def test_delete_cart_item_success(self):
        """Buyer deletes an item from their cart."""
        self.auth_buyer1()
        res_create = self.client.post('/api/cart/items/', {'product_id': self.product1.id, 'quantity': 2})
        item_id = res_create.data['id']

        response = self.client.delete(f'/api/cart/items/{item_id}/')
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)

        # Verify item no longer exists in DB
        self.assertFalse(CartItem.objects.filter(id=item_id).exists())

    def test_delete_other_users_cart_item_fails(self):
        """Buyer cannot delete another buyer's cart item."""
        self.auth_buyer1()
        res_create = self.client.post('/api/cart/items/', {'product_id': self.product1.id, 'quantity': 2})
        item_id = res_create.data['id']

        # Buyer 2 attempts to delete Buyer 1's cart item
        self.auth_buyer2()
        response = self.client.delete(f'/api/cart/items/{item_id}/')
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

        # Item must still exist
        self.assertTrue(CartItem.objects.filter(id=item_id).exists())

    # =========================================================================
    # 6. DELETE /api/cart/clear/
    # =========================================================================

    def test_clear_cart_success(self):
        """Buyer clears all items from their cart."""
        self.auth_buyer1()
        self.client.post('/api/cart/items/', {'product_id': self.product1.id, 'quantity': 2})
        self.client.post('/api/cart/items/', {'product_id': self.product2.id, 'quantity': 1})

        cart = Cart.objects.get(user=self.buyer1)
        self.assertEqual(cart.items.count(), 2)

        response = self.client.delete('/api/cart/clear/')
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)

        # Verify cart items are cleared
        self.assertEqual(cart.items.count(), 0)

        # Verify GET /api/cart/ is now empty
        res_get = self.client.get('/api/cart/')
        self.assertEqual(res_get.data['total_items'], 0)
        self.assertEqual(res_get.data['items'], [])
