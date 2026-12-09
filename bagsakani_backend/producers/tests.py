import io
import shutil
import tempfile
from datetime import date, datetime, timedelta
from decimal import Decimal
from unittest import mock

from django.contrib.auth.models import Permission
from django.core.files.uploadedfile import SimpleUploadedFile
from django.core.management import call_command
from django.test import TestCase, override_settings
from django.urls import reverse
from django.utils import timezone
from rest_framework import serializers
from rest_framework.test import APIClient

from accounts.models import User
from notifications.models import Notification
from sellers.models import SellerProfile

from . import gate, registry, services
from .models import (
    MAOStaff, Municipality, ProducerSettings, ProducerVerification as PV, RegistryEntry,
)

_MEDIA = tempfile.mkdtemp(prefix='producers-tests-')


def jpeg(name='photo.jpg', color=(40, 120, 60)):
    from PIL import Image
    buf = io.BytesIO()
    Image.new('RGB', (40, 40), color).save(buf, format='JPEG')
    return SimpleUploadedFile(name, buf.getvalue(), content_type='image/jpeg')


def csv_file(text, name='list.csv'):
    return SimpleUploadedFile(name, text.encode('utf-8'), content_type='text/csv')


class Base(TestCase):

    @classmethod
    def tearDownClass(cls):
        super().tearDownClass()
        shutil.rmtree(_MEDIA, ignore_errors=True)

    def setUp(self):
        self.dingle = Municipality.objects.create(name='Dingle', province='Iloilo', is_active=True)
        self.dumangas = Municipality.objects.create(name='Dumangas', province='Iloilo', is_active=True)
        self.closed = Municipality.objects.create(name='Malay', province='Aklan', is_active=False)
        self.mao_user = User.objects.create_user(email='mao@dingle.gov.ph', name='Dingle MAO', password='pw-Strong-123')
        self.mao = MAOStaff.objects.create(user=self.mao_user, municipality=self.dingle, role=MAOStaff.Role.HEAD)
        self.other_mao_user = User.objects.create_user(email='mao@dumangas.gov.ph', name='Dumangas MAO', password='pw-Strong-123')
        MAOStaff.objects.create(user=self.other_mao_user, municipality=self.dumangas)
        self.admin = User.objects.create_superuser(email='boss@bagsakani.ph', name='Boss', password='pw-Strong-123')
        self.farmer, self.seller = self.make_farmer('juan@example.com', 'Juan Dela Cruz')

    def make_farmer(self, email, name):
        user = User.objects.create_user(email=email, name=name, password='pw-Strong-123')
        seller = SellerProfile.objects.create(user=user, shop_name=f'{name} Farm', owner_name=name)
        return user, seller

    def submit(self, user=None, seller=None, **overrides):
        data = {
            'sectors': ['CROPS'], 'id_type': PV.IdType.RSBSA, 'reference_number': '06-30-12-008-00001',
            'full_name': 'Juan Dela Cruz', 'municipality': self.dingle, 'barangay': 'Poblacion',
        }
        data.update(overrides)
        return services.submit(user or self.farmer, seller or self.seller, data)

    def load_list(self, town=None, text=None):
        text = text or (
            'reference_number,full_name,barangay,birth_date,sectors\n'
            '06-30-12-008-00001,Juan Dela Cruz,Poblacion,1970-05-21,CROPS\n'
            '06-30-12-008-00002,Maria Santos,Bita-og,,CROPS;LIVESTOCK\n'
        )
        return registry.import_csv(csv_file(text), town or self.dingle, 'RSBSA', 'MAO_UPLOAD', self.mao_user)


class RoutingAndMatchingTests(Base):

    def test_town_with_mao_goes_to_mao(self):
        v = self.submit()
        self.assertEqual(v.route, PV.Route.MAO)
        self.assertEqual(v.status, PV.Status.SUBMITTED)
        self.assertEqual(v.reference_number, '06301200800001')
        self.assertEqual(v.reference_last4, '0001')

    def test_town_without_mao_goes_straight_to_admin(self):
        quiet = Municipality.objects.create(name='Banate', province='Iloilo', is_active=True)
        v = self.submit(municipality=quiet)
        self.assertEqual(v.route, PV.Route.ADMIN)
        self.assertEqual(v.escalation_reason, PV.EscalationReason.NO_MAO)

    def test_one_open_case_per_person(self):
        self.submit()
        with self.assertRaises(services.InvalidAction):
            self.submit()

    def test_registry_match_levels(self):
        self.load_list()
        self.assertEqual(self.submit().registry_match, PV.RegistryMatch.EXACT)
        PV.objects.all().delete()
        self.assertEqual(self.submit(full_name='Juan D. Cruz').registry_match, PV.RegistryMatch.NUMBER_ONLY)
        PV.objects.all().delete()
        self.assertEqual(
            self.submit(reference_number='9999', full_name='Maria Santos').registry_match, PV.RegistryMatch.NAME_ONLY,
        )
        PV.objects.all().delete()
        self.assertEqual(
            self.submit(reference_number='1234', full_name='Nobody Here').registry_match, PV.RegistryMatch.NONE,
        )

    def test_name_order_and_case_do_not_matter(self):
        self.load_list()
        v = self.submit(full_name='dela cruz, JUAN', reference_number='063012008 00001')
        self.assertEqual(v.registry_match, PV.RegistryMatch.EXACT)


class DecisionTests(Base):

    def test_verify_approves_seller_and_notifies(self):
        v = self.submit()
        services.decide(v, self.mao_user, 'VERIFY')
        self.seller.refresh_from_db()
        self.assertTrue(self.seller.is_approved)
        v.refresh_from_db()
        self.assertEqual(v.decided_by_role, 'MAO')
        self.assertTrue(Notification.objects.filter(recipient=self.farmer, title='You are verified').exists())
        self.assertEqual(services.current_clearance(self.farmer)[0], PV.Status.VERIFIED)

    def test_barangay_certificate_alone_cannot_be_fully_verified(self):
        v = self.submit(id_type=PV.IdType.BARANGAY_CERT, reference_number='')
        with self.assertRaises(services.InvalidAction):
            services.decide(v, self.mao_user, 'VERIFY')

    def test_provisional_needs_evidence(self):
        v = self.submit(id_type=PV.IdType.OTHER_GOV_ID, reference_number='')
        with self.assertRaises(services.InvalidAction):
            services.decide(v, self.mao_user, 'PROVISIONAL')
        services.schedule_field_visit(v, self.mao_user, date.today() + timedelta(days=2))
        services.record_field_visit(v, self.mao_user, 'Saw 1 ha of rice and 2 carabaos.')
        v = services.decide(v, self.mao_user, 'PROVISIONAL')
        self.assertEqual(v.status, PV.Status.PROVISIONAL)
        self.assertAlmostEqual(
            (v.provisional_until - timezone.now()).days, ProducerSettings.get().provisional_days - 1, delta=1,
        )
        self.seller.refresh_from_db()
        self.assertTrue(self.seller.is_approved)

    def test_provisional_with_barangay_endorsement(self):
        v = self.submit(id_type=PV.IdType.OTHER_GOV_ID, reference_number='', endorsement_type='BARANGAY_CERT')
        self.assertEqual(services.decide(v, self.admin, 'PROVISIONAL').status, PV.Status.PROVISIONAL)

    def test_reason_required_for_needs_more_and_reject(self):
        v = self.submit()
        for decision in ('NEEDS_MORE', 'REJECT'):
            with self.assertRaises(services.InvalidAction):
                services.decide(v, self.mao_user, decision, reason='  ')

    def test_reject_stops_selling(self):
        v = self.submit()
        services.decide(v, self.mao_user, 'REJECT', reason='This number belongs to someone else.')
        self.seller.refresh_from_db()
        self.assertEqual(self.seller.status, SellerProfile.Status.REJECTED)
        self.assertEqual(self.seller.rejection_reason, 'This number belongs to someone else.')

    def test_rejected_upgrade_keeps_valid_provisional(self):
        v = self.submit(id_type=PV.IdType.COOP_MEMBER, reference_number='')
        services.decide(v, self.mao_user, 'PROVISIONAL')
        upgrade = self.submit()
        services.decide(upgrade, self.mao_user, 'REJECT', reason='Number not readable.')
        self.seller.refresh_from_db()
        self.assertTrue(self.seller.is_approved)

    def test_decided_case_cannot_be_decided_again(self):
        v = self.submit()
        services.decide(v, self.mao_user, 'VERIFY')
        with self.assertRaises(services.InvalidAction):
            services.decide(v, self.mao_user, 'REJECT', reason='x')

    def test_other_town_mao_cannot_act_but_admin_can(self):
        v = self.submit()
        with self.assertRaises(services.NotAllowed):
            services.decide(v, self.other_mao_user, 'VERIFY')
        with self.assertRaises(services.NotAllowed):
            services.decide(v, self.farmer, 'VERIFY')
        self.assertEqual(services.decide(v, self.admin, 'VERIFY').decided_by_role, 'ADMIN')

    def test_backup_permission_without_superuser(self):
        helper = User.objects.create_user(email='helper@bagsakani.ph', name='Helper', password='pw-Strong-123')
        helper.user_permissions.add(Permission.objects.get(codename='review_any_producer'))
        helper = User.objects.get(pk=helper.pk)
        v = self.submit()
        self.assertEqual(services.decide(v, helper, 'VERIFY').decided_by_role, 'ADMIN')

    def test_history_is_recorded(self):
        v = self.submit()
        services.start_review(v, self.mao_user)
        services.decide(v, self.mao_user, 'VERIFY', notes='Checked the logbook.')
        actions = list(v.events.values_list('action', flat=True))
        self.assertEqual(actions, ['SUBMITTED', 'REVIEW_STARTED', 'VERIFY'])


class EscalationAndExpiryTests(Base):

    def _age(self, v, when):
        PV.objects.filter(pk=v.pk).update(submitted_at=when)
        v.refresh_from_db()

    def test_working_days(self):
        friday = timezone.make_aware(datetime(2026, 12, 4, 10, 0))   # Fri, Manila 18:00
        next_wed = timezone.make_aware(datetime(2026, 12, 9, 10, 0))
        self.assertEqual(services.working_days_between(friday, next_wed), 3)  # Mon, Tue, Wed

    def test_sla_escalation(self):
        v = self.submit()
        now = timezone.now()
        self.assertEqual(services.escalate_overdue(now), 0)
        self._age(v, now - timedelta(days=8))
        self.assertEqual(services.escalate_overdue(now), 1)
        v.refresh_from_db()
        self.assertEqual((v.route, v.escalation_reason), (PV.Route.ADMIN, PV.EscalationReason.SLA))
        # The MAO may still act after escalation.
        self.assertEqual(services.decide(v, self.mao_user, 'VERIFY').status, PV.Status.VERIFIED)

    def test_mao_action_restarts_the_clock(self):
        v = self.submit()
        self._age(v, timezone.now() - timedelta(days=8))
        services.start_review(v, self.mao_user)
        self.assertEqual(services.escalate_overdue(), 0)

    def test_town_losing_its_mao_escalates(self):
        v = self.submit()
        self.mao.is_active = False
        self.mao.save()
        services.escalate_overdue()
        v.refresh_from_db()
        self.assertEqual(v.escalation_reason, PV.EscalationReason.NO_MAO)

    def test_mao_can_send_to_admin(self):
        v = services.send_to_admin(self.submit(), self.mao_user, 'Farms in Pototan.')
        self.assertEqual(v.escalation_reason, PV.EscalationReason.MAO_REQUEST)

    def test_provisional_expiry_pauses_selling(self):
        v = self.submit(id_type=PV.IdType.COOP_MEMBER, reference_number='')
        services.decide(v, self.mao_user, 'PROVISIONAL')
        later = timezone.now() + timedelta(days=ProducerSettings.get().provisional_days + 1)
        self.assertEqual(services.expire_provisionals(later), 1)
        v.refresh_from_db()
        self.seller.refresh_from_db()
        self.assertEqual(v.status, PV.Status.EXPIRED)
        self.assertEqual(self.seller.status, SellerProfile.Status.PENDING)

    def test_reminder_sent_once(self):
        v = self.submit(id_type=PV.IdType.COOP_MEMBER, reference_number='')
        v = services.decide(v, self.mao_user, 'PROVISIONAL')
        when = v.provisional_until - timedelta(days=13, hours=12)
        self.assertEqual(services.remind_provisionals(when), 1)
        self.assertEqual(services.remind_provisionals(when), 0)

    def test_cron_command_runs(self):
        out = io.StringIO()
        call_command('escalate_producer_verifications', stdout=out)
        self.assertIn('escalated=0', out.getvalue())


class RegistryImportTests(Base):

    def test_reupload_is_idempotent_and_updates_changes(self):
        first = self.load_list()
        self.assertEqual((first.rows_created, first.rows_unchanged), (2, 0))
        second = self.load_list()
        self.assertEqual((second.rows_created, second.rows_updated, second.rows_unchanged), (0, 0, 2))
        third = self.load_list(text=(
            'reference_number,full_name,barangay\n'
            '063012008-00001,Juan Dela Cruz,Bagong Barrio\n'
        ))
        self.assertEqual(third.rows_updated, 1)
        self.assertEqual(RegistryEntry.objects.count(), 2)

    def test_bad_rows_are_reported_not_fatal(self):
        result = self.load_list(text=(
            'reference_number,full_name,birth_date\n'
            ',No Number,\n'
            '111,,\n'
            '222,Ok Person,31/31/1990\n'
            '222,Same Number,\n'
        ))
        self.assertEqual(result.rows_created, 1)
        self.assertEqual(len(result.errors), 4)

    def test_missing_columns_refused(self):
        with self.assertRaises(registry.ImportRefused):
            self.load_list(text='name,number\nA,1\n')


@override_settings(MEDIA_ROOT=_MEDIA)
class GateTests(Base):

    def _provisional(self):
        v = self.submit(id_type=PV.IdType.COOP_MEMBER, reference_number='')
        services.decide(v, self.mao_user, 'PROVISIONAL')
        self.seller.refresh_from_db()

    def test_listing_limit_for_provisional(self):
        from products.models import Product
        self._provisional()
        limit = ProducerSettings.get().provisional_max_listings
        for i in range(limit):
            Product.objects.create(seller=self.seller, name=f'P{i}', price=10, quantity=5)
        with self.assertRaises(serializers.ValidationError):
            gate.check_provisional_listing_limit(self.seller)

    def test_order_value_limit_for_provisional(self):
        from products.models import Product
        self._provisional()
        product = Product.objects.create(seller=self.seller, name='Rice', price=10, quantity=5)
        cap = ProducerSettings.get().provisional_max_order_value
        gate.check_provisional_order_value([(product, cap)])
        with self.assertRaises(serializers.ValidationError):
            gate.check_provisional_order_value([(product, cap), (product, Decimal('0.01'))])

    def test_verified_and_legacy_sellers_have_no_limits(self):
        from products.models import Product
        legacy_user, legacy = self.make_farmer('old@example.com', 'Old Seller')
        legacy.status = SellerProfile.Status.APPROVED
        legacy.save()
        product = Product.objects.create(seller=legacy, name='Corn', price=10, quantity=5)
        gate.check_provisional_order_value([(product, Decimal('999999'))])
        gate.check_provisional_listing_limit(legacy)

    def test_legacy_admin_approval_is_recorded(self):
        client = APIClient()
        client.force_authenticate(self.admin)
        response = client.post(f'/api/admin/sellers/{self.seller.pk}/approve/')
        self.assertEqual(response.status_code, 200)
        case = PV.objects.get(user=self.farmer)
        self.assertEqual((case.status, case.decided_by_role, case.route), ('VERIFIED', 'ADMIN', 'ADMIN'))
        self.assertTrue(case.events.filter(action='ADMIN_SELLER_APPROVAL').exists())

    def test_legacy_admin_rejection_closes_open_case(self):
        self.submit()
        client = APIClient()
        client.force_authenticate(self.admin)
        client.post(f'/api/admin/sellers/{self.seller.pk}/reject/', {'reason': 'Not a farmer.'}, format='json')
        self.assertEqual(PV.objects.get(user=self.farmer).status, PV.Status.REJECTED)


@override_settings(MEDIA_ROOT=_MEDIA)
class AppApiTests(Base):

    def setUp(self):
        super().setUp()
        self.client = APIClient()
        self.client.force_authenticate(self.farmer)

    def test_municipalities_only_open_towns(self):
        names = {m['name'] for m in APIClient().get('/api/producers/municipalities/').json()}
        self.assertEqual(names, {'Dingle', 'Dumangas'})

    def test_status_before_anything(self):
        body = self.client.get('/api/producers/verification/').json()
        self.assertIsNone(body['status'])
        self.assertTrue(body['can_submit'])
        self.assertFalse(body['can_sell'])

    def _post(self, **extra):
        data = {
            'sectors': 'CROPS,LIVESTOCK', 'id_type': 'RSBSA', 'reference_number': '06-30-12-008-00001',
            'full_name': 'Juan Dela Cruz', 'municipality_id': self.dingle.pk, 'barangay': 'Poblacion',
            'id_photo': jpeg('id.jpg'), 'place_photo': jpeg('farm.jpg'),
            'place_latitude': '10.999000', 'place_longitude': '122.670000',
        }
        data.update(extra)
        return self.client.post('/api/producers/verification/', data, format='multipart')

    def test_submit_and_status(self):
        response = self._post()
        self.assertEqual(response.status_code, 201, response.content)
        body = response.json()
        self.assertEqual(body['status'], 'SUBMITTED')
        self.assertFalse(body['can_submit'])
        self.assertEqual(body['verification']['sectors'], ['CROPS', 'LIVESTOCK'])
        self.assertNotIn('registry_match', body['verification'])
        self.assertTrue(body['verification']['reference_number_masked'].endswith('0001'))
        self.assertEqual(self._post().status_code, 409)

    def test_rsbsa_needs_number_and_photos(self):
        self.assertEqual(self._post(reference_number='').status_code, 400)
        self.assertEqual(self._post(place_photo='').status_code, 400)

    def test_closed_town_refused(self):
        self.assertEqual(self._post(municipality_id=self.closed.pk).status_code, 400)

    def test_needs_seller_profile_first(self):
        stranger = User.objects.create_user(email='buyer@example.com', name='Buyer', password='pw-Strong-123')
        client = APIClient()
        client.force_authenticate(stranger)
        self.assertEqual(client.get('/api/producers/status/').status_code, 200)
        response = client.post('/api/producers/verification/', {}, format='multipart')
        self.assertEqual(response.status_code, 409)

    def test_how_to_register(self):
        self.assertIn('steps', APIClient().get('/api/producers/how-to-register/?lang=fil').json())


@override_settings(MEDIA_ROOT=_MEDIA)
class PortalTests(Base):

    def setUp(self):
        super().setUp()
        self.case = services.submit(self.farmer, self.seller, {
            'sectors': ['CROPS'], 'id_type': 'RSBSA', 'reference_number': '1', 'full_name': 'Juan Dela Cruz',
            'municipality': self.dingle, 'barangay': 'Poblacion', 'id_photo': jpeg('id.jpg'),
        })
        other_user, other_seller = self.make_farmer('pedro@example.com', 'Pedro Reyes')
        self.other_case = services.submit(other_user, other_seller, {
            'sectors': ['FISHERIES'], 'id_type': 'FISHR', 'reference_number': '2', 'full_name': 'Pedro Reyes',
            'municipality': self.dumangas, 'barangay': 'Sapao',
        })

    def test_login_required(self):
        response = self.client.get('/mao/')
        self.assertEqual(response.status_code, 302)
        self.assertIn('/mao/login/', response['Location'])

    def test_login_page_and_sign_in(self):
        self.assertEqual(self.client.get('/mao/login/').status_code, 200)
        response = self.client.post('/mao/login/', {'username': 'mao@dingle.gov.ph', 'password': 'pw-Strong-123'})
        self.assertRedirects(response, '/mao/', fetch_redirect_response=False)

    def test_login_is_rate_limited(self):
        from django.core.cache import cache
        cache.clear()
        for _ in range(8):
            self.client.post('/mao/login/', {'username': 'mao@dingle.gov.ph', 'password': 'wrong'})
        response = self.client.post('/mao/login/', {'username': 'mao@dingle.gov.ph', 'password': 'pw-Strong-123'})
        self.assertEqual(response.status_code, 429)
        cache.clear()

    def test_mao_sees_only_own_town(self):
        self.client.force_login(self.mao_user)
        page = self.client.get('/mao/').content.decode()
        self.assertIn('Juan Dela Cruz', page)
        self.assertNotIn('Pedro Reyes', page)
        self.assertEqual(self.client.get(f'/mao/case/{self.other_case.pk}/').status_code, 404)
        self.assertEqual(self.client.get(f'/mao/case/{self.other_case.pk}/file/id/').status_code, 404)
        self.assertEqual(
            self.client.post(f'/mao/case/{self.other_case.pk}/act/', {'action': 'VERIFY'}).status_code, 404,
        )
        self.other_case.refresh_from_db()
        self.assertEqual(self.other_case.status, PV.Status.SUBMITTED)

    def test_mao_opens_and_verifies(self):
        self.client.force_login(self.mao_user)
        self.assertEqual(self.client.get(f'/mao/case/{self.case.pk}/').status_code, 200)
        self.case.refresh_from_db()
        self.assertEqual(self.case.status, PV.Status.IN_REVIEW)
        self.assertEqual(self.client.get(f'/mao/case/{self.case.pk}/file/id/').status_code, 200)
        self.client.post(f'/mao/case/{self.case.pk}/act/', {'action': 'VERIFY'})
        self.case.refresh_from_db()
        self.assertEqual(self.case.status, PV.Status.VERIFIED)

    def test_farmer_and_buyers_cannot_use_portal(self):
        self.client.force_login(self.farmer)
        self.assertEqual(self.client.get('/mao/').status_code, 403)
        self.assertEqual(self.client.get('/ops/producers/').status_code, 403)

    def test_mao_cannot_open_ops(self):
        self.client.force_login(self.mao_user)
        self.assertEqual(self.client.get('/ops/producers/').status_code, 403)
        self.assertEqual(self.client.get('/ops/producers/staff/').status_code, 403)

    def test_ops_sees_every_town_escalated_first(self):
        self.client.force_login(self.admin)
        page = self.client.get('/ops/producers/').content.decode()
        self.assertIn('Juan Dela Cruz', page)
        self.assertIn('Pedro Reyes', page)
        self.assertEqual(self.client.get(f'/ops/producers/case/{self.other_case.pk}/').status_code, 200)

    def test_mao_registry_upload_is_own_town(self):
        self.client.force_login(self.mao_user)
        response = self.client.post('/mao/official-list/', {
            'registry_type': 'RSBSA',
            'file': csv_file('reference_number,full_name\nA-1,Ana Lim\n'),
            # A municipality field is ignored for the MAO form.
            'municipality': self.dumangas.pk,
        })
        self.assertEqual(response.status_code, 200)
        entry = RegistryEntry.objects.get()
        self.assertEqual(entry.municipality, self.dingle)
        self.assertEqual(self.client.get('/mao/official-list-template.csv').status_code, 200)

    def test_ops_invites_staff_with_set_password_link(self):
        self.client.force_login(self.admin)
        response = self.client.post('/ops/producers/staff/', {
            'do': 'invite', 'email': 'NEW@Banate.gov.ph', 'name': 'New Officer',
            'municipality': self.closed.pk, 'role': 'OFFICER',
        })
        self.assertEqual(response.status_code, 200)
        self.assertIn('/mao/set-password/', response.content.decode())
        member = MAOStaff.objects.get(user__email='new@banate.gov.ph')
        self.assertEqual(member.municipality, self.closed)
        self.assertFalse(member.user.is_staff)

    def test_invite_never_resets_an_existing_password(self):
        self.client.force_login(self.admin)
        response = self.client.post('/ops/producers/staff/', {
            'do': 'invite', 'email': self.farmer.email, 'name': 'Juan', 'municipality': self.closed.pk, 'role': 'OFFICER',
        }, follow=True)
        self.assertNotIn('/mao/set-password/', response.content.decode())

    def test_every_page_renders(self):
        services.decide(self.case, self.admin, 'VERIFY')
        self.client.force_login(self.mao_user)
        for url in ('/mao/', f'/mao/case/{self.case.pk}/', '/mao/official-list/?q=juan', '/mao/producers/'):
            self.assertEqual(self.client.get(url).status_code, 200, url)
        self.client.force_login(self.admin)
        for url in ('/ops/producers/', f'/ops/producers/case/{self.case.pk}/', '/ops/producers/official-list/?q=1',
                    '/ops/producers/producers/', '/ops/producers/towns/', '/ops/producers/staff/',
                    '/ops/producers/settings/'):
            self.assertEqual(self.client.get(url).status_code, 200, url)

    def test_ops_settings_and_towns(self):
        self.client.force_login(self.admin)
        self.client.post('/ops/producers/settings/', {
            'sla_working_days': 5, 'provisional_days': 60, 'provisional_max_listings': 3,
            'provisional_max_order_value': '2000.00',
        })
        self.assertEqual(ProducerSettings.get().sla_working_days, 5)
        self.client.post('/ops/producers/towns/', {'municipality': self.closed.pk, 'is_active': '1'})
        self.closed.refresh_from_db()
        self.assertTrue(self.closed.is_active)
        self.assertEqual(self.client.get('/ops/producers/towns/').status_code, 200)


@override_settings(MEDIA_ROOT=_MEDIA)
class AccountDeletionTests(Base):

    def test_deleting_the_account_erases_producer_papers(self):
        from accounts.deletion import delete_account
        v = services.submit(self.farmer, self.seller, {
            'sectors': ['CROPS'], 'id_type': 'RSBSA', 'reference_number': '06-30-1', 'full_name': 'Juan Dela Cruz',
            'municipality': self.dingle, 'barangay': 'Poblacion', 'id_photo': jpeg('id.jpg'),
            'birth_date': date(1970, 1, 1),
        })
        path = v.id_photo.path
        delete_account(self.farmer)
        v.refresh_from_db()
        self.assertEqual((v.status, v.full_name, v.reference_number, v.birth_date), ('REJECTED', 'Deleted account', '', None))
        self.assertFalse(v.id_photo)
        import os
        self.assertFalse(os.path.exists(path))

    def test_deleted_mao_loses_access(self):
        from accounts.deletion import delete_account
        delete_account(self.mao_user)
        self.assertFalse(MAOStaff.objects.get(pk=self.mao.pk).is_active)


class SeedTests(TestCase):

    def test_seed_is_idempotent_and_opens_pilot_towns(self):
        call_command('seed_municipalities', stdout=io.StringIO())
        count = Municipality.objects.count()
        call_command('seed_municipalities', stdout=io.StringIO())
        self.assertEqual(Municipality.objects.count(), count)
        self.assertEqual(Municipality.objects.filter(province='Iloilo').count(), 44)
        self.assertEqual(Municipality.objects.filter(province='Aklan').count(), 17)
        self.assertEqual(Municipality.objects.filter(province='Antique').count(), 18)
        self.assertEqual(Municipality.objects.filter(province='Capiz').count(), 17)
        self.assertEqual(Municipality.objects.filter(province='Guimaras').count(), 5)
        open_towns = set(Municipality.objects.filter(is_active=True).values_list('name', flat=True))
        from config.district4_boundaries import ILOILO_4TH_DISTRICT_NAMES
        self.assertEqual(open_towns, set(ILOILO_4TH_DISTRICT_NAMES))
