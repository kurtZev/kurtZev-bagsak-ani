"""
Supabase login exchange: POST /api/auth/supabase/.

Supabase is never contacted: tokens are signed here with a throwaway ES256
key and the JWKS client is replaced by one that knows only that key. The
"is this email confirmed?" lookup (GET /auth/v1/user) is answered by
_fake_auth_user, which plays Supabase's server record for the token. Runs on
the in-memory SQLite test DB.
"""
import time
from datetime import date
from unittest import mock

import jwt
from cryptography.hazmat.primitives.asymmetric import ec
from django.test import SimpleTestCase, override_settings
from rest_framework.test import APITestCase

from accounts import supabase_auth
from accounts.models import User

URL = '/api/auth/supabase/'
DELETE_URL = '/api/users/me/delete/'
PROJECT = 'https://testref.supabase.co'
UID = '7d3c1a52-1111-4a2b-9c3d-000000000001'
KID = 'test-key-1'

_KEY = ec.generate_private_key(ec.SECP256R1())
_OTHER_KEY = ec.generate_private_key(ec.SECP256R1())


class _FakeJwks:
    """Stands in for PyJWKClient: knows one public key, by kid."""

    def __init__(self, public_key, fail=None):
        self.public_key = public_key
        self.fail = fail
        self.calls = 0

    def get_signing_key_from_jwt(self, token):
        self.calls += 1
        if self.fail:
            raise self.fail
        if jwt.get_unverified_header(token).get('kid') != KID:
            raise jwt.PyJWKClientError('Unable to find a signing key that matches.')
        return mock.Mock(key=self.public_key)


def claims(email='juan@example.com', verified=True, uid=UID, **extra):
    now = int(time.time())
    data = {
        'iss': f'{PROJECT}/auth/v1',
        'aud': 'authenticated',
        'sub': uid,
        'email': email,
        'role': 'authenticated',
        'iat': now,
        'exp': now + 3600,
        'is_anonymous': False,
        'app_metadata': {'provider': 'email', 'providers': ['email']},
        'user_metadata': {'email': email, 'email_verified': verified, 'sub': uid},
        'amr': [{'method': 'password', 'timestamp': now}],
    }
    data.update(extra)
    return data


def token(key=_KEY, algorithm='ES256', kid=KID, **claim_overrides):
    return jwt.encode(claims(**claim_overrides), key, algorithm=algorithm, headers={'kid': kid})


ADULT = {'role': 'BUYER', 'name': 'Juan Dela Cruz', 'birth_date': '1990-01-15'}


def _fake_auth_user(token):
    """
    Supabase's server record for a test token. A test marks the email
    unconfirmed with user_metadata.email_verified False (as a real unconfirmed
    sign-up looks); Google sign-ins are always confirmed.
    """
    c = jwt.decode(token, options={'verify_signature': False})
    meta = c.get('user_metadata') or {}
    provider = (c.get('app_metadata') or {}).get('provider')
    confirmed = meta.get('email_verified') is True or provider == 'google'
    return {
        'id': c.get('sub'),
        'email': c.get('email'),
        'email_confirmed_at': '2026-12-09T00:00:00Z' if confirmed else None,
    }


class SupabaseTestMixin:

    def setUp(self):
        super().setUp()
        project = override_settings(SUPABASE_URL=PROJECT)
        project.enable()
        self.addCleanup(project.disable)
        self.jwks = _FakeJwks(_KEY.public_key())
        patcher = mock.patch.object(supabase_auth, 'jwks_client', return_value=self.jwks)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.auth_user = mock.patch.object(
            supabase_auth, 'fetch_auth_user', side_effect=_fake_auth_user,
        ).start()
        self.addCleanup(mock.patch.stopall)


class VerifyTokenTests(SupabaseTestMixin, SimpleTestCase):

    def test_valid_token(self):
        self.assertEqual(supabase_auth.verify_supabase_access_token(token())['sub'], UID)

    def test_rejections(self):
        now = int(time.time())
        bad = {
            'wrong issuer': token(iss='https://other.supabase.co/auth/v1'),
            'wrong audience': token(aud='anon'),
            'expired': token(exp=now - 3600, iat=now - 7200),
            'other key': token(key=_OTHER_KEY),
            'unknown kid': token(kid='nope'),
            'anonymous': token(is_anonymous=True),
            'not a user': token(role='anon'),
            'garbage': 'not.a.token',
        }
        for label, tok in bad.items():
            with self.subTest(label), self.assertRaises(supabase_auth.InvalidSupabaseToken):
                supabase_auth.verify_supabase_access_token(tok)

    def test_hs256_and_none_refused_before_key_lookup(self):
        hs = jwt.encode(claims(), 'shared-secret-that-is-long-enough-1234', algorithm='HS256', headers={'kid': KID})
        none = jwt.encode(claims(), None, algorithm='none')
        for tok in (hs, none):
            with self.assertRaises(supabase_auth.InvalidSupabaseToken):
                supabase_auth.verify_supabase_access_token(tok)
        self.assertEqual(self.jwks.calls, 0)

    @override_settings(SUPABASE_URL='')
    def test_unset_url_fails_closed(self):
        with self.assertRaises(supabase_auth.SupabaseAuthUnavailable):
            supabase_auth.verify_supabase_access_token(token())

    def test_keys_unreachable_is_unavailable(self):
        self.jwks.fail = jwt.PyJWKClientConnectionError('down')
        with self.assertRaises(supabase_auth.SupabaseAuthUnavailable):
            supabase_auth.verify_supabase_access_token(token())

    def test_google_email_counts_as_verified(self):
        tok = token(verified=None, app_metadata={'provider': 'google', 'providers': ['google']})
        c = jwt.decode(tok, options={'verify_signature': False})
        self.assertTrue(supabase_auth.email_is_verified(c, tok))

    def test_forged_metadata_flag_is_not_trusted(self):
        # user_metadata is user-editable: the server record decides.
        tok = token(verified=True)
        c = jwt.decode(tok, options={'verify_signature': False})
        self.auth_user.side_effect = None
        self.auth_user.return_value = {'id': UID, 'email': c['email'], 'email_confirmed_at': None}
        self.assertFalse(supabase_auth.email_is_verified(c, tok))

    def test_record_for_another_user_is_refused(self):
        tok = token()
        c = jwt.decode(tok, options={'verify_signature': False})
        self.auth_user.side_effect = None
        self.auth_user.return_value = {
            'id': 'someone-else', 'email': c['email'], 'email_confirmed_at': '2026-12-09T00:00:00Z',
        }
        with self.assertRaises(supabase_auth.InvalidSupabaseToken):
            supabase_auth.email_is_verified(c, tok)

    def test_record_with_a_different_email_is_not_confirmed(self):
        tok = token()
        c = jwt.decode(tok, options={'verify_signature': False})
        self.auth_user.side_effect = None
        self.auth_user.return_value = {
            'id': UID, 'email': 'other@example.com', 'email_confirmed_at': '2026-12-09T00:00:00Z',
        }
        self.assertFalse(supabase_auth.email_is_verified(c, tok))


class FetchAuthUserTests(SimpleTestCase):
    """The real HTTP lookup, with requests.get replaced."""

    def call(self, **resp):
        with override_settings(SUPABASE_URL=PROJECT, SUPABASE_PUBLISHABLE_KEY='sb_publishable_test'):
            with mock.patch('requests.get', **resp) as get:
                result = supabase_auth.fetch_auth_user('tok')
        return result, get

    def test_asks_supabase_with_the_users_token(self):
        ok = mock.Mock(status_code=200, json=lambda: {'id': UID})
        result, get = self.call(return_value=ok)
        self.assertEqual(result, {'id': UID})
        url = get.call_args.args[0]
        headers = get.call_args.kwargs['headers']
        self.assertEqual(url, f'{PROJECT}/auth/v1/user')
        self.assertEqual(headers['Authorization'], 'Bearer tok')
        self.assertEqual(headers['apikey'], 'sb_publishable_test')

    def test_refused_token_is_invalid(self):
        with self.assertRaises(supabase_auth.InvalidSupabaseToken):
            self.call(return_value=mock.Mock(status_code=401))

    def test_server_error_is_unavailable(self):
        with self.assertRaises(supabase_auth.SupabaseAuthUnavailable):
            self.call(return_value=mock.Mock(status_code=500))

    def test_network_error_is_unavailable(self):
        import requests
        with self.assertRaises(supabase_auth.SupabaseAuthUnavailable):
            self.call(side_effect=requests.ConnectionError('down'))

    def test_missing_publishable_key_is_unavailable(self):
        with override_settings(SUPABASE_URL=PROJECT, SUPABASE_PUBLISHABLE_KEY=''):
            with self.assertRaises(supabase_auth.SupabaseAuthUnavailable):
                supabase_auth.fetch_auth_user('tok')


class SupabaseLoginTests(SupabaseTestMixin, APITestCase):

    def post(self, tok, **body):
        return self.client.post(URL, {'access_token': tok, **body}, format='json')

    def test_linked_user_logs_in(self):
        user = User.objects.create_user(email='juan@example.com', name='Juan', password=None, supabase_uid=UID)
        r = self.post(token())
        self.assertEqual(r.status_code, 200, r.data)
        self.assertEqual(r.data['user']['id'], user.id)
        self.assertIn('access', r.data)
        self.assertIn('refresh', r.data)
        self.assertFalse(r.data['created'])
        self.assertFalse(r.data['needs_profile'])
        # The session works.
        me = self.client.get('/api/users/me/', HTTP_AUTHORIZATION=f"Bearer {r.data['access']}")
        self.assertEqual(me.status_code, 200)

    def test_existing_user_linked_by_verified_email(self):
        user = User.objects.create_user(email='Juan@Example.com', name='Juan', password='OldPass123!')
        r = self.post(token())
        self.assertEqual(r.status_code, 200, r.data)
        user.refresh_from_db()
        self.assertEqual(user.supabase_uid, UID)
        self.assertTrue(user.is_verified)
        # From now on the password lives in Supabase, not here.
        r = self.client.post('/api/auth/login/', {'email': 'juan@example.com', 'password': 'OldPass123!'}, format='json')
        self.assertNotEqual(r.status_code, 200)

    def test_unverified_email_never_links(self):
        user = User.objects.create_user(email='juan@example.com', name='Juan', password='OldPass123!')
        r = self.post(token(verified=False))
        self.assertEqual(r.status_code, 403)
        self.assertEqual(r.data['error_code'], 'EMAIL_NOT_VERIFIED')
        user.refresh_from_db()
        self.assertIsNone(user.supabase_uid)

    def test_account_linked_to_another_supabase_user_is_refused(self):
        User.objects.create_user(email='juan@example.com', name='Juan', password=None, supabase_uid='someone-else')
        r = self.post(token())
        self.assertEqual(r.status_code, 409)
        self.assertEqual(r.data['error_code'], 'SUPABASE_ACCOUNT_CONFLICT')

    def test_first_sign_in_asks_for_profile_and_creates_nothing(self):
        r = self.post(token())
        self.assertEqual(r.status_code, 400)
        self.assertEqual(r.data['error_code'], 'PROFILE_REQUIRED')
        self.assertTrue(r.data['needs_profile'])
        # Role is no longer asked (defaults to BUYER); the 18+ answer is
        # adult_confirmed (new app) or birth_date (older builds).
        self.assertEqual(sorted(r.data['missing']), ['adult_confirmed', 'birth_date', 'name'])
        self.assertFalse(User.objects.exists())

    def test_adult_confirmed_creates_a_buyer_without_birth_date_or_role(self):
        r = self.post(token(), name='Juan Dela Cruz', adult_confirmed=True)
        self.assertEqual(r.status_code, 200, r.data)
        user = User.objects.get(email='juan@example.com')
        self.assertEqual(user.role, User.Role.BUYER)
        self.assertIsNone(user.birth_date)

    def test_adult_confirmed_false_still_asks(self):
        r = self.post(token(), name='Juan Dela Cruz', adult_confirmed=False)
        self.assertEqual(r.status_code, 400)
        self.assertEqual(sorted(r.data['missing']), ['adult_confirmed', 'birth_date'])
        self.assertFalse(User.objects.exists())

    def test_an_under_18_birth_date_is_refused_even_with_the_confirmation(self):
        young = date.today().replace(year=date.today().year - 15, day=1).isoformat()
        r = self.post(token(), name='Juan Dela Cruz', adult_confirmed=True, birth_date=young)
        self.assertEqual(r.status_code, 403, r.data)
        self.assertFalse(User.objects.exists())

    def test_creates_account(self):
        r = self.post(token(), role='seller', first_name='Juan', last_name='Dela Cruz',
                      birth_date='1990-01-15', phone='0917 123 4567')
        self.assertEqual(r.status_code, 200, r.data)
        self.assertTrue(r.data['created'])
        user = User.objects.get(email='juan@example.com')
        self.assertEqual(user.supabase_uid, UID)
        self.assertEqual(user.name, 'Juan Dela Cruz')
        self.assertEqual(user.role, User.Role.SELLER)
        self.assertEqual(user.birth_date, date(1990, 1, 15))
        self.assertEqual(user.phone, '+639171234567')
        self.assertFalse(user.phone_verified)
        self.assertFalse(user.has_usable_password())
        # Same token again: same account, not a second one.
        r = self.post(token())
        self.assertEqual(r.status_code, 200)
        self.assertFalse(r.data['created'])
        self.assertEqual(User.objects.count(), 1)

    def test_google_name_is_used(self):
        tok = token(app_metadata={'provider': 'google'},
                    user_metadata={'full_name': 'Maria Santos', 'email_verified': True})
        r = self.post(tok, role='BUYER', birth_date='1985-03-02')
        self.assertEqual(r.status_code, 200, r.data)
        self.assertEqual(User.objects.get().name, 'Maria Santos')

    def test_admin_role_cannot_be_chosen(self):
        r = self.post(token(), **{**ADULT, 'role': 'ADMIN'})
        self.assertEqual(r.status_code, 400)
        self.assertFalse(User.objects.exists())

    def test_unverified_email_cannot_create(self):
        r = self.post(token(verified=False), **ADULT)
        self.assertEqual(r.status_code, 403)
        self.assertFalse(User.objects.exists())

    def test_underage_refused(self):
        today = date.today()
        r = self.post(token(), **{**ADULT, 'birth_date': date(today.year - 15, 1, 1).isoformat()})
        self.assertEqual(r.status_code, 403)
        self.assertEqual(r.data['error_code'], 'UNDERAGE')
        self.assertFalse(User.objects.exists())

    def test_bad_tokens_are_401(self):
        now = int(time.time())
        hs = jwt.encode(claims(), 'shared-secret-that-is-long-enough-1234', algorithm='HS256', headers={'kid': KID})
        for tok in (token(iss='https://x.supabase.co/auth/v1'), token(aud='x'),
                    token(exp=now - 60, iat=now - 4000), hs, jwt.encode(claims(), None, algorithm='none'), ''):
            with self.subTest(tok=tok[:20]):
                r = self.post(tok, **ADULT)
                self.assertIn(r.status_code, (400, 401))
        self.assertFalse(User.objects.exists())

    @override_settings(SUPABASE_URL='')
    def test_not_configured_is_503(self):
        r = self.post(token(), **ADULT)
        self.assertEqual(r.status_code, 503)
        self.assertEqual(r.data['error_code'], 'SUPABASE_AUTH_UNAVAILABLE')

    def test_suspended_user_refused(self):
        User.objects.create_user(email='juan@example.com', name='Juan', password=None,
                                 supabase_uid=UID, is_active=False)
        self.assertEqual(self.post(token()).status_code, 401)

    def test_deleted_user_refused(self):
        from django.utils import timezone
        User.objects.create_user(email='juan@example.com', name='Juan', password=None,
                                 supabase_uid=UID, deleted_at=timezone.now())
        self.assertEqual(self.post(token()).status_code, 401)

    def test_needs_profile_for_nameless_old_account(self):
        user = User.objects.create_user(email='juan@example.com', name='Juan', password=None, supabase_uid=UID)
        User.objects.filter(pk=user.pk).update(name='')
        r = self.post(token())
        self.assertEqual(r.status_code, 200)
        self.assertTrue(r.data['needs_profile'])


class SupabaseAccountDeletionTests(SupabaseTestMixin, APITestCase):

    def setUp(self):
        super().setUp()
        self.user = User.objects.create_user(email='juan@example.com', name='Juan', password=None, supabase_uid=UID)
        self.client.force_authenticate(self.user)

    def test_requires_supabase(self):
        self.assertEqual(self.client.get(DELETE_URL).data['requires'], 'supabase')

    def test_old_sign_in_is_not_enough(self):
        old = int(time.time()) - 3600
        r = self.client.post(DELETE_URL, {'confirm': 'DELETE', 'access_token': token(amr=[{'method': 'password', 'timestamp': old}])}, format='json')
        self.assertEqual(r.status_code, 400)
        self.assertEqual(r.data['error_code'], 'REAUTH_REQUIRED')

    def test_someone_elses_token_is_not_enough(self):
        r = self.client.post(DELETE_URL, {'confirm': 'DELETE', 'access_token': token(uid='other')}, format='json')
        self.assertEqual(r.status_code, 400)

    def test_fresh_sign_in_deletes_and_frees_the_link(self):
        r = self.client.post(DELETE_URL, {'confirm': 'DELETE', 'access_token': token()}, format='json')
        self.assertEqual(r.status_code, 200, r.data)
        self.user.refresh_from_db()
        self.assertIsNotNone(self.user.deleted_at)
        self.assertIsNone(self.user.supabase_uid)
