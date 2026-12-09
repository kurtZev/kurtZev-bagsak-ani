import io
import os
import shutil
import tempfile
from datetime import date, datetime, timedelta
from decimal import Decimal
from unittest import mock

from django.contrib.auth.models import Permission
from django.core.files.uploadedfile import SimpleUploadedFile
from django.core.management import call_command
from django.test import TestCase, TransactionTestCase, override_settings
from django.urls import reverse
from django.utils import timezone
from rest_framework import serializers
from rest_framework.test import APIClient

from accounts.models import User
from notifications.models import Notification
from sellers.models import SellerProfile

from . import gate, registry, services
from .models import (
    Barangay, LocalPriceReport, Municipality, OfficeStaff, ProducerSettings, ProducerVerification as PV,
    Province, Region, RegistryEntry,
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
        self.wv = Region.objects.create(code='0600000000', name='Region VI (Western Visayas)')
        self.nir = Region.objects.create(code='1800000000', name='Negros Island Region (NIR)')
        self.iloilo = Province.objects.create(code='0603000000', name='Iloilo', region=self.wv)
        self.aklan = Province.objects.create(code='0600400000', name='Aklan', region=self.wv)
        self.negocc = Province.objects.create(code='1804500000', name='Negros Occidental', region=self.nir)
        self.dingle = self.town('Dingle', '0603018000', self.iloilo, True)
        self.dumangas = self.town('Dumangas', '0603020000', self.iloilo, True)
        self.closed = self.town('Malay', '0600413000', self.aklan, False)
        self.iloilo_city = Municipality.objects.create(
            name='City of Iloilo', province='Iloilo', region=self.wv.name, psgc_code='0631000000',
            psgc_region=self.wv, psgc_province=None, kind=Municipality.Kind.HUC, is_active=True,
        )
        self.bago = self.town('City of Bago', '1804502000', self.negocc, True)
        self.poblacion = Barangay.objects.create(code='0603018001', name='Poblacion', municipality=self.dingle)
        self.mao_user = User.objects.create_user(email='mao@dingle.gov.ph', name='Dingle MAO', password='pw-Strong-123')
        self.mao = OfficeStaff.objects.create(user=self.mao_user, municipality=self.dingle, role=OfficeStaff.Role.HEAD)
        self.other_mao_user = User.objects.create_user(email='mao@dumangas.gov.ph', name='Dumangas MAO', password='pw-Strong-123')
        OfficeStaff.objects.create(user=self.other_mao_user, municipality=self.dumangas)
        self.admin = User.objects.create_superuser(email='boss@bagsakani.ph', name='Boss', password='pw-Strong-123')
        self.farmer, self.seller = self.make_farmer('juan@example.com', 'Juan Dela Cruz')

    def town(self, name, code, province, active):
        return Municipality.objects.create(
            name=name, province=province.name, region=province.region.name, psgc_code=code,
            psgc_region=province.region, psgc_province=province, is_active=active,
        )

    def office(self, email, **scope):
        user = User.objects.create_user(email=email, name=email.split('@')[0], password='pw-Strong-123')
        OfficeStaff.objects.create(user=user, **scope)
        return user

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
        quiet = self.town('Banate', '0603007000', self.iloilo, True)
        v = self.submit(municipality=quiet)
        self.assertEqual(v.route, PV.Route.ADMIN)
        # No MAO and Iloilo has no PAO in this test either: the admin is told both were missing.
        self.assertEqual(v.escalation_reason, PV.EscalationReason.NO_PAO)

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
        self.assertEqual((v.route, v.escalation_reason), (PV.Route.ADMIN, PV.EscalationReason.NO_PAO))

    def test_mao_can_send_to_admin(self):
        v = services.send_up(self.submit(), self.mao_user, 'Farms in Pototan.')
        self.assertEqual(v.route, PV.Route.ADMIN)  # no PAO in Iloilo in this test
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
        self.assertEqual(names, {'Dingle', 'Dumangas', 'City of Iloilo', 'City of Bago'})
        body = APIClient().get(f'/api/producers/municipalities/?province_id={self.iloilo.pk}').json()
        self.assertEqual({m['name'] for m in body}, {'Dingle', 'Dumangas'})
        self.assertEqual(body[0]['region_id'], self.wv.pk)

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
        # Another town's id (tampered hidden field) is refused.
        self.client.post('/mao/official-list/', {
            'registry_type': 'RSBSA', 'file': csv_file('reference_number,full_name\nA-1,Ana Lim\n'),
            'municipality': self.dumangas.pk,
        })
        self.assertFalse(RegistryEntry.objects.exists())
        response = self.client.post('/mao/official-list/', {
            'registry_type': 'RSBSA', 'file': csv_file('reference_number,full_name\nA-1,Ana Lim\n'),
            'municipality': self.dingle.pk,
        })
        self.assertEqual(response.status_code, 200)
        entry = RegistryEntry.objects.get()
        self.assertEqual(entry.municipality, self.dingle)
        self.assertEqual(self.client.get('/mao/official-list-template.csv').status_code, 200)

    def test_ops_invites_staff_with_set_password_link(self):
        self.client.force_login(self.admin)
        response = self.client.post('/ops/producers/staff/', {
            'do': 'invite', 'email': 'NEW@Banate.gov.ph', 'name': 'New Officer', 'level': 'MAO',
            'municipality': self.closed.pk, 'role': 'OFFICER',
        })
        self.assertEqual(response.status_code, 200)
        self.assertIn('/mao/set-password/', response.content.decode())
        member = OfficeStaff.objects.get(user__email='new@banate.gov.ph')
        self.assertEqual(member.municipality, self.closed)
        self.assertFalse(member.user.is_staff)

    def test_invite_never_resets_an_existing_password(self):
        self.client.force_login(self.admin)
        response = self.client.post('/ops/producers/staff/', {
            'do': 'invite', 'email': self.farmer.email, 'name': 'Juan', 'level': 'MAO', 'municipality': self.closed.pk, 'role': 'OFFICER',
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
        self.assertFalse(OfficeStaff.objects.get(pk=self.mao.pk).is_active)


class OfficeChainTests(Base):
    """MAO -> PAO -> admin, plus the DA regional office."""

    def setUp(self):
        super().setUp()
        self.pao_user = self.office('pao@iloilo.gov.ph', level='PAO', province=self.iloilo)
        self.da_user = self.office('da6@da.gov.ph', level='DA_REGION', region=self.wv)
        self.banate = self.town('Banate', '0603007000', self.iloilo, True)

    def test_town_without_mao_goes_to_the_pao(self):
        v = self.submit(municipality=self.banate)
        self.assertEqual((v.route, v.escalation_reason), (PV.Route.PAO, PV.EscalationReason.NO_MAO))
        self.assertEqual(services.decide(v, self.pao_user, 'VERIFY').decided_by_role, 'PAO')

    def test_no_mao_and_no_pao_goes_to_admin(self):
        lezo = self.town('Lezo', '0600408000', self.aklan, True)
        v = self.submit(municipality=lezo)
        self.assertEqual((v.route, v.escalation_reason), (PV.Route.ADMIN, PV.EscalationReason.NO_PAO))

    def test_independent_city_skips_the_pao(self):
        v = self.submit(municipality=self.iloilo_city)
        self.assertEqual((v.route, v.escalation_reason), (PV.Route.ADMIN, PV.EscalationReason.NO_MAO))
        with self.assertRaises(services.NotAllowed):
            services.decide(v, self.pao_user, 'VERIFY')  # the PAO does not cover a HUC
        self.assertEqual(services.decide(v, self.da_user, 'VERIFY').decided_by_role, 'DA')

    def test_sla_moves_one_level_per_run(self):
        v = self.submit()
        PV.objects.filter(pk=v.pk).update(submitted_at=timezone.now() - timedelta(days=8))
        services.escalate_overdue()
        v.refresh_from_db()
        self.assertEqual((v.route, v.escalation_reason), (PV.Route.PAO, PV.EscalationReason.SLA))
        self.assertEqual(services.escalate_overdue(), 0)  # the PAO gets its own SLA
        PV.objects.filter(pk=v.pk).update(escalated_at=timezone.now() - timedelta(days=8))
        services.escalate_overdue()
        v.refresh_from_db()
        self.assertEqual(v.route, PV.Route.ADMIN)

    def test_pao_action_restarts_its_clock(self):
        v = self.submit(municipality=self.banate)
        PV.objects.filter(pk=v.pk).update(escalated_at=timezone.now() - timedelta(days=8))
        services.start_review(v, self.pao_user)
        self.assertEqual(services.escalate_overdue(), 0)

    def test_send_up_twice(self):
        v = services.send_up(self.submit(), self.mao_user)
        self.assertEqual((v.route, v.escalation_reason), (PV.Route.PAO, PV.EscalationReason.MAO_REQUEST))
        with self.assertRaises(services.InvalidAction):
            services.send_up(v, self.mao_user)  # no longer the MAO's
        v = services.send_up(v, self.pao_user)
        self.assertEqual((v.route, v.escalation_reason), (PV.Route.ADMIN, PV.EscalationReason.PAO_REQUEST))

    def test_pao_and_da_scopes(self):
        aklan_pao = self.office('pao@aklan.gov.ph', level='PAO', province=self.aklan)
        nir_da = self.office('da@nir.gov.ph', level='DA_REGION', region=self.nir)
        v = self.submit()
        for outsider in (aklan_pao, nir_da):
            with self.assertRaises(services.NotAllowed):
                services.decide(v, outsider, 'VERIFY')
        other_user, other_seller = self.make_farmer('negros@example.com', 'Nena Negros')
        bago_case = self.submit(user=other_user, seller=other_seller, municipality=self.bago)
        self.assertEqual(services.decide(bago_case, nir_da, 'VERIFY').decided_by_role, 'DA')

    def test_one_scope_per_level_enforced(self):
        from django.db import IntegrityError
        user = User.objects.create_user(email='x@x.ph', name='X', password='pw-Strong-123')
        with self.assertRaises(IntegrityError):
            OfficeStaff.objects.create(user=user, level='PAO', municipality=self.dingle)

    def test_portal_scoping_by_level(self):
        other_user, other_seller = self.make_farmer('aklan@example.com', 'Ana Aklan')
        aklan_case = self.submit(user=other_user, seller=other_seller, municipality=self.closed, full_name='Ana Aklan')
        dumangas_user, dumangas_seller = self.make_farmer('d@example.com', 'Dodong Dumangas')
        dumangas_case = self.submit(
            user=dumangas_user, seller=dumangas_seller, municipality=self.dumangas, full_name='Dodong Dumangas',
        )
        mine = self.submit()
        self.client.force_login(self.pao_user)
        page = self.client.get('/mao/').content.decode()
        self.assertIn('Juan Dela Cruz', page)
        self.assertIn('Dodong Dumangas', page)
        self.assertNotIn('Ana Aklan', page)
        self.assertEqual(self.client.get(f'/mao/case/{aklan_case.pk}/').status_code, 404)
        self.assertEqual(self.client.get(f'/mao/case/{dumangas_case.pk}/').status_code, 200)
        self.client.force_login(self.da_user)
        page = self.client.get('/mao/').content.decode()
        self.assertIn('Ana Aklan', page)
        self.client.force_login(self.mao_user)
        self.assertEqual(self.client.get(f'/mao/case/{dumangas_case.pk}/').status_code, 404)
        self.assertEqual(self.client.get(f'/mao/case/{mine.pk}/').status_code, 200)

    def test_portal_send_up(self):
        v = self.submit()
        self.client.force_login(self.mao_user)
        self.client.post(f'/mao/case/{v.pk}/act/', {'action': 'SEND_UP', 'notes': 'Not sure.'})
        v.refresh_from_db()
        self.assertEqual(v.route, PV.Route.PAO)

    def test_invite_pao_and_da(self):
        self.client.force_login(self.admin)
        self.client.post('/ops/producers/staff/', {
            'do': 'invite', 'email': 'pao@capiz.gov.ph', 'name': 'Capiz PAO', 'level': 'PAO',
            'province': self.aklan.pk, 'role': 'HEAD',
        })
        self.assertEqual(OfficeStaff.objects.get(user__email='pao@capiz.gov.ph').province, self.aklan)
        response = self.client.post('/ops/producers/staff/', {
            'do': 'invite', 'email': 'da@x.gov.ph', 'name': 'DA', 'level': 'DA_REGION', 'role': 'HEAD',
        })
        self.assertFalse(OfficeStaff.objects.filter(user__email='da@x.gov.ph').exists())
        self.assertIn('Choose the area', response.content.decode())


@override_settings(MEDIA_ROOT=_MEDIA)
class GeographyApiTests(Base):

    def test_regions_provinces_barangays(self):
        client = APIClient()
        self.assertEqual(len(client.get('/api/producers/regions/').json()), 2)
        provinces = client.get(f'/api/producers/provinces/?region={self.nir.pk}').json()
        self.assertEqual([p['name'] for p in provinces], ['Negros Occidental'])
        barangays = client.get(f'/api/producers/barangays/?municipality={self.dingle.pk}&q=pob').json()
        self.assertEqual(barangays, [{'id': self.poblacion.pk, 'code': '0603018001', 'name': 'Poblacion'}])
        self.assertEqual(client.get('/api/producers/barangays/').json(), [])

    def test_all_towns_needs_an_area_or_search(self):
        client = APIClient()
        self.assertEqual(client.get('/api/producers/municipalities/?all=1').json(), [])
        names = {m['name'] for m in client.get(f'/api/producers/municipalities/?all=1&province_id={self.aklan.pk}').json()}
        self.assertEqual(names, {'Malay'})

    def _post(self, client, **extra):
        data = {
            'sectors': 'CROPS', 'id_type': 'RSBSA', 'reference_number': '06-30-1', 'full_name': 'Juan Dela Cruz',
            'municipality_id': self.dingle.pk, 'id_photo': jpeg('id.jpg'), 'place_photo': jpeg('farm.jpg'),
        }
        data.update(extra)
        return client.post('/api/producers/verification/', data, format='multipart')

    def test_barangay_from_the_list(self):
        client = APIClient()
        client.force_authenticate(self.farmer)
        bad = self.town('Zarraga', '0603047000', self.iloilo, True)
        other = Barangay.objects.create(code='0603047001', name='Balud', municipality=bad)
        self.assertEqual(self._post(client, barangay_id=other.pk).status_code, 400)
        self.assertEqual(self._post(client).status_code, 400)  # neither picked nor typed
        response = self._post(client, barangay_id=self.poblacion.pk)
        self.assertEqual(response.status_code, 201, response.content)
        self.assertEqual(response.json()['verification']['barangay_id'], self.poblacion.pk)
        self.assertEqual(PV.objects.get().barangay, 'Poblacion')

    def test_barangay_typed_when_missing(self):
        client = APIClient()
        client.force_authenticate(self.farmer)
        response = self._post(client, barangay='Bagong Sitio')
        self.assertEqual(response.status_code, 201, response.content)
        v = PV.objects.get()
        self.assertIsNone(v.barangay_ref)
        self.assertEqual(v.barangay, 'Bagong Sitio')


class TownRolloutTests(Base):

    def test_bulk_open_and_close_by_province_and_region(self):
        self.client.force_login(self.admin)
        self.client.post('/ops/producers/towns/', {'do': 'bulk', 'province': self.aklan.pk, 'is_active': '1'})
        self.closed.refresh_from_db()
        self.assertTrue(self.closed.is_active)
        self.client.post('/ops/producers/towns/', {'do': 'bulk', 'region': self.wv.pk, 'is_active': '0'})
        self.assertEqual(Municipality.objects.filter(psgc_region=self.wv, is_active=True).count(), 0)
        self.assertTrue(Municipality.objects.get(pk=self.bago.pk).is_active)  # other region untouched
        for url in ('/ops/producers/towns/', f'/ops/producers/towns/?region={self.wv.pk}',
                    f'/ops/producers/towns/?region={self.wv.pk}&province={self.iloilo.pk}', '/ops/producers/towns/?q=din'):
            self.assertEqual(self.client.get(url).status_code, 200, url)

    def test_office_staff_cannot_bulk_open(self):
        self.client.force_login(self.mao_user)
        self.assertEqual(
            self.client.post('/ops/producers/towns/', {'do': 'bulk', 'region': self.wv.pk, 'is_active': '1'}).status_code, 403,
        )


class LocalPriceTests(Base):

    def setUp(self):
        super().setUp()
        from catalog.models import Commodity
        # Seeded by catalog migration 0002.
        self.tomato = Commodity.objects.get(code='tomato')

    def test_add_price_in_portal(self):
        self.client.force_login(self.mao_user)
        self.assertEqual(self.client.get('/mao/prices/').status_code, 200)
        data = {'do': 'add', 'municipality': self.dingle.pk, 'commodity': self.tomato.pk, 'market_name': 'Dingle Market',
                'observed_on': '2026-12-01', 'unit': 'kg', 'price_low': '60', 'price_high': '80', 'price_prevailing': '70'}
        self.client.post('/mao/prices/', data)
        self.client.post('/mao/prices/', {**data, 'price_prevailing': '75'})
        report = LocalPriceReport.objects.get()
        self.assertEqual((report.price_prevailing, report.reporter_level), (Decimal('75.00'), 'MAO'))

    def test_mao_cannot_report_for_another_town(self):
        self.client.force_login(self.mao_user)
        self.client.post('/mao/prices/', {
            'do': 'add', 'municipality': self.dumangas.pk, 'commodity': self.tomato.pk, 'market_name': 'X',
            'observed_on': '2026-12-01', 'unit': 'kg', 'price_prevailing': '70',
        })
        self.assertFalse(LocalPriceReport.objects.exists())

    def test_bad_price_order_refused(self):
        self.client.force_login(self.mao_user)
        self.client.post('/mao/prices/', {
            'do': 'add', 'municipality': self.dingle.pk, 'commodity': self.tomato.pk, 'market_name': 'X',
            'observed_on': '2026-12-01', 'unit': 'kg', 'price_low': '90', 'price_high': '80',
        })
        self.assertFalse(LocalPriceReport.objects.exists())

    def test_csv_upload_by_pao_for_a_town_in_the_province(self):
        pao = self.office('pao2@iloilo.gov.ph', level='PAO', province=self.iloilo)
        self.client.force_login(pao)
        text = ('commodity_code,market_name,date,unit,low,high,prevailing\n'
                'tomato,Dumangas Market,2026-12-01,kg,55,75,65\n'
                'unknown,Dumangas Market,2026-12-01,kg,1,2,1\n'
                'tomato,Dumangas Market,2099-01-01,kg,1,2,1\n')
        for _ in range(2):
            self.client.post('/mao/prices/', {'do': 'upload', 'municipality': self.dumangas.pk, 'file': csv_file(text)})
        report = LocalPriceReport.objects.get()
        self.assertEqual((report.municipality, report.source, report.reporter_level), (self.dumangas, 'CSV', 'PAO'))
        self.client.post('/mao/prices/', {'do': 'upload', 'municipality': self.closed.pk, 'file': csv_file(text)})
        self.assertEqual(LocalPriceReport.objects.count(), 1)  # Aklan is outside this PAO's province
        self.assertEqual(self.client.get('/mao/local-prices-template.csv').status_code, 200)


class PsgcImportTests(TestCase):

    ROWS = [
        {'code': '0600000000', 'level': 'Reg', 'name': 'Region VI (Western Visayas)'},
        {'code': '0603000000', 'level': 'Prov', 'name': 'Iloilo'},
        {'code': '0603018000', 'level': 'Mun', 'name': 'Dingle', 'display_province': 'Iloilo'},
        {'code': '0603018001', 'level': 'Bgy', 'name': 'Abangay', 'urban_rural': 'R'},
        {'code': '0631000000', 'level': 'City', 'name': 'City of Iloilo', 'city_class': 'HUC', 'display_province': 'Iloilo'},
        {'code': '0631000001', 'level': 'Bgy', 'name': 'Arevalo', 'urban_rural': 'U'},
        {'code': '0603037000', 'level': 'City', 'name': 'City of Passi', 'city_class': 'CC', 'display_province': 'Iloilo'},
        {'code': '0600600000', 'level': 'Prov', 'name': 'Antique'},
        {'code': '0600618000', 'level': 'Mun', 'name': 'San Jose', 'display_province': 'Antique'},
        {'code': '1300000000', 'level': 'Reg', 'name': 'National Capital Region (NCR)'},
        {'code': '1380600000', 'level': 'City', 'name': 'City of Manila', 'city_class': 'HUC', 'display_province': 'Metro Manila'},
        {'code': '1380601000', 'level': 'SubMun', 'name': 'Tondo I/II'},
        {'code': '1380601001', 'level': 'Bgy', 'name': 'Barangay 1', 'urban_rural': 'U'},
    ]

    def rows(self, **changes):
        out = []
        for r in self.ROWS:
            row = {'city_class': '', 'display_province': '', 'urban_rural': '', **r}
            row.update(changes.get(r['code'], {}))
            out.append(row)
        return out

    def test_levels_parents_and_special_cases(self):
        from . import psgc
        report = psgc.import_rows(self.rows(), '3Q-2026')
        self.assertEqual((report['regions'], report['provinces'], report['towns'], report['barangays']), (2, 2, 5, 3))
        iloilo_city = Municipality.objects.get(psgc_code='0631000000')
        self.assertIsNone(iloilo_city.psgc_province)
        self.assertEqual((iloilo_city.province, iloilo_city.kind), ('Iloilo', 'HUC'))
        self.assertEqual(Municipality.objects.get(psgc_code='0603018000').psgc_province.name, 'Iloilo')
        self.assertEqual(Barangay.objects.get(code='1380601001').municipality.name, 'City of Manila')
        self.assertFalse(Municipality.objects.filter(name='Tondo I/II').exists())

    def test_idempotent_and_updates_names(self):
        from . import psgc
        psgc.import_rows(self.rows(), '3Q-2026')
        again = psgc.import_rows(self.rows(), '3Q-2026')
        self.assertEqual((again['towns_created'], again['towns_updated'], again['barangays_created'], again['barangays_updated']), (0, 0, 0, 0))
        renamed = psgc.import_rows(self.rows(**{'0603018001': {'name': 'Abang-ay'}}), '4Q-2026')
        self.assertEqual(Barangay.objects.get(code='0603018001').name, 'Abang-ay')
        self.assertEqual(Municipality.objects.count(), 5)
        self.assertGreater(renamed['towns_updated'], 0)  # release label changed

    def test_existing_hand_typed_rows_are_matched_by_name(self):
        from . import psgc
        alias = Municipality.objects.create(name='San Jose de Buenavista', province='Antique')
        passi = Municipality.objects.create(name='Passi City', province='Iloilo', is_active=True)
        city = Municipality.objects.create(name='Iloilo City', province='Iloilo', kind='HUC')
        odd = Municipality.objects.create(name='Unknown (set by admin)', province='Unknown')
        report = psgc.import_rows(self.rows(), '3Q-2026')
        passi.refresh_from_db()
        city.refresh_from_db()
        self.assertEqual((passi.psgc_code, passi.name, passi.is_active), ('0603037000', 'City of Passi', True))
        self.assertEqual(city.psgc_code, '0631000000')
        self.assertEqual(len(report['matched_by_name']), 3)
        alias.refresh_from_db()
        self.assertEqual((alias.psgc_code, alias.name), ('0600618000', 'San Jose'))
        self.assertEqual(report['unmatched_existing'], [f'Unknown (set by admin), Unknown (id {odd.pk})'])

    def test_xlsx_reader(self):
        """A tiny workbook in the PSA layout goes through rows_from_xlsx."""
        import zipfile
        from . import psgc
        cells = [
            ['', '10-digit PSGC', 'Name', 'Correspondence Code', 'Geographic Level', 'Old names', 'City Class'],
            ['', '0600000000', 'Region VI (Western Visayas)', '060000000', 'Reg', '', ''],
            ['', '0603000000', 'Iloilo', '063000000', 'Prov', '', ''],
            ['', '0631000000', 'City of Iloilo', '063022000', 'City', '', 'HUC'],
        ]

        def cell(ref, value):
            return f'<c r="{ref}" t="inlineStr"><is><t>{value}</t></is></c>'
        rows_xml = ''.join(
            f'<row r="{i + 1}">' + ''.join(cell(f'{chr(65 + j)}{i + 1}', v) for j, v in enumerate(r) if v) + '</row>'
            for i, r in enumerate(cells)
        )
        path = os.path.join(_MEDIA, 'tiny.xlsx')
        os.makedirs(_MEDIA, exist_ok=True)
        ns = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'
        rel_ns = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'
        with zipfile.ZipFile(path, 'w') as z:
            z.writestr('xl/workbook.xml', f'<workbook xmlns="{ns}" xmlns:r="{rel_ns}"><sheets><sheet name="PSGC" sheetId="1" r:id="rId1"/></sheets></workbook>')
            z.writestr('xl/_rels/workbook.xml.rels', '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>')
            z.writestr('xl/worksheets/sheet1.xml', f'<worksheet xmlns="{ns}"><sheetData>{rows_xml}</sheetData></worksheet>')
        rows = psgc.rows_from_xlsx(path)
        city = [r for r in rows if r['code'] == '0631000000'][0]
        self.assertEqual((city['level'], city['city_class'], city['display_province']), ('City', 'HUC', 'Iloilo'))


class BundledPsgcTests(TestCase):
    """The committed fixture: the whole country, no network."""

    def test_full_import_counts_and_pilot(self):
        out = io.StringIO()
        call_command('seed_municipalities', stdout=out)
        self.assertEqual(Region.objects.count(), 18)
        self.assertEqual(Province.objects.count(), 82)
        self.assertEqual(Municipality.objects.exclude(psgc_code='').count(), 1642)
        self.assertEqual(Barangay.objects.count(), 42010)
        nir = Region.objects.get(code='1800000000')
        self.assertEqual(
            set(nir.provinces.values_list('name', flat=True)), {'Negros Occidental', 'Negros Oriental', 'Siquijor'},
        )
        bacolod = Municipality.objects.get(name='City of Bacolod')
        self.assertEqual((bacolod.psgc_region, bacolod.psgc_province, bacolod.province), (nir, None, 'Negros Occidental'))
        # Region VI after Negros Occidental moved to NIR: Aklan 17, Antique 18, Capiz 17,
        # Guimaras 5, Iloilo 43, City of Iloilo.
        self.assertEqual(Municipality.objects.filter(psgc_region__code='0600000000').count(), 101)
        opened = set(Municipality.objects.filter(is_active=True).values_list('name', flat=True))
        self.assertEqual(opened, {'City of Passi', 'Anilao', 'Banate', 'Barotac Nuevo', 'Dingle', 'Dueñas', 'Dumangas', 'San Enrique'})
        # Idempotent: a second run changes nothing and opens nothing new.
        out = io.StringIO()
        call_command('import_psgc', open_pilot=True, stdout=out)
        self.assertIn('0 new, 0 updated', out.getvalue())
        self.assertEqual(Municipality.objects.filter(is_active=True).count(), 8)


class OfficeStaffMigrationTests(TransactionTestCase):
    """0002 turns every MAOStaff row into an OfficeStaff row (level MAO) before dropping the table."""

    def test_existing_mao_staff_survive(self):
        from django.db import connection
        from django.db.migrations.executor import MigrationExecutor
        executor = MigrationExecutor(connection)
        executor.migrate([('producers', '0001_initial')])
        old_apps = executor.loader.project_state([('producers', '0001_initial')]).apps
        UserOld = old_apps.get_model('accounts', 'User')
        user = UserOld.objects.create(email='old-mao@dingle.gov.ph', name='Old MAO', password='!')
        town = old_apps.get_model('producers', 'Municipality').objects.create(name='Dingle', province='Iloilo')
        old_apps.get_model('producers', 'MAOStaff').objects.create(user=user, municipality=town, role='HEAD')
        executor = MigrationExecutor(connection)
        executor.loader.build_graph()
        executor.migrate(executor.loader.graph.leaf_nodes())
        staff = OfficeStaff.objects.get(user_id=user.pk)
        self.assertEqual((staff.level, staff.municipality_id, staff.role, staff.is_active), ('MAO', town.pk, 'HEAD', True))


class PriceBridgeTests(TestCase):
    """MAO market reports reach the price service as town-level prices."""

    def test_report_becomes_a_town_price(self):
        from catalog.models import Commodity
        from prices.models import PriceObservation
        from producers.local_prices import save_report
        from producers.models import Municipality, Province, Region
        from producers.price_area import resolve

        region = Region.objects.create(code='0600000000', name='Region VI (Western Visayas)')
        province = Province.objects.create(code='0603000000', name='Iloilo', region=region)
        town = Municipality.objects.create(name='Dingle', province='Iloilo', psgc_code='0603016000',
                                           psgc_region=region, psgc_province=province, is_active=True)
        area = resolve('0603016000')
        self.assertEqual((area.municipality_name, area.province_name, area.region_code), ('Dingle', 'Iloilo', '0600000000'))
        tomato = Commodity.objects.get(code='tomato')
        save_report({'municipality': town, 'commodity': tomato, 'market_name': 'Dingle Public Market',
                     'observed_on': timezone.localdate(), 'unit': 'kg', 'price_prevailing': Decimal('60')},
                    None, 'MAO', 'PORTAL')
        obs = PriceObservation.objects.get(commodity=tomato, municipality_code='0603016000')
        self.assertEqual(obs.prevailing, Decimal('60'))
