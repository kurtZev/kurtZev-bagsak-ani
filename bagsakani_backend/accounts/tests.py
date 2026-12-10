from django.test import TestCase, override_settings
from django.core import mail
from django.contrib.auth import get_user_model
from rest_framework.test import APITestCase, APIRequestFactory
from rest_framework import status
from rest_framework.views import APIView
from rest_framework.response import Response

from .models import User
from .permissions import IsBuyer, IsSeller, IsAdminRole, IsBuyerOrSeller, IsSelfOrAdmin
from .tokens import email_verification_token_generator, password_reset_token_generator
from .verification_fixtures import last_emailed_code, registration_proof

UserModel = get_user_model()


class MockBuyerView(APIView):
    permission_classes = [IsBuyer]

    def get(self, request):
        return Response({"message": "buyer allowed"})


class MockSellerView(APIView):
    permission_classes = [IsSeller]

    def get(self, request):
        return Response({"message": "seller allowed"})


class MockAdminView(APIView):
    permission_classes = [IsAdminRole]

    def get(self, request):
        return Response({"message": "admin allowed"})


class RegistrationTests(APITestCase):
    def setUp(self):
        self.register_url = '/api/auth/register/'
        self.valid_payload = {
            "name": "Juan Dela Cruz",
            "email": "juan@example.com",
            "password": "StrongPassword123!",
            "password_confirm": "StrongPassword123!",
            "phone": "09123456789",
            "role": "BUYER",
            "birth_date": "1990-05-17",
            "email_verification_token": registration_proof(self.client, "juan@example.com"),
        }

    def payload_for(self, email, **changes):
        """The valid payload for another address, with its own email proof."""
        return {
            **self.valid_payload,
            "email": email,
            "email_verification_token": registration_proof(self.client, email),
            **changes,
        }

    def test_successful_buyer_registration_is_verified(self):
        response = self.client.post(self.register_url, self.valid_payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data['user']['email'], "juan@example.com")
        self.assertEqual(response.data['user']['name'], "Juan Dela Cruz")
        self.assertEqual(response.data['user']['role'], User.Role.BUYER)
        # The email was proven by code before the account existed.
        self.assertTrue(response.data['user']['is_verified'])

        # Only the code email; nothing more to verify afterwards.
        self.assertEqual(len(mail.outbox), 1)
        self.assertEqual(mail.outbox[0].to, ["juan@example.com"])

        user = UserModel.objects.get(email="juan@example.com")
        self.assertTrue(user.check_password("StrongPassword123!"))
        self.assertFalse(user.password == "StrongPassword123!")

    def test_registration_with_seller_role(self):
        payload = self.payload_for("seller@example.com", role="SELLER")
        response = self.client.post(self.register_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data['user']['role'], User.Role.SELLER)

    def test_registration_cannot_choose_admin_role(self):
        payload = self.valid_payload.copy()
        payload["email"] = "admin_hacker@example.com"
        payload["role"] = "ADMIN"
        response = self.client.post(self.register_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("role", response.data)
        self.assertFalse(UserModel.objects.filter(email="admin_hacker@example.com").exists())

    def test_registration_without_role_creates_a_buyer(self):
        # Owner 2026-12-10: sign-up no longer asks Buyer or Seller.
        for n, payload in enumerate([
            {k: v for k, v in self.payload_for("norole0@example.com").items() if k != "role"},
            {**self.payload_for("norole1@example.com"), "role": ""},
            {**self.payload_for("norole2@example.com"), "role": "   "},
        ]):
            response = self.client.post(self.register_url, payload, format='json')
            self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
            self.assertEqual(UserModel.objects.get(email=f"norole{n}@example.com").role, User.Role.BUYER)

    def test_registration_with_unknown_role_is_rejected(self):
        for bad in ["SUPERUSER", "staff", "farmer", "ADMIN"]:
            payload = self.valid_payload.copy()
            payload["role"] = bad
            response = self.client.post(self.register_url, payload, format='json')
            self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST, bad)
            self.assertIn("role", response.data)
        self.assertFalse(UserModel.objects.filter(email="juan@example.com").exists())

    def test_registration_role_is_case_insensitive(self):
        for n, (sent, stored) in enumerate([("buyer", User.Role.BUYER), ("Seller", User.Role.SELLER)]):
            payload = self.payload_for(f"case{n}@example.com", role=sent)
            response = self.client.post(self.register_url, payload, format='json')
            self.assertEqual(response.status_code, status.HTTP_201_CREATED)
            self.assertEqual(UserModel.objects.get(email=f"case{n}@example.com").role, stored)

    def test_seller_registration_creates_no_seller_profile_or_capabilities(self):
        """Choosing Seller sets the account type only; selling still needs an
        approved seller application, so no empty shop is created."""
        payload = self.valid_payload.copy()
        payload["role"] = "SELLER"
        response = self.client.post(self.register_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        user = response.data["user"]
        self.assertEqual(user["role"], "SELLER")
        self.assertFalse(user["is_seller"])
        self.assertFalse(user["has_seller_profile"])
        self.assertEqual(user["seller_status"], "NONE")
        self.assertIsNone(user["seller_profile"])

    def test_duplicate_email_registration_fails(self):
        self.client.post(self.register_url, self.valid_payload, format='json')
        response = self.client.post(self.register_url, self.valid_payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("email", response.data)
        self.assertEqual(UserModel.objects.filter(email__iexact="juan@example.com").count(), 1)

    def test_invalid_email_format_fails(self):
        payload = self.valid_payload.copy()
        payload["email"] = "not-a-valid-email"
        response = self.client.post(self.register_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("email", response.data)

    def test_missing_required_fields_fails(self):
        response = self.client.post(self.register_url, {}, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("name", response.data)
        self.assertIn("email", response.data)
        self.assertIn("password", response.data)
        self.assertNotIn("role", response.data)

    def test_under_18_cannot_register(self):
        from datetime import date, timedelta
        today = date.today()
        # One day short of 18.
        minor = (today.replace(year=today.year - 18) + timedelta(days=1)).isoformat()
        payload = {**self.valid_payload, 'birth_date': minor}
        response = self.client.post(self.register_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(response.data['error_code'], 'UNDERAGE')
        self.assertFalse(User.objects.filter(email='juan@example.com').exists())

    def test_turning_18_today_can_register(self):
        from datetime import date
        today = date.today()
        try:
            birthday = today.replace(year=today.year - 18)
        except ValueError:  # 29 February
            birthday = today.replace(year=today.year - 18, day=28)
        payload = {**self.valid_payload, 'birth_date': birthday.isoformat()}
        response = self.client.post(self.register_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        self.assertEqual(User.objects.get(email='juan@example.com').birth_date, birthday)

    def test_a_sent_birth_date_must_be_real(self):
        for value in ('not-a-date', '2999-01-01', '1800-01-01'):
            payload = {**self.valid_payload, 'birth_date': value}
            response = self.client.post(self.register_url, payload, format='json')
            self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST, value)
            self.assertIn('birth_date', response.data, value)

    def test_without_birth_date_the_18_plus_confirmation_is_needed(self):
        # Owner 2026-12-10: no date of birth at sign-up; the app sends
        # adult_confirmed after "By continuing, you confirm you are 18 or older".
        for value in (None, ''):
            payload = {k: v for k, v in self.valid_payload.items() if k != 'birth_date'}
            if value is not None:
                payload['birth_date'] = value
            response = self.client.post(self.register_url, payload, format='json')
            self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST, value)
            self.assertIn('adult_confirmed', response.data, value)
            self.assertFalse(User.objects.filter(email='juan@example.com').exists())

    def test_adult_confirmed_without_birth_date_or_role_creates_a_buyer(self):
        payload = {k: v for k, v in self.valid_payload.items() if k not in ('birth_date', 'role')}
        payload['adult_confirmed'] = True
        response = self.client.post(self.register_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        user = User.objects.get(email='juan@example.com')
        self.assertEqual(user.role, User.Role.BUYER)
        self.assertIsNone(user.birth_date)

    def test_adult_confirmed_false_is_not_a_confirmation(self):
        payload = {k: v for k, v in self.valid_payload.items() if k != 'birth_date'}
        payload['adult_confirmed'] = False
        response = self.client.post(self.register_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('adult_confirmed', response.data)

    def test_mismatched_password_confirmation_fails(self):
        payload = self.valid_payload.copy()
        payload["password_confirm"] = "DifferentPassword123!"
        response = self.client.post(self.register_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("password_confirm", response.data)

    def test_weak_password_fails(self):
        payload = self.valid_payload.copy()
        payload["password"] = "123"
        payload["password_confirm"] = "123"
        response = self.client.post(self.register_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("password", response.data)

    def test_invalid_phone_number_fails(self):
        payload = self.valid_payload.copy()
        payload["phone"] = "invalid_phone_number"
        response = self.client.post(self.register_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("phone", response.data)


class EmailVerificationTests(APITestCase):
    def setUp(self):
        self.verify_url = '/api/auth/verify-email/'
        self.resend_url = '/api/auth/resend-verification/'
        self.user = UserModel.objects.create_user(
            email="verify_test@example.com",
            name="Verify Test",
            password="StrongPassword123!",
            is_verified=False
        )

    def test_successful_email_verification(self):
        token = email_verification_token_generator.make_token(self.user)
        response = self.client.post(self.verify_url, {"token": token}, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertTrue(response.data['user']['is_verified'])

        self.user.refresh_from_db()
        self.assertTrue(self.user.is_verified)

    def test_verification_with_invalid_token(self):
        response = self.client.post(self.verify_url, {"token": "invalid.tampered.token"}, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("token", response.data)

    @override_settings(EMAIL_VERIFICATION_TOKEN_LIFETIME=-1)
    def test_verification_with_expired_token(self):
        token = email_verification_token_generator.make_token(self.user)
        response = self.client.post(self.verify_url, {"token": token}, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("token", response.data)

    def test_resend_verification_email_for_unverified_user(self):
        response = self.client.post(self.resend_url, {"email": "verify_test@example.com"}, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(len(mail.outbox), 1)
        self.assertIn("verification code", mail.outbox[0].subject)

        response = self.client.post(
            self.verify_url,
            {"email": "verify_test@example.com", "code": last_emailed_code("verify_test@example.com")},
            format='json',
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.user.refresh_from_db()
        self.assertTrue(self.user.is_verified)

    def test_resend_verification_email_for_already_verified_user(self):
        self.user.is_verified = True
        self.user.save()
        response = self.client.post(self.resend_url, {"email": "verify_test@example.com"}, format='json')
        # Same response as an unknown email, so the endpoint does not reveal
        # that this address is registered.
        ghost = self.client.post(self.resend_url, {"email": "ghost@example.com"}, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data, ghost.data)
        self.assertEqual(len(mail.outbox), 0)

    def test_resend_verification_for_nonexistent_email_does_not_reveal_existence(self):
        response = self.client.post(self.resend_url, {"email": "ghost@example.com"}, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(len(mail.outbox), 0)


class PasswordResetTests(APITestCase):
    def setUp(self):
        self.forgot_url = '/api/auth/password/forgot/'
        self.reset_url = '/api/auth/password/reset/'
        self.login_url = '/api/auth/login/'
        self.old_password = "OldStrongPassword123!"
        self.user = UserModel.objects.create_user(
            email="reset_test@example.com",
            name="Reset User",
            password=self.old_password,
            is_verified=True
        )

    def test_forgot_password_sends_email_without_account_enumeration(self):
        # Existing email
        res_existing = self.client.post(self.forgot_url, {"email": "reset_test@example.com"}, format='json')
        self.assertEqual(res_existing.status_code, status.HTTP_200_OK)
        self.assertEqual(len(mail.outbox), 1)
        self.assertIn("Reset Your Password", mail.outbox[0].subject)

        # Non-existing email returns identical response structure
        res_nonexistent = self.client.post(self.forgot_url, {"email": "unknown@example.com"}, format='json')
        self.assertEqual(res_nonexistent.status_code, status.HTTP_200_OK)
        self.assertEqual(res_existing.data['message'], res_nonexistent.data['message'])

    def test_successful_password_reset(self):
        token = password_reset_token_generator.make_token(self.user)
        new_password = "BrandNewPassword456!"
        payload = {
            "token": token,
            "new_password": new_password,
            "new_password_confirm": new_password
        }
        response = self.client.post(self.reset_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK)

        # Login with old password fails
        login_old = self.client.post(self.login_url, {
            "email": "reset_test@example.com",
            "password": self.old_password
        }, format='json')
        self.assertEqual(login_old.status_code, status.HTTP_400_BAD_REQUEST)

        # Login with new password succeeds
        login_new = self.client.post(self.login_url, {
            "email": "reset_test@example.com",
            "password": new_password
        }, format='json')
        self.assertEqual(login_new.status_code, status.HTTP_200_OK)

    def test_password_reset_token_cannot_be_reused(self):
        token = password_reset_token_generator.make_token(self.user)
        new_password = "BrandNewPassword456!"
        payload = {
            "token": token,
            "new_password": new_password,
            "new_password_confirm": new_password
        }
        # First reset succeeds
        res1 = self.client.post(self.reset_url, payload, format='json')
        self.assertEqual(res1.status_code, status.HTTP_200_OK)

        # Reusing same token fails
        res2 = self.client.post(self.reset_url, {
            "token": token,
            "new_password": "AnotherPassword789!",
            "new_password_confirm": "AnotherPassword789!"
        }, format='json')
        self.assertEqual(res2.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("token", res2.data)

    def test_password_reset_with_invalid_token(self):
        payload = {
            "token": "completely-invalid-token",
            "new_password": "BrandNewPassword456!",
            "new_password_confirm": "BrandNewPassword456!"
        }
        response = self.client.post(self.reset_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("token", response.data)

    @override_settings(PASSWORD_RESET_TOKEN_LIFETIME=-1)
    def test_password_reset_with_expired_token(self):
        token = password_reset_token_generator.make_token(self.user)
        payload = {
            "token": token,
            "new_password": "BrandNewPassword456!",
            "new_password_confirm": "BrandNewPassword456!"
        }
        response = self.client.post(self.reset_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("token", response.data)

    def test_password_reset_with_mismatched_passwords(self):
        token = password_reset_token_generator.make_token(self.user)
        payload = {
            "token": token,
            "new_password": "BrandNewPassword456!",
            "new_password_confirm": "DifferentPassword789!"
        }
        response = self.client.post(self.reset_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("new_password_confirm", response.data)


class LoginAndJWTTests(APITestCase):
    def setUp(self):
        self.login_url = '/api/auth/login/'
        self.refresh_url = '/api/auth/token/refresh/'
        self.password = "StrongPassword123!"
        self.user = UserModel.objects.create_user(
            email="testuser@example.com",
            name="Test User",
            password=self.password,
            role=User.Role.BUYER,
            is_verified=True
        )

    def test_successful_login(self):
        payload = {
            "email": "testuser@example.com",
            "password": self.password
        }
        response = self.client.post(self.login_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIn('access', response.data)
        self.assertIn('refresh', response.data)
        self.assertIn('user', response.data)
        self.assertEqual(response.data['user']['id'], self.user.id)
        self.assertEqual(response.data['user']['name'], "Test User")
        self.assertEqual(response.data['user']['email'], "testuser@example.com")
        self.assertEqual(response.data['user']['role'], "BUYER")

    def test_login_with_invalid_password_fails(self):
        payload = {
            "email": "testuser@example.com",
            "password": "WrongPassword123!"
        }
        response = self.client.post(self.login_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_login_with_nonexistent_email_fails(self):
        payload = {
            "email": "ghost@example.com",
            "password": self.password
        }
        response = self.client.post(self.login_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_jwt_authentication_on_protected_endpoint(self):
        login_res = self.client.post(self.login_url, {
            "email": "testuser@example.com",
            "password": self.password
        }, format='json')
        token = login_res.data['access']

        # Request with valid bearer token
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {token}')
        res = self.client.get('/api/users/me/')
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.assertEqual(res.data['email'], self.user.email)

        # Request without token
        self.client.credentials()
        res_no_auth = self.client.get('/api/users/me/')
        self.assertEqual(res_no_auth.status_code, status.HTTP_401_UNAUTHORIZED)

    def test_jwt_token_refresh(self):
        login_res = self.client.post(self.login_url, {
            "email": "testuser@example.com",
            "password": self.password
        }, format='json')
        refresh_token = login_res.data['refresh']

        res = self.client.post(self.refresh_url, {"refresh": refresh_token}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.assertIn('access', res.data)


class ProfileTests(APITestCase):
    def setUp(self):
        self.profile_url = '/api/users/me/'
        self.password = "StrongPassword123!"
        self.user = UserModel.objects.create_user(
            email="profiletest@example.com",
            name="Maria Santos",
            phone="09181234567",
            password=self.password,
            role=User.Role.BUYER,
            is_verified=True
        )
        login_res = self.client.post('/api/auth/login/', {
            "email": "profiletest@example.com",
            "password": self.password
        }, format='json')
        self.token = login_res.data['access']
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.token}')

    def test_get_profile(self):
        response = self.client.get(self.profile_url)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['email'], "profiletest@example.com")
        self.assertEqual(response.data['name'], "Maria Santos")
        self.assertEqual(response.data['phone'], "09181234567")
        self.assertEqual(response.data['role'], "BUYER")

    def test_put_profile(self):
        payload = {
            "name": "Maria Clara Santos",
            "phone": "09198765432"
        }
        response = self.client.put(self.profile_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['name'], "Maria Clara Santos")
        # Philippine mobile numbers are stored in one format.
        self.assertEqual(response.data['phone'], "+639198765432")

    def test_patch_profile(self):
        payload = {"name": "Maria C. Santos"}
        response = self.client.patch(self.profile_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['name'], "Maria C. Santos")
        self.assertEqual(response.data['phone'], "09181234567")

    def test_read_only_fields_cannot_be_tampered(self):
        payload = {
            "email": "hacked@example.com",
            "role": "ADMIN",
            "is_verified": True
        }
        response = self.client.patch(self.profile_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.user.refresh_from_db()
        self.assertEqual(self.user.email, "profiletest@example.com")
        self.assertEqual(self.user.role, User.Role.BUYER)


class ChangePasswordTests(APITestCase):
    def setUp(self):
        self.change_password_url = '/api/auth/password/change/'
        self.login_url = '/api/auth/login/'
        self.old_password = "OldPassword123!"
        self.new_password = "NewStrongPassword456!"
        self.user = UserModel.objects.create_user(
            email="pwduser@example.com",
            name="Password User",
            password=self.old_password,
            role=User.Role.BUYER,
            is_verified=True
        )
        login_res = self.client.post(self.login_url, {
            "email": "pwduser@example.com",
            "password": self.old_password
        }, format='json')
        self.token = login_res.data['access']
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.token}')

    def test_successful_password_change(self):
        payload = {
            "current_password": self.old_password,
            "new_password": self.new_password,
            "new_password_confirm": self.new_password
        }
        response = self.client.post(self.change_password_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK)

        # Old password should no longer work
        self.client.credentials()
        old_login = self.client.post(self.login_url, {
            "email": "pwduser@example.com",
            "password": self.old_password
        }, format='json')
        self.assertEqual(old_login.status_code, status.HTTP_400_BAD_REQUEST)

        # New password should work
        new_login = self.client.post(self.login_url, {
            "email": "pwduser@example.com",
            "password": self.new_password
        }, format='json')
        self.assertEqual(new_login.status_code, status.HTTP_200_OK)

    def test_change_password_with_incorrect_current_password_fails(self):
        payload = {
            "current_password": "WrongCurrentPassword123!",
            "new_password": self.new_password,
            "new_password_confirm": self.new_password
        }
        response = self.client.post(self.change_password_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("current_password", response.data)

    def test_change_password_with_mismatched_confirmation_fails(self):
        payload = {
            "current_password": self.old_password,
            "new_password": self.new_password,
            "new_password_confirm": "MismatchPass123!"
        }
        response = self.client.post(self.change_password_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("new_password_confirm", response.data)

    def test_change_password_same_as_old_fails(self):
        payload = {
            "current_password": self.old_password,
            "new_password": self.old_password,
            "new_password_confirm": self.old_password
        }
        response = self.client.post(self.change_password_url, payload, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("new_password", response.data)


class RolePermissionTests(TestCase):
    def setUp(self):
        self.factory = APIRequestFactory()
        self.buyer = UserModel.objects.create_user(
            email="buyer@example.com",
            name="Buyer User",
            password="Password123!",
            role=User.Role.BUYER
        )
        self.seller = UserModel.objects.create_user(
            email="seller@example.com",
            name="Seller User",
            password="Password123!",
            role=User.Role.SELLER
        )
        self.admin = UserModel.objects.create_superuser(
            email="admin@example.com",
            name="Admin User",
            password="Password123!"
        )

    def test_buyer_permission(self):
        permission = IsBuyer()
        request = self.factory.get('/api/dummy/')
        request.user = self.buyer
        self.assertTrue(permission.has_permission(request, None))

        # Sellers still have buyer capabilities
        request.user = self.seller
        self.assertTrue(permission.has_permission(request, None))

        # Anonymous users do not
        request.user = None
        self.assertFalse(permission.has_permission(request, None))

    def test_seller_permission(self):
        from sellers.models import SellerProfile

        permission = IsSeller()
        request = self.factory.get('/api/dummy/')

        # The SELLER role alone (chosen at sign-up) grants nothing yet.
        request.user = self.seller
        self.assertFalse(permission.has_permission(request, None))

        profile = SellerProfile.objects.create(user=self.seller, shop_name="Seller Farm")
        self.seller = UserModel.objects.get(pk=self.seller.pk)
        request.user = self.seller
        self.assertFalse(permission.has_permission(request, None))  # pending

        profile.approve()
        self.seller = UserModel.objects.get(pk=self.seller.pk)
        request.user = self.seller
        self.assertTrue(permission.has_permission(request, None))

        request.user = self.buyer
        self.assertFalse(permission.has_permission(request, None))

        # Admins have seller permissions
        request.user = self.admin
        self.assertTrue(permission.has_permission(request, None))

    def test_admin_permission(self):
        permission = IsAdminRole()
        request = self.factory.get('/api/dummy/')
        request.user = self.admin
        self.assertTrue(permission.has_permission(request, None))

        request.user = self.buyer
        self.assertFalse(permission.has_permission(request, None))

        request.user = self.seller
        self.assertFalse(permission.has_permission(request, None))

    def test_buyer_or_seller_permission(self):
        permission = IsBuyerOrSeller()
        request = self.factory.get('/api/dummy/')

        request.user = self.buyer
        self.assertTrue(permission.has_permission(request, None))

        request.user = self.seller
        self.assertTrue(permission.has_permission(request, None))

        # Admins are authenticated users too
        request.user = self.admin
        self.assertTrue(permission.has_permission(request, None))
