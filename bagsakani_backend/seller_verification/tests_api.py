"""
Seller identity verification end to end, through the API and the admin.

ID Analyzer is replaced by ``FakeIDAnalyzer``, which returns provider-shaped
responses (tests_id_analyzer.scan_response / face_response) through the real
normalization code. The mobile number is marked verified on the User the way
/api/auth/firebase/phone/verify/ does after Firebase Phone Authentication
(that endpoint is tested in accounts.tests_firebase_phone). No test calls a
real provider.

    start -> mobile confirm -> document -> selfie -> PENDING_ADMIN_REVIEW
          -> admin approve / reject / request resubmission
"""
import io
import shutil
import tempfile
from datetime import timedelta
from unittest import mock

from django.contrib.auth import get_user_model
from django.contrib.auth.models import Permission
from django.core.cache import caches
from django.core.files.uploadedfile import SimpleUploadedFile
from django.db import connection
from django.test import TestCase, override_settings
from django.urls import reverse
from django.utils import timezone
from PIL import Image as PILImage
from rest_framework.test import APIClient

from accounts.tests_rate_limiting import THROTTLE_ON, with_rates
from notifications.models import Notification
from seller_verification.errors import ReviewError
from seller_verification.models import SellerVerification, SellerVerificationEvent
from seller_verification.services import id_analyzer_service as provider
from seller_verification.services import workflow
from seller_verification.tests_id_analyzer import FAKE_KEY, face_response, scan_response
from sellers.models import SellerProfile

User = get_user_model()
Status = SellerVerification.Status

BASE = '/api/seller-verification/'
START, DOCUMENT, SELFIE = BASE + 'start/', BASE + 'document/', BASE + 'selfie/'
CONFIRM, STATUS = BASE + 'mobile/confirm/', BASE + 'status/'

PROVIDER_SETTINGS = dict(
    ID_ANALYZER_API_KEY=FAKE_KEY,
    ID_ANALYZER_PROFILE_ID='test-profile',
    ID_ANALYZER_BASE_URL='https://api2.idanalyzer.com',
    # Most tests cover the full flow; MobileStepOffTests covers the default.
    SELLER_VERIFICATION_MOBILE_STEP=True,
)


def image_file(name='id.jpg', size=(1000, 640), color=(40, 120, 200)):
    buf = io.BytesIO()
    PILImage.new('RGB', size, color).save(buf, format='JPEG')
    return SimpleUploadedFile(name, buf.getvalue(), content_type='image/jpeg')


class FakeIDAnalyzer:
    """Stands in for IDAnalyzerClient; queue raw responses or exceptions."""

    def __init__(self):
        self.documents = []
        self.faces = []
        self.document_calls = []
        self.face_calls = []

    def _next(self, queue, default):
        item = queue.pop(0) if queue else default
        if isinstance(item, Exception):
            raise item
        return item

    def verify_document(self, front, back=None, **kwargs):
        self.document_calls.append({'front': front, 'back': back, **kwargs})
        raw = self._next(self.documents, scan_response())
        return provider.normalize_document_response(raw, expected_country=kwargs.get('expected_country', 'PH'),
                                                    expected_type=kwargs.get('restrict_type', ''))

    def verify_face(self, reference, frames, **kwargs):
        self.face_calls.append({'reference': reference, 'frames': frames, **kwargs})
        return provider.normalize_face_response(self._next(self.faces, face_response()))


@override_settings(MEDIA_ROOT=tempfile.mkdtemp(prefix='bagsakani-test-media-sv-'), **PROVIDER_SETTINGS)
class VerificationTestBase(TestCase):

    @classmethod
    def tearDownClass(cls):
        from django.conf import settings
        shutil.rmtree(settings.MEDIA_ROOT, ignore_errors=True)
        super().tearDownClass()

    def setUp(self):
        self.fake = FakeIDAnalyzer()
        patcher = mock.patch('seller_verification.services.id_analyzer_service.get_client', return_value=self.fake)
        patcher.start()
        self.addCleanup(patcher.stop)

        self.user, self.seller = self.make_seller('seller@example.com', 'Juan Santos Dela Cruz')
        self.client = APIClient()
        self.client.force_authenticate(self.user)

    def make_seller(self, email, name, status=SellerProfile.Status.APPROVED):
        user = User.objects.create_user(email=email, name=name, password='StrongPassword123!',
                                        role=User.Role.SELLER)
        seller = SellerProfile.objects.create(user=user, shop_name=f'{name} Farm', owner_name=name, status=status)
        return user, seller

    # ── Flow helpers ─────────────────────────────────────────────────────

    def start(self, mobile=True, **data):
        """Starts; with ``mobile`` also passes the first step (the phone)."""
        response = self.client.post(START, data, format='json')
        if mobile and response.status_code == 200 and response.data['verification']['current_step'] == 'MOBILE':
            self.verify_phone()
            response = self.confirm_mobile()
            assert response.status_code == 200, response.data
        return response

    def verify_phone(self, user=None, number='+639171234567'):
        """What /api/auth/firebase/phone/verify/ saves after Firebase confirmed the code."""
        user = user or self.user
        user.phone = number
        user.phone_verified = True
        user.phone_verified_at = timezone.now()
        user.save()

    def confirm_mobile(self, **data):
        return self.client.post(CONFIRM, data, format='json')

    def upload_document(self, document_type='PH_NATIONAL_ID', back=True, **extra):
        data = {'document_type': document_type, 'document_front': image_file('front.jpg')}
        if back:
            data['document_back'] = image_file('back.jpg')
        data.update(extra)
        return self.client.post(DOCUMENT, data, format='multipart')

    def upload_selfie(self, frames=1):
        files = [image_file(f'selfie{i}.jpg', size=(480, 640)) for i in range(frames)]
        return self.client.post(SELFIE, {'selfie': files}, format='multipart')

    def complete_flow(self):
        self.assertEqual(self.start().status_code, 200)
        self.assertEqual(self.upload_document().status_code, 200)
        response = self.upload_selfie()
        self.assertEqual(response.status_code, 200, response.data)
        return SellerVerification.objects.get(user=self.user, status=Status.PENDING_ADMIN_REVIEW)

    def verification(self):
        return SellerVerification.objects.filter(user=self.user).latest('created_at')


class AuthenticationAndAuthorizationTests(VerificationTestBase):

    def test_every_endpoint_requires_sign_in(self):
        anonymous = APIClient()
        for url in (START, CONFIRM, DOCUMENT, SELFIE):
            self.assertEqual(anonymous.post(url, {}).status_code, 401, url)
        self.assertEqual(anonymous.get(STATUS).status_code, 401)

    def test_buyer_without_seller_profile_cannot_start(self):
        buyer = User.objects.create_user(email='buyer@example.com', name='Buyer', password='StrongPassword123!')
        client = APIClient()
        client.force_authenticate(buyer)
        response = client.post(START, {}, format='json')
        self.assertEqual(response.status_code, 403)
        self.assertEqual(response.data['error_code'], 'NOT_A_SELLER')
        status_response = client.get(STATUS)
        self.assertEqual(status_response.data['status'], 'NOT_STARTED')
        self.assertFalse(status_response.data['is_seller'])

    def test_rejected_seller_application_cannot_start(self):
        user, _ = self.make_seller('rejected@example.com', 'Rejected', status=SellerProfile.Status.REJECTED)
        client = APIClient()
        client.force_authenticate(user)
        self.assertEqual(client.post(START, {}, format='json').data['error_code'], 'NOT_A_SELLER')

    def test_users_only_ever_see_and_change_their_own_verification(self):
        self.complete_flow()
        other, _ = self.make_seller('other@example.com', 'Other Seller')
        client = APIClient()
        client.force_authenticate(other)

        status_response = client.get(STATUS)
        self.assertEqual(status_response.data['status'], 'NOT_STARTED')
        self.assertIsNone(status_response.data['verification'])
        # Writes act on the caller's own (missing) verification, never another's.
        response = client.post(CONFIRM, {}, format='json')
        self.assertEqual(response.data['error_code'], 'NOT_STARTED')
        # There is no way to name another user's verification in a request.
        response = client.post(START, {'user': self.user.pk, 'verification': 1}, format='json')
        self.assertEqual(response.status_code, 200)
        self.assertEqual(SellerVerification.objects.get(user=other).user, other)
        self.assertEqual(self.verification().status, Status.PENDING_ADMIN_REVIEW)

    def test_status_never_returns_extracted_identity_data_or_keys(self):
        self.complete_flow()
        body = str(self.client.get(STATUS).data)
        for secret in ('DELA CRUZ', '1980', '1234-5678', '3456', '9171234567', FAKE_KEY, 'test-profile'):
            self.assertNotIn(secret, body)
        self.assertIn('4567', body)  # the masked number's last four digits only


class FlowTests(VerificationTestBase):

    def test_start_creates_in_progress_verification_at_mobile_step(self):
        response = self.start(mobile=False)
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data['status'], 'IN_PROGRESS')
        self.assertEqual(response.data['verification']['current_step'], 'MOBILE')
        self.assertNotIn('sms_available', response.data)
        self.assertTrue(response.data['service_available'])
        self.assertTrue(any(d['code'] == 'PH_NATIONAL_ID' for d in response.data['supported_documents']))
        self.assertEqual(SellerVerificationEvent.objects.filter(action='STARTED').count(), 1)

    def test_start_twice_resumes_the_same_verification(self):
        first = self.start(mobile=False).data['verification']['id']
        self.assertEqual(self.start(mobile=False).data['verification']['id'], first)
        self.assertEqual(SellerVerification.objects.filter(user=self.user).count(), 1)

    def test_document_success_moves_to_selfie_and_stores_only_minimum_data(self):
        self.start()
        response = self.upload_document()
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data['result']['outcome'], 'PASSED')
        self.assertTrue(response.data['result']['can_continue'])

        call = self.fake.document_calls[0]
        self.assertEqual(call['restrict_type'], 'I')
        self.assertEqual(call['expected_country'], 'PH')
        self.assertIsNotNone(call['back'])

        v = self.verification()
        self.assertEqual(v.current_step, 'SELFIE')
        self.assertTrue(v.document_verified)
        self.assertTrue(v.document_ocr_succeeded)
        self.assertTrue(v.document_authenticity_passed)
        self.assertEqual(v.id_analyzer_reference, 'txn-doc-1')
        self.assertEqual(v.id_name, 'JUAN SANTOS DELA CRUZ')
        self.assertEqual(v.id_date_of_birth, '1980-05-17')
        self.assertEqual(v.id_number_last4, '3456')
        self.assertTrue(v.id_number_hash)
        self.assertTrue(v.document_image)

        # The full ID number is stored nowhere; name and birth date are encrypted.
        with connection.cursor() as cursor:
            cursor.execute(
                'SELECT id_name, id_date_of_birth FROM seller_verification_sellerverification WHERE id = %s', [v.pk],
            )
            raw_name, raw_dob = cursor.fetchone()
        self.assertNotIn('DELA CRUZ', raw_name)
        self.assertNotIn('1980', raw_dob)
        for field in SellerVerification._meta.fields:
            value = getattr(v, field.attname)
            self.assertNotIn('1234567890123456', str(value).replace('-', ''), field.name)

    def test_provider_review_continues_but_is_flagged(self):
        self.start()
        self.fake.documents.append(scan_response(decision='review',
                                                 warnings=[{'code': 'LOW_TEXT_CONFIDENCE', 'decision': 'review'}]))
        response = self.upload_document()
        self.assertEqual(response.data['result']['outcome'], 'REVIEW')
        v = self.verification()
        self.assertEqual(v.current_step, 'SELFIE')
        self.assertFalse(v.document_verified)
        self.assertTrue(v.document_review_required)

    def test_provider_rejections_keep_the_seller_on_the_document_step(self):
        self.start()
        cases = [
            (scan_response(decision='reject', warnings=['FAKE_ID']), 'FAILED'),
            (scan_response(decision='reject', warnings=['UNRECOGNIZED_DOCUMENT'], name='', number='', dob='',
                           country='', doc_type=''), 'UNSUPPORTED'),
            (scan_response(decision='reject', warnings=['DOCUMENT_EXPIRED']), 'EXPIRED'),
            (scan_response(decision='reject', warnings=['IMAGE_TOO_BLURRY'], name='', number='', dob=''), 'RETAKE'),
        ]
        for raw, outcome in cases:
            self.fake.documents.append(raw)
            response = self.upload_document()
            self.assertEqual(response.status_code, 200)
            self.assertEqual(response.data['result']['outcome'], outcome)
            self.assertFalse(response.data['result']['can_continue'])
            # Friendly text, never the provider's warning code.
            self.assertNotIn('FAKE_ID', response.data['result']['message'])
            v = self.verification()
            self.assertEqual(v.current_step, 'DOCUMENT')
            self.assertFalse(v.document_image)
            self.assertEqual(v.id_name, '')
        self.assertEqual(self.verification().document_attempts, 4)

    def test_provider_timeout_and_outage(self):
        self.start()
        self.fake.documents.append(provider.IDAnalyzerTimeout())
        response = self.upload_document()
        self.assertEqual(response.status_code, 503)
        self.assertEqual(response.data['error_code'], 'PROVIDER_TIMEOUT')

        self.fake.documents.append(provider.IDAnalyzerUnavailable())
        response = self.upload_document()
        self.assertEqual(response.data['error_code'], 'PROVIDER_UNAVAILABLE')

        v = self.verification()
        self.assertEqual(v.document_attempts, 0)
        self.assertEqual(v.processing_step, '')  # the lock was released
        # The next try goes through.
        self.assertEqual(self.upload_document().data['result']['outcome'], 'PASSED')

    def test_provider_refusing_our_credentials_is_service_unavailable(self):
        self.start()
        self.fake.documents.append(provider.IDAnalyzerRequestRejected('ERROR_UNAUTHORIZED', http_status=401))
        response = self.upload_document()
        self.assertEqual(response.status_code, 503)
        self.assertEqual(response.data['error_code'], 'ID_VERIFICATION_UNAVAILABLE')
        self.assertNotIn('UNAUTHORIZED', str(response.data))

    @override_settings(ID_ANALYZER_API_KEY='')
    def test_missing_configuration(self):
        self.start()
        response = self.upload_document()
        self.assertEqual(response.status_code, 503)
        self.assertEqual(response.data['error_code'], 'ID_VERIFICATION_UNAVAILABLE')
        # Tests run with DEBUG off, i.e. like production: no setting names.
        self.assertNotIn('configuration', response.data)
        self.assertFalse(self.client.get(STATUS).data['service_available'])
        self.assertEqual(self.fake.document_calls, [])

    @override_settings(ID_ANALYZER_API_KEY='', DEBUG=True)
    def test_missing_configuration_names_the_setting_in_development(self):
        self.start()
        response = self.upload_document()
        self.assertEqual(response.data['configuration'], ['ID_ANALYZER_API_KEY is not set'])

    def test_document_upload_validation(self):
        self.start()
        bad = [
            {'document_type': 'US_PASSPORT', 'document_front': image_file()},
            {'document_type': 'PH_NATIONAL_ID'},
            {'document_type': 'PH_NATIONAL_ID',
             'document_front': SimpleUploadedFile('id.pdf', b'%PDF-1.4 x', content_type='application/pdf')},
            {'document_type': 'PH_NATIONAL_ID',
             'document_front': SimpleUploadedFile('id.jpg', b'not really an image', content_type='image/jpeg')},
            {'document_type': 'PH_NATIONAL_ID', 'document_front': image_file(size=(300, 200))},
        ]
        for data in bad:
            response = self.client.post(DOCUMENT, data, format='multipart')
            self.assertEqual(response.status_code, 400, data)
        self.assertEqual(self.fake.document_calls, [])

    @override_settings(SELLER_VERIFICATION_MAX_DOCUMENT_MB=0)
    def test_document_size_limit(self):
        self.start()
        self.assertEqual(self.upload_document().status_code, 400)

    def test_steps_must_be_taken_in_order(self):
        self.assertEqual(self.upload_document().data['error_code'], 'NOT_STARTED')
        self.start(mobile=False)
        # The phone comes first.
        self.assertEqual(self.upload_document().data['error_code'], 'WRONG_STEP')
        self.assertEqual(self.upload_selfie().data['error_code'], 'WRONG_STEP')
        self.verify_phone()
        self.assertEqual(self.confirm_mobile().status_code, 200)
        self.assertEqual(self.upload_selfie().data['error_code'], 'WRONG_STEP')
        self.assertEqual(self.confirm_mobile().data['error_code'], 'WRONG_STEP')

    def test_selfie_success_deletes_the_id_photo_and_submits_for_review(self):
        self.start()
        self.upload_document()
        stored_name = self.verification().document_image.name
        response = self.upload_selfie(frames=2)
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data['result']['outcome'], 'PASSED')

        call = self.fake.face_calls[0]
        self.assertEqual(len(call['frames']), 2)
        self.assertTrue(call['reference'])

        v = self.verification()
        self.assertEqual(v.status, Status.PENDING_ADMIN_REVIEW)
        self.assertEqual(v.current_step, 'REVIEW')
        self.assertTrue(v.face_match_verified)
        self.assertTrue(v.liveness_verified)
        self.assertEqual(v.selfie_reference, 'txn-face-1')
        self.assertFalse(v.document_image)
        self.assertFalse(v.document_image.storage.exists(stored_name))

    def test_face_mismatch(self):
        self.start()
        self.upload_document()
        self.fake.faces.append(face_response(decision='reject', warnings=['FACE_MISMATCH'], score=0.21))
        response = self.upload_selfie()
        self.assertEqual(response.data['result']['outcome'], 'FACE_MISMATCH')
        self.assertFalse(response.data['result']['can_continue'])
        v = self.verification()
        self.assertEqual(v.current_step, 'SELFIE')
        self.assertFalse(v.face_match_verified)
        self.assertTrue(v.document_image)  # kept for the retry

    def test_liveness_failure(self):
        self.start()
        self.upload_document()
        self.fake.faces.append(face_response(decision='reject', warnings=['FACE_LIVENESS_ERR']))
        response = self.upload_selfie()
        self.assertEqual(response.data['result']['outcome'], 'LIVENESS_FAILED')
        v = self.verification()
        self.assertFalse(v.liveness_verified)
        self.assertEqual(v.current_step, 'SELFIE')
        # A second, live selfie passes.
        self.assertEqual(self.upload_selfie().data['result']['outcome'], 'PASSED')

    def test_unreadable_id_face_sends_the_seller_back_to_the_document_step(self):
        self.start()
        self.upload_document()
        self.fake.faces.append(face_response(decision='reject', warnings=['DOCUMENT_FACE_NOT_FOUND']))
        response = self.upload_selfie()
        self.assertEqual(response.data['result']['outcome'], 'RETAKE_DOCUMENT')
        v = self.verification()
        self.assertEqual(v.current_step, 'DOCUMENT')
        self.assertFalse(v.document_verified)
        self.assertFalse(v.document_image)

    def test_expired_temporary_id_photo_requires_a_new_one(self):
        self.start()
        self.upload_document()
        SellerVerification.objects.filter(user=self.user).update(
            document_image_uploaded_at=timezone.now() - timedelta(hours=25),
        )
        response = self.upload_selfie()
        self.assertEqual(response.data['error_code'], 'DOCUMENT_REQUIRED')
        self.assertEqual(self.verification().current_step, 'DOCUMENT')
        self.assertEqual(self.fake.face_calls, [])

    def test_purge_command_removes_abandoned_id_photos(self):
        from django.core.management import call_command

        self.start()
        self.upload_document()
        v = self.verification()
        stored_name = v.document_image.name
        SellerVerification.objects.filter(pk=v.pk).update(
            document_image_uploaded_at=timezone.now() - timedelta(hours=30),
        )
        call_command('purge_seller_verification_images', stdout=io.StringIO())
        v.refresh_from_db()
        self.assertFalse(v.document_image)
        self.assertEqual(v.current_step, 'DOCUMENT')
        self.assertFalse(v.document_image.storage.exists(stored_name))
        self.assertTrue(v.events.filter(action='IMAGE_PURGED').exists())

    def test_full_flow_ends_in_pending_admin_review_not_approval(self):
        v = self.complete_flow()
        self.assertEqual(v.current_step, 'REVIEW')
        self.assertIsNotNone(v.submitted_at)
        self.assertTrue(v.document_verified and v.face_match_verified and v.liveness_verified and v.mobile_verified)
        self.seller.refresh_from_db()
        self.assertFalse(self.seller.identity_verified)
        self.assertEqual(self.client.get(STATUS).data['status'], 'PENDING_ADMIN_REVIEW')
        # Nothing can be resubmitted while under review.
        self.assertEqual(self.start().data['error_code'], 'UNDER_REVIEW')
        self.assertEqual(self.upload_document().data['error_code'], 'UNDER_REVIEW')
        self.assertEqual(self.confirm_mobile().data['error_code'], 'UNDER_REVIEW')

    def test_restart_clears_an_unfinished_attempt(self):
        self.start()
        self.upload_document()
        response = self.start(mobile=False, restart=True)
        self.assertEqual(response.data['verification']['current_step'], 'MOBILE')
        v = self.verification()
        self.assertFalse(v.document_image)
        self.assertEqual(v.id_name, '')
        self.assertFalse(v.mobile_verified)
        self.assertEqual(v.mobile_number, '')
        self.assertTrue(v.events.filter(action='RESTARTED').exists())


class MobileStepTests(VerificationTestBase):
    """The phone is verified by Firebase; this step only reads the User."""

    def setUp(self):
        super().setUp()
        self.start(mobile=False)

    def test_confirm_uses_the_firebase_verified_account_number(self):
        self.verify_phone(number='+639171234567')
        response = self.confirm_mobile()
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data['verification']['current_step'], 'DOCUMENT')
        self.assertEqual(response.data['verification']['mobile'], {
            'verified': True, 'number_masked': '+63 9•• ••• 4567',
        })
        v = self.verification()
        self.assertTrue(v.mobile_verified)
        self.assertIsNotNone(v.mobile_verified_at)
        self.assertEqual(v.mobile_number, '+639171234567')
        self.assertEqual(v.mobile_number_last4, '4567')
        self.assertTrue(v.mobile_number_hash)
        event = v.events.get(action='MOBILE_VERIFIED')
        self.assertEqual(event.details, {'method': 'firebase_phone_auth'})
        # Encrypted at rest.
        with connection.cursor() as cursor:
            cursor.execute(
                'SELECT mobile_number FROM seller_verification_sellerverification WHERE id = %s', [v.pk],
            )
            self.assertNotIn('9171234567', cursor.fetchone()[0])

    def test_an_unverified_phone_cannot_pass(self):
        self.user.phone = '+639171234567'
        self.user.save()
        response = self.confirm_mobile()
        self.assertEqual(response.status_code, 409)
        self.assertEqual(response.data['error_code'], 'PHONE_NOT_VERIFIED')
        v = self.verification()
        self.assertEqual(v.current_step, 'MOBILE')
        self.assertFalse(v.mobile_verified)

    def test_a_number_or_flag_sent_by_the_app_is_ignored(self):
        response = self.confirm_mobile(mobile_number='09170000000', mobile_verified=True, phone_verified=True)
        self.assertEqual(response.data['error_code'], 'PHONE_NOT_VERIFIED')
        self.verify_phone(number='+639171234567')
        self.confirm_mobile(mobile_number='09170000000')
        self.assertEqual(self.verification().mobile_number, '+639171234567')

    def test_changing_the_account_number_requires_verifying_it_again(self):
        self.verify_phone(number='+639171234567')
        self.user.phone = '09181112222'
        self.user.save()
        self.assertFalse(self.user.phone_verified)
        self.assertEqual(self.confirm_mobile().data['error_code'], 'PHONE_NOT_VERIFIED')

    def test_an_older_attempt_at_the_mobile_step_goes_to_review(self):
        # Started before the phone came first: ID and selfie already passed.
        SellerVerification.objects.filter(user=self.user).update(current_step='DOCUMENT')
        self.assertEqual(self.upload_document().status_code, 200)
        self.assertEqual(self.upload_selfie().status_code, 200)
        self.assertEqual(self.verification().current_step, 'MOBILE')

        self.verify_phone()
        response = self.confirm_mobile()
        self.assertEqual(response.status_code, 200, response.data)
        v = self.verification()
        self.assertEqual(v.status, Status.PENDING_ADMIN_REVIEW)
        self.assertEqual(v.current_step, 'REVIEW')
        self.assertTrue(v.mobile_verified)

    def test_the_old_sms_endpoints_are_gone(self):
        for url in (BASE + 'mobile/send/', BASE + 'mobile/verify/'):
            self.assertEqual(self.client.post(url, {}, format='json').status_code, 404)


class ConcurrencyTests(VerificationTestBase):

    def test_a_check_already_running_blocks_a_second_submission(self):
        self.start()
        SellerVerification.objects.filter(user=self.user).update(
            processing_step='DOCUMENT', processing_started_at=timezone.now(),
        )
        response = self.upload_document()
        self.assertEqual(response.status_code, 409)
        self.assertEqual(response.data['error_code'], 'VERIFICATION_BUSY')
        self.assertEqual(self.fake.document_calls, [])

    def test_a_stuck_lock_expires(self):
        self.start()
        SellerVerification.objects.filter(user=self.user).update(
            processing_step='DOCUMENT', processing_started_at=timezone.now() - timedelta(minutes=10),
        )
        self.assertEqual(self.upload_document().status_code, 200)

    def test_database_allows_only_one_open_verification_per_user(self):
        from django.db import IntegrityError, transaction
        self.start()
        with self.assertRaises(IntegrityError), transaction.atomic():
            SellerVerification.objects.create(user=self.user, seller=self.seller, status=Status.IN_PROGRESS)

    def test_admin_decision_during_a_running_check_wins(self):
        self.start()
        admin = User.objects.create_superuser(email='admin@example.com', name='Admin', password='x')

        def reject_meanwhile(*args, **kwargs):
            workflow.reject(self.verification(), admin, 'Not accepted.')
            return provider.normalize_document_response(scan_response(), expected_type='I')

        with mock.patch.object(self.fake, 'verify_document', side_effect=reject_meanwhile):
            response = self.upload_document()
        self.assertEqual(response.status_code, 409)
        v = self.verification()
        self.assertEqual(v.status, Status.REJECTED)
        self.assertFalse(v.document_image)


@override_settings(**PROVIDER_SETTINGS)
class RateLimitTests(VerificationTestBase):

    @THROTTLE_ON
    @with_rates(seller_verification_document='2/d')
    def test_document_checks_are_rate_limited_per_user(self):
        caches['throttle'].clear()
        self.start()
        self.fake.documents.extend([scan_response(decision='reject', warnings=['FAKE_ID'])] * 2)
        self.assertEqual(self.upload_document().status_code, 200)
        self.assertEqual(self.upload_document().status_code, 200)
        response = self.upload_document()
        self.assertEqual(response.status_code, 429)
        self.assertEqual(len(self.fake.document_calls), 2)

    @THROTTLE_ON
    @with_rates(seller_verification_mobile_confirm='3/h')
    def test_mobile_confirm_is_rate_limited(self):
        caches['throttle'].clear()
        self.start(mobile=False)
        for _ in range(3):
            self.confirm_mobile()
        self.assertEqual(self.confirm_mobile().status_code, 429)


@override_settings(SELLER_VERIFICATION_MOBILE_STEP=False)
class MobileStepOffTests(VerificationTestBase):
    """The default while Firebase SMS needs the paid plan: ID -> selfie -> review."""

    def setUp(self):
        super().setUp()
        self.admin = User.objects.create_superuser(email='admin@example.com', name='Admin', password='x')

    def test_start_begins_at_the_id(self):
        response = self.start(mobile=False)
        self.assertEqual(response.data['verification']['current_step'], 'DOCUMENT')
        self.assertFalse(response.data['mobile_step'])
        self.assertFalse(self.client.get(STATUS).data['mobile_step'])

    def test_selfie_goes_to_review_and_can_be_approved_without_a_mobile_number(self):
        v = self.complete_flow()
        self.assertFalse(v.mobile_verified)
        self.assertEqual(v.current_step, 'REVIEW')
        workflow.approve(v, self.admin)
        self.seller.refresh_from_db()
        self.assertTrue(self.seller.identity_verified)

    def test_restart_begins_again_at_the_id(self):
        self.start()
        self.upload_document()
        response = self.start(mobile=False, restart=True)
        self.assertEqual(response.data['verification']['current_step'], 'DOCUMENT')

    def test_an_attempt_left_at_the_mobile_step_moves_on_to_the_id(self):
        with self.settings(SELLER_VERIFICATION_MOBILE_STEP=True):
            self.start(mobile=False)
        self.assertEqual(self.verification().current_step, 'MOBILE')
        response = self.start(mobile=False)
        self.assertEqual(response.data['verification']['current_step'], 'DOCUMENT')
        self.assertEqual(self.upload_document().status_code, 200)

    def test_an_attempt_left_at_the_mobile_step_after_its_checks_goes_to_review(self):
        with self.settings(SELLER_VERIFICATION_MOBILE_STEP=True):
            self.start(mobile=False)
            v = self.verification()
            v.current_step = 'DOCUMENT'
            v.save()
            self.upload_document()
            self.upload_selfie()
        self.assertEqual(self.verification().current_step, 'MOBILE')
        response = self.start(mobile=False)
        self.assertEqual(response.data['status'], 'PENDING_ADMIN_REVIEW')


class AdminReviewTests(VerificationTestBase):

    def setUp(self):
        super().setUp()
        self.admin = User.objects.create_superuser(email='admin@example.com', name='Admin', password='x')

    def test_approve_marks_the_existing_seller_verified_and_notifies(self):
        v = self.complete_flow()
        users_before = User.objects.count()
        sellers_before = SellerProfile.objects.count()
        with self.captureOnCommitCallbacks(execute=True):
            workflow.approve(v, self.admin, notes='Checked against the ID.')

        v.refresh_from_db()
        self.seller.refresh_from_db()
        self.assertEqual(v.status, Status.APPROVED)
        self.assertEqual(v.reviewed_by, self.admin)
        self.assertIsNotNone(v.reviewed_at)
        self.assertTrue(self.seller.identity_verified)
        self.assertIsNotNone(self.seller.identity_verified_at)
        # Same account, same shop: nothing duplicated.
        self.assertEqual(User.objects.count(), users_before)
        self.assertEqual(SellerProfile.objects.count(), sellers_before)
        self.assertEqual(self.seller.user_id, self.user.pk)

        event = v.events.get(action='APPROVED')
        self.assertEqual((event.previous_status, event.new_status), ('PENDING_ADMIN_REVIEW', 'APPROVED'))
        self.assertEqual(event.actor, self.admin)
        self.assertEqual(event.provider_reference, 'txn-doc-1')

        notification = Notification.objects.get(recipient=self.user, data__screen='seller_verification')
        self.assertEqual(notification.message, 'Your BagsakAni seller verification has been approved.')
        payload = f'{notification.title} {notification.message} {notification.data}'
        for secret in ('DELA CRUZ', '1980', '3456', '4567'):
            self.assertNotIn(secret, payload)

        status_data = self.client.get(STATUS).data
        self.assertEqual(status_data['status'], 'APPROVED')
        self.assertTrue(status_data['identity_verified'])
        self.assertEqual(self.start().data['error_code'], 'ALREADY_VERIFIED')
        # The seller APIs expose it next to (not instead of) the application badge.
        me = self.client.get('/api/sellers/me/').data
        self.assertTrue(me['identity_verified'])
        self.assertTrue(me['is_verified'])

    def test_only_pending_verifications_can_be_approved(self):
        self.start()
        with self.assertRaises(ReviewError):
            workflow.approve(self.verification(), self.admin)
        self.seller.refresh_from_db()
        self.assertFalse(self.seller.identity_verified)

    def test_reject_requires_a_reason_and_shows_it_to_the_seller(self):
        v = self.complete_flow()
        with self.assertRaises(ReviewError):
            workflow.reject(v, self.admin, '  ')
        with self.captureOnCommitCallbacks(execute=True):
            workflow.reject(v, self.admin, 'The ID provided could not be accepted.', notes='internal: blurry hologram')

        data = self.client.get(STATUS).data
        self.assertEqual(data['status'], 'REJECTED')
        self.assertEqual(data['verification']['rejection_reason'], 'The ID provided could not be accepted.')
        self.assertNotIn('internal', str(data))
        self.assertEqual(self.start().data['error_code'], 'VERIFICATION_REJECTED')
        notification = Notification.objects.get(recipient=self.user, data__screen='seller_verification')
        self.assertIn('was not approved', notification.message)
        self.assertNotIn('ID provided', notification.message)

    def test_rejecting_an_approved_seller_revokes_the_badge(self):
        v = self.complete_flow()
        workflow.approve(v, self.admin)
        workflow.reject(v, self.admin, 'Verification withdrawn.')
        self.seller.refresh_from_db()
        self.assertFalse(self.seller.identity_verified)

    def test_resubmission_starts_a_new_attempt_and_keeps_the_old_one(self):
        v = self.complete_flow()
        workflow.request_resubmission(v, self.admin, 'Please use a clearer photo of your ID.')
        data = self.client.get(STATUS).data
        self.assertEqual(data['status'], 'RESUBMISSION_REQUIRED')
        self.assertEqual(data['verification']['rejection_reason'], 'Please use a clearer photo of your ID.')

        response = self.start()
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data['status'], 'IN_PROGRESS')
        self.assertNotEqual(response.data['verification']['id'], v.pk)

        v.refresh_from_db()
        self.assertEqual(v.status, Status.RESUBMISSION_REQUIRED)
        self.assertTrue(v.mobile_verified)  # the old results are untouched
        self.assertEqual(SellerVerification.objects.filter(user=self.user).count(), 2)
        started = SellerVerificationEvent.objects.filter(action='STARTED').latest('created_at')
        self.assertEqual(started.details['previous_verification'], v.pk)
        self.assertEqual(started.previous_status, 'RESUBMISSION_REQUIRED')

    def test_same_id_on_another_account_is_flagged_not_blocked(self):
        first = self.complete_flow()
        workflow.approve(first, self.admin)

        other, other_seller = self.make_seller('second@example.com', 'Second Account')
        self.client.force_authenticate(other)
        self.user, self.seller = other, other_seller
        second = self.complete_flow()
        self.assertTrue(second.possible_duplicate)
        matches = workflow.duplicate_matches(second)
        self.assertEqual({m['matched_on'] for m in matches}, {'ID number', 'mobile number'})
        # Flagged for the reviewer; the admin can still decide either way.
        workflow.reject(second, self.admin, 'This ID is already linked to another BagsakAni account.')


class AdminSiteTests(VerificationTestBase):

    def setUp(self):
        super().setUp()
        self.verification_obj = self.complete_flow()
        self.superuser = User.objects.create_superuser(email='admin@example.com', name='Admin', password='x')

    def test_pages_render_without_sensitive_images_or_full_numbers(self):
        self.client.force_login(self.superuser)
        changelist = self.client.get(reverse('admin:seller_verification_sellerverification_changelist'))
        self.assertEqual(changelist.status_code, 200)
        change = self.client.get(
            reverse('admin:seller_verification_sellerverification_change', args=[self.verification_obj.pk]),
        )
        self.assertEqual(change.status_code, 200)
        page = change.content.decode()
        self.assertIn('JUAN SANTOS DELA CRUZ', page)  # what the reviewer needs
        self.assertIn('Matches the account', page)
        self.assertNotIn('9171234567', page)
        self.assertNotIn('1234-5678-9012', page)
        self.assertNotIn('seller_identity_tmp', page)
        review = self.client.get(
            reverse('admin:seller_verification_sellerverification_approve', args=[self.verification_obj.pk]),
        )
        self.assertEqual(review.status_code, 200)

    def test_admin_approves_through_the_review_page(self):
        self.client.force_login(self.superuser)
        url = reverse('admin:seller_verification_sellerverification_approve', args=[self.verification_obj.pk])
        response = self.client.post(url, {'admin_notes': 'ok'})
        self.assertEqual(response.status_code, 302)
        self.seller.refresh_from_db()
        self.assertTrue(self.seller.identity_verified)

    def test_reject_page_requires_a_reason(self):
        self.client.force_login(self.superuser)
        url = reverse('admin:seller_verification_sellerverification_reject', args=[self.verification_obj.pk])
        self.client.post(url, {'reason': ''})
        self.verification_obj.refresh_from_db()
        self.assertEqual(self.verification_obj.status, Status.PENDING_ADMIN_REVIEW)

    def test_staff_without_the_review_permission_cannot_decide(self):
        staff = User.objects.create_user(email='staff@example.com', name='Staff', password='x', is_staff=True)
        staff.user_permissions.add(Permission.objects.get(codename='view_sellerverification'))
        self.client.force_login(staff)
        url = reverse('admin:seller_verification_sellerverification_approve', args=[self.verification_obj.pk])
        self.assertEqual(self.client.post(url).status_code, 403)
        self.seller.refresh_from_db()
        self.assertFalse(self.seller.identity_verified)

        staff.user_permissions.add(Permission.objects.get(codename='review_sellerverification'))
        staff = User.objects.get(pk=staff.pk)  # fresh permission cache
        self.client.force_login(staff)
        self.assertEqual(self.client.post(url).status_code, 302)
        self.seller.refresh_from_db()
        self.assertTrue(self.seller.identity_verified)

    def test_sellers_cannot_reach_the_admin_actions(self):
        self.client.force_login(self.user)
        url = reverse('admin:seller_verification_sellerverification_approve', args=[self.verification_obj.pk])
        response = self.client.post(url)
        self.assertEqual(response.status_code, 302)  # sent to the admin login page
        self.verification_obj.refresh_from_db()
        self.assertEqual(self.verification_obj.status, Status.PENDING_ADMIN_REVIEW)

    def test_identity_flag_is_read_only_in_the_seller_admin(self):
        self.client.force_login(self.superuser)
        url = reverse('admin:sellers_sellerprofile_change', args=[self.seller.pk])
        self.assertEqual(self.client.get(url).status_code, 200)
        from sellers.admin import SellerProfileAdmin
        self.assertIn('identity_verified', SellerProfileAdmin.readonly_fields)
