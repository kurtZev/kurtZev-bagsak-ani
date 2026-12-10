from unittest import mock

from django.contrib.auth import get_user_model
from django.core.management import call_command
from django.test import TestCase


class BootstrapSuperAdminTests(TestCase):
    """First-run setup makes the super admin from the Worker's settings."""

    def run_bootstrap(self, **env):
        with mock.patch.dict('os.environ', env), \
             mock.patch('catalog.management.commands.bootstrap_site.call_command'):
            call_command('bootstrap_site')

    def test_creates_admin_then_sets_a_temporary_password_once(self):
        self.run_bootstrap(BAGSAKANI_SUPERADMIN_EMAIL='Owner@Example.com')
        user = get_user_model().objects.get(email='owner@example.com')
        self.assertTrue(user.is_superuser and user.is_staff)
        self.assertFalse(user.has_usable_password())

        self.run_bootstrap(BAGSAKANI_SUPERADMIN_EMAIL='owner@example.com',
                           BAGSAKANI_SUPERADMIN_PASSWORD='a-long-test-pass-1')
        user.refresh_from_db()
        self.assertTrue(user.check_password('a-long-test-pass-1'))
        self.assertTrue(user.must_change_password)

        # Never overwrites a password the owner set later with the same secret
        # (more cases in accounts/tests_password_change.py).
        user.set_password('owner-chose-this-1')
        user.must_change_password = False
        user.save()
        self.run_bootstrap(BAGSAKANI_SUPERADMIN_EMAIL='owner@example.com',
                           BAGSAKANI_SUPERADMIN_PASSWORD='a-long-test-pass-1')
        user.refresh_from_db()
        self.assertTrue(user.check_password('owner-chose-this-1'))
        self.assertFalse(user.must_change_password)
