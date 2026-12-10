"""The office confirms a producer's mobile number by calling them (no paid SMS)."""
from accounts.models import User

from . import services
from .models import ProducerVerification as PV
from .tests import Base


class PhoneConfirmTests(Base):

    def setUp(self):
        super().setUp()
        self.farmer.phone = '+639171234567'
        self.farmer.save()
        self.case = services.submit(self.farmer, self.seller, {
            'sectors': ['CROPS'], 'id_type': 'RSBSA', 'reference_number': '1', 'full_name': 'Juan Dela Cruz',
            'municipality': self.dingle, 'barangay': 'Poblacion',
        })

    def test_mao_confirms_the_number(self):
        self.client.force_login(self.mao_user)
        page = self.client.get(f'/mao/case/{self.case.pk}/').content.decode()
        self.assertIn('number not confirmed', page)
        self.client.post(f'/mao/case/{self.case.pk}/act/', {'action': 'PHONE_CONFIRMED'})
        self.farmer.refresh_from_db()
        self.assertTrue(self.farmer.phone_verified)
        self.assertIsNotNone(self.farmer.phone_verified_at)
        event = self.case.events.get(action='PHONE_CONFIRMED')
        self.assertNotIn('9171234567', event.note)
        self.assertIn('number confirmed', self.client.get(f'/mao/case/{self.case.pk}/').content.decode())

    def test_other_town_cannot_confirm(self):
        self.client.force_login(self.other_mao_user)
        r = self.client.post(f'/mao/case/{self.case.pk}/act/', {'action': 'PHONE_CONFIRMED'})
        self.assertEqual(r.status_code, 404)
        self.farmer.refresh_from_db()
        self.assertFalse(self.farmer.phone_verified)

    def test_no_number_no_confirm(self):
        User.objects.filter(pk=self.farmer.pk).update(phone=None)
        with self.assertRaises(services.InvalidAction):
            services.confirm_phone(self.case, self.mao_user)
        self.farmer.refresh_from_db()
        self.assertFalse(self.farmer.phone_verified)

    def test_changing_the_number_clears_the_confirmation(self):
        services.confirm_phone(self.case, self.mao_user)
        farmer = User.objects.get(pk=self.farmer.pk)  # as the next request would load it
        self.assertTrue(farmer.phone_verified)
        farmer.phone = '+639189999999'
        farmer.save()
        self.assertFalse(User.objects.get(pk=self.farmer.pk).phone_verified)

    def test_admin_tick_sets_the_time(self):
        self.client.force_login(self.admin)
        url = f'/admin/accounts/user/{self.farmer.pk}/change/'
        page = self.client.get(url)
        self.assertEqual(page.status_code, 200)
        form = page.context['adminform'].form
        data = {k: v for k, v in form.initial.items() if v is not None and k not in ('password', 'groups', 'user_permissions', 'profile_image', 'last_login', 'phone_verified_at')}
        data.update({'phone_verified': 'on', 'is_active': 'on', 'email': self.farmer.email, 'name': self.farmer.name,
                     'phone': self.farmer.phone, 'role': self.farmer.role})
        data.pop('is_staff', None)
        data.pop('is_superuser', None)
        data.pop('is_verified', None)
        r = self.client.post(url, data)
        self.assertIn(r.status_code, (200, 302))
        self.farmer.refresh_from_db()
        self.assertTrue(self.farmer.phone_verified, getattr(r, 'context', None) and r.context.get('errors'))
        self.assertIsNotNone(self.farmer.phone_verified_at)

    def test_office_pages_have_the_how_it_works_panel(self):
        self.client.force_login(self.mao_user)
        page = self.client.get('/mao/').content.decode()
        self.assertIn('These farmers are waiting for your check.', page)
        page = self.client.get(f'/mao/case/{self.case.pk}/').content.decode()
        self.assertIn('Verify when the farm is real.', page)
        self.assertIn('This guide never presses a button.', page)
