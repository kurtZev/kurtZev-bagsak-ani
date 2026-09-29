from decimal import Decimal
from django.contrib.auth import get_user_model
from rest_framework.test import APITestCase
from rest_framework import status

from accounts.models import User
from sellers.models import SellerProfile
from .models import Category, Product

UserModel = get_user_model()


class CategoryAPITests(APITestCase):
    def setUp(self):
        self.admin = UserModel.objects.create_superuser(
            email="admin_cat@example.com",
            name="Admin User",
            password="StrongPassword123!"
        )
        admin_login = self.client.post('/api/auth/login/', {
            "email": "admin_cat@example.com",
            "password": "StrongPassword123!"
        }, format='json')
        self.admin_token = admin_login.data['access']

        self.buyer = UserModel.objects.create_user(
            is_verified=True,
            email="buyer_cat@example.com",
            name="Buyer User",
            password="StrongPassword123!",
            role=User.Role.BUYER
        )
        buyer_login = self.client.post('/api/auth/login/', {
            "email": "buyer_cat@example.com",
            "password": "StrongPassword123!"
        }, format='json')
        self.buyer_token = buyer_login.data['access']

        self.vegetables = Category.objects.create(
            name="Vegetables",
            description="Fresh organic vegetables"
        )
        self.fruits = Category.objects.create(
            name="Fruits",
            description="Fresh local fruits"
        )

    def test_public_can_list_categories(self):
        response = self.client.get('/api/categories/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(len(response.data), 2)

    def test_public_can_retrieve_category_detail(self):
        response = self.client.get(f'/api/categories/{self.vegetables.id}/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['name'], "Vegetables")

    def test_admin_can_create_category(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.admin_token}')
        payload = {"name": "Root Crops", "description": "Carrots, potatoes, sweet potatoes"}
        response = self.client.post('/api/categories/', payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data['name'], "Root Crops")

    def test_buyer_cannot_create_category(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.buyer_token}')
        payload = {"name": "Grains", "description": "Rice and corn"}
        response = self.client.post('/api/categories/', payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)


class ProductAPITests(APITestCase):
    def setUp(self):
        # 1. Setup Seller 1 (Benguet Farm)
        self.seller1_user = UserModel.objects.create_user(
            is_verified=True,
            email="seller1@example.com",
            name="Seller One",
            password="StrongPassword123!",
            role=User.Role.SELLER
        )
        self.seller1_profile = SellerProfile.objects.create(
            user=self.seller1_user,
            shop_name="Benguet Highland Farm",
            status=SellerProfile.Status.APPROVED
        )
        s1_login = self.client.post('/api/auth/login/', {
            "email": "seller1@example.com",
            "password": "StrongPassword123!"
        }, format='json')
        self.seller1_token = s1_login.data['access']

        # 2. Setup Seller 2 (Sagada Organics)
        self.seller2_user = UserModel.objects.create_user(
            is_verified=True,
            email="seller2@example.com",
            name="Seller Two",
            password="StrongPassword123!",
            role=User.Role.SELLER
        )
        self.seller2_profile = SellerProfile.objects.create(
            user=self.seller2_user,
            shop_name="Sagada Organics",
            status=SellerProfile.Status.APPROVED
        )
        s2_login = self.client.post('/api/auth/login/', {
            "email": "seller2@example.com",
            "password": "StrongPassword123!"
        }, format='json')
        self.seller2_token = s2_login.data['access']

        # 3. Setup Buyer
        self.buyer_user = UserModel.objects.create_user(
            is_verified=True,
            email="buyer@example.com",
            name="Buyer User",
            password="StrongPassword123!",
            role=User.Role.BUYER
        )
        b_login = self.client.post('/api/auth/login/', {
            "email": "buyer@example.com",
            "password": "StrongPassword123!"
        }, format='json')
        self.buyer_token = b_login.data['access']

        # 4. Setup Categories
        self.cat_veg = Category.objects.create(name="Vegetables")
        self.cat_fruits = Category.objects.create(name="Fruits")

        # 5. Setup Initial Products
        self.prod_tomato = Product.objects.create(
            seller=self.seller1_profile,
            category=self.cat_veg,
            name="Highland Fresh Tomato",
            description="Red and ripe Benguet tomatoes",
            price=Decimal("45.00"),
            quantity=Decimal("100"),
            unit="kg",
            is_available=True
        )
        self.prod_strawberry = Product.objects.create(
            seller=self.seller1_profile,
            category=self.cat_fruits,
            name="La Trinidad Sweet Strawberry",
            description="Freshly picked sweet strawberries",
            price=Decimal("180.00"),
            quantity=Decimal("50"),
            unit="box",
            is_available=True
        )
        self.prod_lettuce = Product.objects.create(
            seller=self.seller2_profile,
            category=self.cat_veg,
            name="Crisp Green Ice Lettuce",
            description="Organic crispy salad greens",
            price=Decimal("80.00"),
            quantity=Decimal("30"),
            unit="kg",
            is_available=True
        )

    def test_product_listing_public(self):
        response = self.client.get('/api/products/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        # Paginated: count is the full match set, results is the first page.
        self.assertEqual(response.data['count'], 3)
        self.assertEqual(len(response.data['results']), 3)

    def test_product_detail_public(self):
        response = self.client.get(f'/api/products/{self.prod_tomato.id}/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['name'], "Highland Fresh Tomato")
        self.assertEqual(response.data['seller']['shop_name'], "Benguet Highland Farm")
        self.assertEqual(response.data['category']['name'], "Vegetables")

    def test_seller_product_creation(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.seller1_token}')
        payload = {
            "name": "Baguio Broccoli",
            "description": "Crispy green broccoli heads",
            "price": "120.00",
            "quantity": "40",
            "unit": "kg",
            "category_id": self.cat_veg.id
        }
        response = self.client.post('/api/products/', payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data['name'], "Baguio Broccoli")
        self.assertEqual(response.data['seller']['shop_name'], "Benguet Highland Farm")

    def test_seller_editing_own_product(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.seller1_token}')
        payload = {
            "price": "50.00",
            "quantity": "90"
        }
        response = self.client.patch(f'/api/products/{self.prod_tomato.id}/', payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(Decimal(str(response.data['price'])), Decimal("50.00"))

        self.prod_tomato.refresh_from_db()
        self.assertEqual(self.prod_tomato.price, Decimal("50.00"))

    def test_seller_cannot_edit_another_sellers_product(self):
        # Seller 2 tries to edit Seller 1's tomato
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.seller2_token}')
        payload = {"price": "10.00"}
        response = self.client.patch(f'/api/products/{self.prod_tomato.id}/', payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

        # Verify price did not change
        self.prod_tomato.refresh_from_db()
        self.assertEqual(self.prod_tomato.price, Decimal("45.00"))

    def test_seller_cannot_delete_another_sellers_product(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.seller2_token}')
        response = self.client.delete(f'/api/products/{self.prod_tomato.id}/')
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertTrue(Product.objects.filter(id=self.prod_tomato.id).exists())

    def test_seller_can_delete_own_product(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.seller1_token}')
        response = self.client.delete(f'/api/products/{self.prod_tomato.id}/')
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)
        self.assertFalse(Product.objects.filter(id=self.prod_tomato.id).exists())

    def test_buyer_cannot_create_products(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.buyer_token}')
        payload = {
            "name": "Unauthorized Produce",
            "price": "99.00",
            "quantity": "10",
            "unit": "kg"
        }
        response = self.client.post('/api/products/', payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

    def test_product_search(self):
        response = self.client.get('/api/products/?search=tomato')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['count'], 1)
        self.assertEqual(response.data['results'][0]['name'], "Highland Fresh Tomato")

    def test_category_filtering(self):
        response = self.client.get(f'/api/products/?category={self.cat_fruits.id}')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['count'], 1)
        self.assertEqual(response.data['results'][0]['name'], "La Trinidad Sweet Strawberry")

    def test_seller_filtering(self):
        response = self.client.get(f'/api/products/?seller={self.seller2_profile.id}')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['count'], 1)
        self.assertEqual(response.data['results'][0]['name'], "Crisp Green Ice Lettuce")

    def test_price_filtering(self):
        # min_price=50 and max_price=100 should match lettuce (80.00)
        response = self.client.get('/api/products/?min_price=50&max_price=100')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['count'], 1)
        self.assertEqual(response.data['results'][0]['name'], "Crisp Green Ice Lettuce")

    def test_seller_products_endpoint_returns_seller_products(self):
        response = self.client.get(f'/api/sellers/{self.seller1_profile.id}/products/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['count'], 2)
        product_names = [p['name'] for p in response.data['products']]
        self.assertIn("Highland Fresh Tomato", product_names)
        self.assertIn("La Trinidad Sweet Strawberry", product_names)
