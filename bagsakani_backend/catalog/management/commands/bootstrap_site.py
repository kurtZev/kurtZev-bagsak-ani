"""
First-run setup, safe to run on every container start: each step only does
work that is missing. Started in the background by deploy/container_start.sh
so the server answers while it runs.

Super admin: when BAGSAKANI_SUPERADMIN_EMAIL is set and no such user exists,
one is created with no usable password. When the owner has put a
BAGSAKANI_SUPERADMIN_PASSWORD secret on the Worker, it is set ONCE, only on
an account that has no usable password yet (so it never overwrites a
password the owner changed later). Nothing secret is ever printed.
"""
import os

from django.contrib.auth import get_user_model
from django.core.management import call_command
from django.core.management.base import BaseCommand


class Command(BaseCommand):
    help = 'Seed what is missing (catalogue, categories, PH geography, starter lists, super admin).'

    def handle(self, *args, **options):
        from catalog.models import Commodity
        from producers.models import Municipality

        # The admin account first: it is quick, and must not wait behind the
        # slow first-run seeds (a restart mid-seed would undo them and it).
        self._superadmin()
        call_command('seed_categories', stdout=self.stdout)
        if not Commodity.objects.exists():
            call_command('seed_commodities', stdout=self.stdout)
        if Municipality.objects.exclude(psgc_code='').count() < 1000:
            call_command('seed_municipalities', stdout=self.stdout)
        try:
            call_command('seed_starter_lists', stdout=self.stdout)
        except Exception as exc:  # noqa: BLE001 - starter lists are optional
            self.stdout.write(f'starter lists skipped: {exc}')
        self.stdout.write('bootstrap_site: done')

    def _superadmin(self):
        email = os.getenv('BAGSAKANI_SUPERADMIN_EMAIL', '').strip().lower()
        if not email:
            return
        User = get_user_model()
        user = User.objects.filter(email__iexact=email).first()
        if user is None:
            user = User(email=email, name='BagsakAni Admin', role='ADMIN', is_staff=True,
                        is_superuser=True, is_verified=True)
            user.set_unusable_password()
            user.save()
            self.stdout.write('super admin account created (no password yet)')
        elif not (user.is_staff and user.is_superuser):
            user.is_staff = user.is_superuser = True
            user.save(update_fields=['is_staff', 'is_superuser'])
        password = os.getenv('BAGSAKANI_SUPERADMIN_PASSWORD', '')
        if password and not user.has_usable_password():
            user.set_password(password)
            user.save(update_fields=['password'])
            self.stdout.write('super admin password set from the Worker secret (remove the secret now)')
