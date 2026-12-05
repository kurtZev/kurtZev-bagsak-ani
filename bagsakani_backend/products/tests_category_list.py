from decimal import Decimal
from io import StringIO

from django.contrib.auth import get_user_model
from django.core.management import call_command
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.models import User
from sellers.models import SellerProfile
from .categories import SELLER_CATEGORY_CHOICES
from .models import Category, Product

UserModel = get_user_model()


class CategoryListCompletenessTests(APITestCase):
    """The Categories page must list every category, even ones with no products."""

    def _seller(self, email, shop_name, produce_type=''):
        user = UserModel.objects.create_user(
            is_verified=True,
            email=email, name=shop_name, password='StrongPassword123!', role=User.Role.SELLER
        )
        return SellerProfile.objects.create(
            user=user, shop_name=shop_name, produce_type=produce_type,
            status=SellerProfile.Status.APPROVED,
        )

    def _login(self, email):
        response = self.client.post('/api/auth/login/', {
            'email': email, 'password': 'StrongPassword123!'
        }, format='json')
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {response.data['access']}")

    def setUp(self):
        self.seller = self._seller('cat_seller@example.com', 'Nuevo Farm')
        self.categories = [
            Category.objects.create(name=name)
            for name in ['Vegetables', 'Fruits', 'Fish', 'Meat', 'Grains']
        ]
        self.vegetables = self.categories[0]
        for i in range(3):
            Product.objects.create(
                seller=self.seller, category=self.vegetables, name=f'Tomato {i}',
                price=Decimal('40.00'), quantity=Decimal('10'), is_available=True,
            )

    def _names(self, response):
        return [c['name'] for c in response.data]

    def test_lists_all_categories_including_those_without_products(self):
        response = self.client.get('/api/categories/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIsInstance(response.data, list)
        self.assertCountEqual(self._names(response), ['Vegetables', 'Fruits', 'Fish', 'Meat', 'Grains'])

    def test_list_is_stable_across_reloads(self):
        first = self._names(self.client.get('/api/categories/'))
        second = self._names(self.client.get('/api/categories/'))
        self.assertEqual(first, second)
        self.assertEqual(len(first), 5)

    def test_category_with_products_returns_them(self):
        response = self.client.get(f'/api/products/?category={self.vegetables.id}')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['count'], 3)
        self.assertEqual(len(response.data['results']), 3)

    def test_empty_category_returns_empty_product_list(self):
        fish = Category.objects.get(name='Fish')
        response = self.client.get(f'/api/products/?category={fish.id}')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['count'], 0)
        self.assertEqual(response.data['results'], [])

    def test_category_created_by_seller_is_listed_without_products(self):
        self._login('cat_seller@example.com')
        created = self.client.post('/api/categories/', {'name': 'Seaweed'}, format='json')
        self.assertEqual(created.status_code, status.HTTP_201_CREATED)

        self.client.credentials()
        self.assertIn('Seaweed', self._names(self.client.get('/api/categories/')))

    def test_categories_from_multiple_sellers_are_all_listed(self):
        other = self._seller('cat_seller2@example.com', 'Passi Farm')
        Product.objects.create(
            seller=other, category=Category.objects.get(name='Fruits'), name='Mango',
            price=Decimal('80.00'), quantity=Decimal('5'), is_available=True,
        )
        self.assertEqual(len(self.client.get('/api/categories/').data), 5)

    def test_seller_produce_type_is_listed_as_category(self):
        self._seller('cat_seller3@example.com', 'Corn Farm', produce_type='Corn')
        self._seller('cat_seller4@example.com', 'Fish Farm', produce_type='fish')

        names = self._names(self.client.get('/api/categories/'))
        self.assertIn('Corn', names)
        # Matched case-insensitively to the existing "Fish" — no duplicate.
        self.assertEqual([n.lower() for n in names].count('fish'), 1)

    def test_seed_categories_adds_every_choice_without_duplicates(self):
        Category.objects.create(name='fruits and more')
        Category.objects.filter(name='Vegetables').update(name='vegetables')

        call_command('seed_categories', stdout=StringIO())
        call_command('seed_categories', stdout=StringIO())

        names = self._names(self.client.get('/api/categories/'))
        lowered = [n.lower() for n in names]
        for choice in SELLER_CATEGORY_CHOICES:
            self.assertEqual(lowered.count(choice.lower()), 1, choice)
        # Pre-existing rows are kept as they were.
        self.assertIn('vegetables', names)
        self.assertIn('Fish', names)
        self.assertEqual(len(names), len(set(lowered)))
