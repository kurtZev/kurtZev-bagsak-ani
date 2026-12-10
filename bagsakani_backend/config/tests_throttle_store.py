"""Which store counts each rate limit (config/throttling.py, SHARED_SCOPES)."""
from django.core.cache import caches
from django.core.cache.backends.db import DatabaseCache
from django.core.cache.backends.locmem import LocMemCache
from django.test import TestCase, override_settings

from config import throttling

LOCMEM = {'BACKEND': 'django.core.cache.backends.locmem.LocMemCache'}
DB_SHARED = {
    'default': {**LOCMEM, 'LOCATION': 'store-default'},
    'throttle': {'BACKEND': 'django.core.cache.backends.db.DatabaseCache', 'LOCATION': 'store_rate_limit_test'},
    'throttle_local': {**LOCMEM, 'LOCATION': 'store-local'},
}
LOCMEM_SHARED = {
    'default': {**LOCMEM, 'LOCATION': 'store-default-2'},
    'throttle': {**LOCMEM, 'LOCATION': 'store-shared-2'},
    'throttle_local': {**LOCMEM, 'LOCATION': 'store-local-2'},
}


@override_settings(CACHES=DB_SHARED)
class DatabaseSharedCacheTests(TestCase):
    def test_everyday_scopes_are_counted_in_memory_without_queries(self):
        self.assertIs(throttling._cache_for('browse'), caches['throttle_local'])
        with self.assertNumQueries(0):
            allowed, _ = throttling.hit('browse', 'ip:203.0.113.5')
        self.assertTrue(allowed)

    def test_security_and_paid_scopes_stay_on_the_shared_database_cache(self):
        for scope in ('login_ip', 'login_account', 'register_ip', 'password_reset_email',
                      'verification_resend_email', 'ai_chat', 'freshness_check',
                      'seller_verification_document'):
            self.assertIsInstance(throttling._cache_for(scope), DatabaseCache, scope)


@override_settings(CACHES=LOCMEM_SHARED)
class FastSharedCacheTests(TestCase):
    def test_a_fast_shared_cache_is_used_for_every_scope(self):
        self.assertIs(throttling._cache_for('browse'), caches['throttle'])
        self.assertIsInstance(throttling._cache_for('browse'), LocMemCache)
