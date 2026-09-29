from django.contrib.auth import get_user_model
from rest_framework.test import APITestCase
from rest_framework import status

from accounts.models import User
from accounts.permissions import IsSeller
from .models import SellerProfile

UserModel = get_user_model()


class SellerRegistrationAPITests(APITestCase):
    def setUp(self):
        self.register_url = '/api/sellers/register/'
        self.buyer = UserModel.objects.create_user(
            is_verified=True,
            email="buyer_applicant@example.com",
            name="Buyer Applicant",
            password="StrongPassword123!",
            role=User.Role.BUYER
        )
        login_res = self.client.post('/api/auth/login/', {
            "email": "buyer_applicant@example.com",
            "password": "StrongPassword123!"
        }, format='json')
        self.buyer_token = login_res.data['access']

        self.valid_payload = {
            "shop_name": "Benguet Fresh Harvest",
            "description": "Direct fresh produce from Benguet farmers.",
            "phone": "09181234567",
            "address": "La Trinidad, Benguet"
        }

    def test_authenticated_buyer_can_apply(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.buyer_token}')
        response = self.client.post(self.register_url, self.valid_payload, format='json')

        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data['seller']['shop_name'], "Benguet Fresh Harvest")
        self.assertEqual(response.data['seller']['status'], "PENDING")

        # Verify database record
        profile = SellerProfile.objects.get(user=self.buyer)
        self.assertEqual(profile.status, SellerProfile.Status.PENDING)
        self.assertEqual(profile.shop_name, "Benguet Fresh Harvest")

        # Verify user role is NOT changed to SELLER before admin approval
        self.buyer.refresh_from_db()
        self.assertEqual(self.buyer.role, User.Role.BUYER)

    def test_unauthenticated_user_cannot_apply(self):
        self.client.credentials()  # No token
        response = self.client.post(self.register_url, self.valid_payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)

    def test_duplicate_application_blocked(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.buyer_token}')
        # First submission
        res1 = self.client.post(self.register_url, self.valid_payload, format='json')
        self.assertEqual(res1.status_code, status.HTTP_201_CREATED)

        # Second submission
        res2 = self.client.post(self.register_url, self.valid_payload, format='json')
        self.assertEqual(res2.status_code, status.HTTP_400_BAD_REQUEST)

    def test_already_approved_seller_cannot_apply_again(self):
        # Create an already approved seller profile
        SellerProfile.objects.create(
            user=self.buyer,
            shop_name="Existing Shop",
            status=SellerProfile.Status.APPROVED
        )
        self.buyer.role = User.Role.SELLER
        self.buyer.save()

        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.buyer_token}')
        response = self.client.post(self.register_url, self.valid_payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_invalid_shop_name_fails(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.buyer_token}')
        payload = self.valid_payload.copy()
        payload["shop_name"] = " "
        response = self.client.post(self.register_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("shop_name", response.data)

    def test_invalid_phone_fails(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.buyer_token}')
        payload = self.valid_payload.copy()
        payload["phone"] = "not_a_valid_phone"
        response = self.client.post(self.register_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("phone", response.data)


class AdminSellerApprovalAPITests(APITestCase):
    def setUp(self):
        self.admin = UserModel.objects.create_superuser(
            email="admin_seller_test@example.com",
            name="Admin User",
            password="StrongPassword123!"
        )
        admin_login = self.client.post('/api/auth/login/', {
            "email": "admin_seller_test@example.com",
            "password": "StrongPassword123!"
        }, format='json')
        self.admin_token = admin_login.data['access']

        self.buyer = UserModel.objects.create_user(
            is_verified=True,
            email="applicant@example.com",
            name="Applicant User",
            password="StrongPassword123!",
            role=User.Role.BUYER
        )
        buyer_login = self.client.post('/api/auth/login/', {
            "email": "applicant@example.com",
            "password": "StrongPassword123!"
        }, format='json')
        self.buyer_token = buyer_login.data['access']

        self.profile = SellerProfile.objects.create(
            user=self.buyer,
            shop_name="Organic Veggies Hub",
            description="Organic highland vegetables",
            phone="09191234567",
            address="Benguet",
            status=SellerProfile.Status.PENDING
        )

    def test_non_admin_cannot_access_seller_applications_or_approve(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.buyer_token}')
        res_list = self.client.get('/api/sellers/applications/')
        self.assertEqual(res_list.status_code, status.HTTP_403_FORBIDDEN)

        res_approve = self.client.post(f'/api/sellers/{self.profile.id}/approve/')
        self.assertEqual(res_approve.status_code, status.HTTP_403_FORBIDDEN)

    def test_admin_can_view_applications_list(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.admin_token}')
        response = self.client.get('/api/sellers/applications/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(len(response.data), 1)
        self.assertEqual(response.data[0]['shop_name'], "Organic Veggies Hub")

    def test_admin_approval_promotes_user_and_approves_seller_profile(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.admin_token}')
        response = self.client.post(f'/api/sellers/{self.profile.id}/approve/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['seller']['status'], "APPROVED")

        # Verify profile is APPROVED
        self.profile.refresh_from_db()
        self.assertEqual(self.profile.status, SellerProfile.Status.APPROVED)

        # Verify user role is promoted to SELLER
        self.buyer.refresh_from_db()
        self.assertEqual(self.buyer.role, User.Role.SELLER)

    def test_admin_rejection_marks_profile_rejected_and_keeps_buyer_role(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.admin_token}')
        payload = {"reason": "Incomplete address and identification documents."}
        response = self.client.post(f'/api/sellers/{self.profile.id}/reject/', payload, format='json')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['seller']['status'], "REJECTED")

        # Verify profile is REJECTED
        self.profile.refresh_from_db()
        self.assertEqual(self.profile.status, SellerProfile.Status.REJECTED)
        self.assertEqual(self.profile.rejection_reason, "Incomplete address and identification documents.")

        # Verify user role remains BUYER
        self.buyer.refresh_from_db()
        self.assertEqual(self.buyer.role, User.Role.BUYER)


class SellerShopBrowsingAPITests(APITestCase):
    def setUp(self):
        self.seller_user = UserModel.objects.create_user(
            is_verified=True,
            email="approved_seller@example.com",
            name="Approved Seller",
            password="StrongPassword123!",
            role=User.Role.SELLER
        )
        self.approved_shop = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name="Cordillera Greens",
            description="Fresh vegetables from Cordillera",
            phone="09171234567",
            address="Baguio City",
            status=SellerProfile.Status.APPROVED
        )

        self.pending_user = UserModel.objects.create_user(
            is_verified=True,
            email="pending_seller@example.com",
            name="Pending Seller",
            password="StrongPassword123!",
            role=User.Role.BUYER
        )
        self.pending_shop = SellerProfile.objects.create(
            user=self.pending_user,
            shop_name="Pending Shop",
            status=SellerProfile.Status.PENDING
        )

    def test_public_seller_list_returns_only_approved_shops(self):
        response = self.client.get('/api/sellers/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(len(response.data), 1)
        self.assertEqual(response.data[0]['shop_name'], "Cordillera Greens")

    def test_public_seller_detail_returns_approved_shop(self):
        response = self.client.get(f'/api/sellers/{self.approved_shop.id}/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['shop_name'], "Cordillera Greens")

    def test_public_seller_detail_hides_pending_shop_from_anonymous_users(self):
        response = self.client.get(f'/api/sellers/{self.pending_shop.id}/')
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

    def test_seller_products_endpoint_returns_empty_list(self):
        response = self.client.get(f'/api/sellers/{self.approved_shop.id}/products/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['products'], [])
        self.assertEqual(response.data['seller_id'], self.approved_shop.id)


class SellerPermissionsAndSelfProfileAPITests(APITestCase):
    def setUp(self):
        self.seller_user = UserModel.objects.create_user(
            is_verified=True,
            email="seller_me@example.com",
            name="Seller Me",
            password="StrongPassword123!",
            role=User.Role.SELLER
        )
        self.profile = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name="My Farmer Shop",
            description="My description",
            phone="09181112233",
            address="Atok, Benguet",
            status=SellerProfile.Status.APPROVED
        )
        login_res = self.client.post('/api/auth/login/', {
            "email": "seller_me@example.com",
            "password": "StrongPassword123!"
        }, format='json')
        self.seller_token = login_res.data['access']

    def test_seller_can_view_own_profile(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.seller_token}')
        response = self.client.get('/api/sellers/me/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['shop_name'], "My Farmer Shop")
        self.assertEqual(response.data['status'], "APPROVED")

    def test_seller_can_update_own_shop_details(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.seller_token}')
        payload = {
            "shop_name": "My Updated Farmer Shop",
            "description": "Updated farm fresh description"
        }
        response = self.client.patch('/api/sellers/me/', payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['shop_name'], "My Updated Farmer Shop")
        self.assertEqual(response.data['description'], "Updated farm fresh description")

    def test_is_seller_permission_evaluation(self):
        permission = IsSeller()
        from rest_framework.test import APIRequestFactory
        factory = APIRequestFactory()
        request = factory.get('/dummy/')
        request.user = self.seller_user
        self.assertTrue(permission.has_permission(request, None))
