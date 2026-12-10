"""
The owner's temporary password (bootstrap_site + BAGSAKANI_SUPERADMIN_PASSWORD)
and "choose your own password" (accounts.password_change).

Every password here is an obvious test value.
"""
import os
from io import StringIO
from unittest import mock

from asgiref.sync import async_to_sync
from django.contrib.auth.models import AnonymousUser
from django.core.management import call_command
from django.test import TestCase
from django.urls import reverse
from rest_framework.test import APIClient, APITestCase
from rest_framework_simplejwt.tokens import RefreshToken

from accounts.models import AppliedSecret, User
from accounts.password_change import MESSAGE, OwnSetPasswordForm
from accounts.tests_password_reset_code import _PasswordResetMixin

OWNER = 'owner@bagsakani.test'
TEMP = 'Temp#Pass2026test'
TEMP_2 = 'Other#Temp2027test'
OWN = 'Sariwa#Gulay2027'
SECRET_NAME = 'BAGSAKANI_SUPERADMIN_PASSWORD'


def run_bootstrap(password=None, email=OWNER):
    env = {'BAGSAKANI_SUPERADMIN_EMAIL': email, 'BAGSAKANI_SUPERADMIN_PASSWORD': password or ''}
    out = StringIO()
    with mock.patch.dict(os.environ, env), \
            mock.patch('catalog.management.commands.bootstrap_site.call_command'):
        call_command('bootstrap_site', stdout=out)
    return out.getvalue()


def owner():
    return User.objects.get(email=OWNER)


class TemporaryPasswordBootstrapTests(TestCase):
    def test_a_new_secret_is_applied_and_must_be_changed(self):
        out = run_bootstrap(TEMP)
        user = owner()
        self.assertTrue(user.check_password(TEMP))
        self.assertTrue(user.must_change_password)
        self.assertIn('super admin password set', out)
        self.assertNotIn(TEMP, out)
        # Only a salted one-way hash of the value is kept.
        row = AppliedSecret.objects.get(name=SECRET_NAME)
        self.assertNotIn(TEMP, row.fingerprint)

    def test_the_same_secret_on_a_restart_changes_nothing(self):
        run_bootstrap(TEMP)
        before = owner().password
        out = run_bootstrap(TEMP)
        user = owner()
        self.assertEqual(user.password, before)
        self.assertTrue(user.must_change_password)
        self.assertNotIn('password set', out)

    def test_the_password_the_owner_chose_is_never_overwritten_by_the_same_secret(self):
        run_bootstrap(TEMP)
        user = owner()
        user.set_password(OWN)
        user.must_change_password = False
        user.save()
        run_bootstrap(TEMP)
        user = owner()
        self.assertTrue(user.check_password(OWN))
        self.assertFalse(user.must_change_password)

    def test_a_different_secret_resets_it_again(self):
        run_bootstrap(TEMP)
        user = owner()
        user.set_password(OWN)
        user.must_change_password = False
        user.save()
        run_bootstrap(TEMP_2)
        user = owner()
        self.assertTrue(user.check_password(TEMP_2))
        self.assertTrue(user.must_change_password)

    def test_applied_even_when_the_account_already_has_a_usable_password(self):
        User.objects.create_superuser(email=OWNER, name='Owner', password=OWN)
        run_bootstrap(TEMP)
        user = owner()
        self.assertTrue(user.check_password(TEMP))
        self.assertTrue(user.must_change_password)

    def test_no_fingerprint_yet_and_the_secret_already_applied_without_the_flag(self):
        # What the previous release did: password set from the secret, no flag, nothing stored.
        User.objects.create_superuser(email=OWNER, name='Owner', password=TEMP)
        self.assertFalse(AppliedSecret.objects.exists())
        run_bootstrap(TEMP)
        user = owner()
        self.assertTrue(user.check_password(TEMP))
        self.assertTrue(user.must_change_password)
        self.assertTrue(AppliedSecret.objects.filter(name=SECRET_NAME).exists())
        # ...and from then on a restart leaves it alone.
        before = user.password
        run_bootstrap(TEMP)
        self.assertEqual(owner().password, before)

    def test_no_secret_no_change(self):
        User.objects.create_superuser(email=OWNER, name='Owner', password=OWN)
        run_bootstrap(None)
        user = owner()
        self.assertTrue(user.check_password(OWN))
        self.assertFalse(user.must_change_password)
        self.assertFalse(AppliedSecret.objects.exists())

    def test_the_same_secret_for_another_admin_email_is_new(self):
        run_bootstrap(TEMP)
        run_bootstrap(TEMP, email='next@bagsakani.test')
        other = User.objects.get(email='next@bagsakani.test')
        self.assertTrue(other.check_password(TEMP))
        self.assertTrue(other.must_change_password)


class _Flagged:
    def setUp(self):
        super().setUp()
        run_bootstrap(TEMP)
        self.user = owner()


class AdminWhileFlaggedTests(_Flagged, TestCase):
    def setUp(self):
        super().setUp()
        self.client.force_login(self.user)

    def test_every_admin_page_goes_to_change_password_with_the_message(self):
        change = reverse('admin:password_change')
        for url in (reverse('admin:index'), reverse('admin:accounts_user_changelist'), '/ops/producers/'):
            res = self.client.get(url)
            self.assertRedirects(res, change, fetch_redirect_response=False, msg_prefix=url)
        page = self.client.get(change)
        self.assertEqual(page.status_code, 200)
        self.assertContains(page, MESSAGE)

    def test_change_password_done_logout_and_translations_stay_open(self):
        self.assertEqual(self.client.get(reverse('admin:password_change')).status_code, 200)
        self.assertEqual(self.client.get(reverse('admin:password_change_done')).status_code, 200)
        self.assertEqual(self.client.get(reverse('admin:jsi18n')).status_code, 200)
        res = self.client.post(reverse('admin:logout'))
        self.assertEqual(res.status_code, 200)
        self.assertNotIn('_auth_user_id', self.client.session)

    def test_choosing_a_password_in_the_admin_clears_it(self):
        res = self.client.post(reverse('admin:password_change'), {
            'old_password': TEMP, 'new_password1': OWN, 'new_password2': OWN,
        })
        self.assertRedirects(res, reverse('admin:password_change_done'), fetch_redirect_response=False)
        user = owner()
        self.assertFalse(user.must_change_password)
        self.assertTrue(user.check_password(OWN))
        self.assertFalse(user.check_password(TEMP))
        # Still signed in, and the admin opens normally.
        self.assertEqual(self.client.get(reverse('admin:index')).status_code, 200)

    def test_session_api_requests_are_refused(self):
        res = self.client.get('/api/orders/')
        self.assertEqual(res.status_code, 403)
        self.assertEqual(res.json()['code'], 'password_change_required')


class AdminMessageTests(_Flagged, TestCase):
    def test_the_redirect_says_why(self):
        self.client.force_login(self.user)
        res = self.client.get(reverse('admin:index'), follow=True)
        self.assertEqual(res.status_code, 200)
        self.assertContains(res, 'Choose your own password to continue.')


class ApiWhileFlaggedTests(_Flagged, APITestCase):
    def setUp(self):
        super().setUp()
        res = self.client.post('/api/auth/login/', {'email': OWNER, 'password': TEMP}, format='json')
        self.assertEqual(res.status_code, 200, res.data)
        self.login = res.data
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {res.data['access']}")

    def test_login_and_me_say_so(self):
        self.assertTrue(self.login['user']['must_change_password'])
        me = self.client.get('/api/users/me/')
        self.assertEqual(me.status_code, 200)
        self.assertTrue(me.data['must_change_password'])

    def test_protected_endpoints_answer_403_password_change_required(self):
        for url in ('/api/orders/', '/api/cart/', '/api/notifications/', '/api/products/'):
            res = self.client.get(url)
            self.assertEqual(res.status_code, 403, url)
            self.assertEqual(res.data['code'], 'password_change_required', url)
            self.assertEqual(res.data['error_code'], 'PASSWORD_CHANGE_REQUIRED', url)
        self.assertEqual(self.client.patch('/api/users/me/', {'name': 'X'}, format='json').status_code, 403)
        self.assertEqual(self.client.post('/api/notifications/device-token/', {}, format='json').status_code, 403)

    def test_what_stays_open(self):
        refresh = self.client.post('/api/auth/token/refresh/', {'refresh': self.login['refresh']}, format='json')
        self.assertEqual(refresh.status_code, 200)
        # Log out removes the device's push token.
        self.assertNotEqual(self.client.delete('/api/notifications/device-token/', {}, format='json').status_code, 403)
        # Signing in again with the token still attached.
        again = self.client.post('/api/auth/login/', {'email': OWNER, 'password': TEMP}, format='json')
        self.assertEqual(again.status_code, 200)

    def test_choosing_a_password_through_the_api_clears_it(self):
        res = self.client.post('/api/auth/password/change/', {
            'current_password': TEMP, 'new_password': OWN, 'new_password_confirm': OWN,
        }, format='json')
        self.assertEqual(res.status_code, 200, res.data)
        self.assertFalse(owner().must_change_password)
        self.assertEqual(self.client.get('/api/orders/').status_code, 200)
        me = self.client.get('/api/users/me/')
        self.assertFalse(me.data['must_change_password'])

    def test_chat_socket_treats_the_account_as_signed_out(self):
        from chat.middleware import get_user_from_token

        user, _ = async_to_sync(get_user_from_token)(self.login['access'])
        self.assertIsInstance(user, AnonymousUser)


class EveryoneElseUnaffectedTests(APITestCase):
    def test_a_buyer_uses_the_api_as_before(self):
        User.objects.create_user(email='buyer@bagsakani.test', name='Buyer', password=OWN)
        res = self.client.post('/api/auth/login/', {'email': 'buyer@bagsakani.test', 'password': OWN}, format='json')
        self.assertFalse(res.data['user']['must_change_password'])
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {res.data['access']}")
        self.assertEqual(self.client.get('/api/orders/').status_code, 200)
        self.assertFalse(self.client.get('/api/users/me/').data['must_change_password'])

    def test_a_farmer_session_and_token_work_as_before(self):
        farmer = User.objects.create_user(email='farmer@bagsakani.test', name='Farmer', password=OWN,
                                          role=User.Role.SELLER)
        api = APIClient()
        api.credentials(HTTP_AUTHORIZATION=f'Bearer {RefreshToken.for_user(farmer).access_token}')
        self.assertEqual(api.get('/api/orders/').status_code, 200)

    def test_staff_without_the_flag_open_the_admin(self):
        staff = User.objects.create_superuser(email='staff@bagsakani.test', name='Staff', password=OWN)
        self.client.force_login(staff)
        self.assertEqual(self.client.get(reverse('admin:index')).status_code, 200)


class ResetFlowsClearItTests(_PasswordResetMixin, APITestCase):
    email = OWNER

    def test_forgot_password_code_flow_clears_it(self):
        self.user.must_change_password = True
        self.user.save()
        res = self.confirm(self.reset_token(), password=OWN)
        self.assertEqual(res.status_code, 200, res.data)
        self.user.refresh_from_db()
        self.assertFalse(self.user.must_change_password)

    def test_office_portal_set_password_form_clears_it(self):
        self.user.must_change_password = True
        self.user.save()
        form = OwnSetPasswordForm(self.user, {'new_password1': OWN, 'new_password2': OWN})
        self.assertTrue(form.is_valid(), form.errors)
        form.save()
        self.user.refresh_from_db()
        self.assertFalse(self.user.must_change_password)
        self.assertTrue(self.user.check_password(OWN))
