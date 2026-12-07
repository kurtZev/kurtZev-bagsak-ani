"""
AI Visual Freshness Assessment.

Gemini is never called: every test injects a fake client (or patches the
client factory), so the suite stays hermetic and needs no GEMINI_API_KEY.
"""
import io
import json
import shutil
import tempfile
from datetime import datetime, timedelta
from types import SimpleNamespace
from unittest import mock

import httpx
from django.core.cache import caches
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import SimpleTestCase, override_settings
from django.utils import timezone
from PIL import Image as PILImage
from rest_framework import status

from subscriptions import plans as plan_matrix
from rest_framework.test import APITestCase

from accounts.models import User
from ai_services import freshness_service as fs
from products.services import freshness_verification as fv
from sellers.models import SellerProfile
from subscriptions.models import SellerSubscription, SubscriptionRequest
from subscriptions.services import (
    approve_subscription_request,
    reject_subscription_request,
    submit_subscription_request,
)
from subscriptions.tests_gcash_payments import gcash_payment

from .models import Category, Product, ProductImage

PASSWORD = 'StrongPassword123!'


def image_bytes(size=(320, 320), color=(40, 160, 60), fmt='JPEG'):
    """A photo with real contrast (a coloured shape on a light background), so
    it passes the blank-image check; ``color`` makes photos distinct."""
    from PIL import ImageDraw

    buf = io.BytesIO()
    img = PILImage.new('RGB', size, (235, 232, 220))
    w, h = size
    ImageDraw.Draw(img).ellipse((w // 6, h // 6, w * 5 // 6, h * 5 // 6), fill=color)
    img.save(buf, format=fmt)
    return buf.getvalue()


_LEGACY_STATUS = {
    'FRESH': 'fresh',
    'MODERATELY_FRESH': 'moderately_fresh',
    'REVIEW': 'uncertain',
    'NOT_FRESH': 'not_fresh',
    'INVALID_IMAGE': 'uncertain',
}


def gemini_json(**overrides):
    """
    Gemini's structured answer for a detected product. Accepts the older
    shorthand (status=, 0-1 confidence=, detected_product=, estimated_harvest=)
    used by these tests.
    """
    if 'estimated_harvest' in overrides:
        overrides['estimated_harvest_age'] = overrides.pop('estimated_harvest') or None
    status_value = overrides.pop('status', 'FRESH')
    confidence = overrides.pop('confidence', 0.93)
    if isinstance(confidence, float):
        confidence = round(confidence * 100)
    payload = {
        'product_detected': True,
        'product_name': overrides.pop('detected_product', 'tomato'),
        'freshness_status': _LEGACY_STATUS.get(status_value, status_value),
        'freshness_score': 94,
        'confidence': confidence,
        'estimated_harvest_age': None,
        'assessment': 'The product looks fresh.',
        'visible_indicators': ['Uniform red color', 'Firm, unwrinkled skin'],
        'image_quality': 'GOOD',
    }
    payload.update(overrides)
    return json.dumps(payload)


def undetected_json(**overrides):
    payload = {
        'product_detected': False,
        'product_name': None,
        'freshness_status': 'uncertain',
        'freshness_score': None,
        'confidence': None,
        'estimated_harvest_age': None,
        'assessment': 'Product undetected. Please upload a clear photo of the product.',
        'visible_indicators': [],
        'image_quality': 'GOOD',
    }
    payload.update(overrides)
    return json.dumps(payload)


class FakeGeminiClient:
    """Stands in for google.genai.Client; records calls and returns canned output.

    ``errors_by_model`` fails only the named models, to exercise fallback.
    """

    def __init__(self, text=None, error=None, block_reason=None, errors_by_model=None):
        self.calls = []
        self._text = text
        self._error = error
        self._block_reason = block_reason
        self._errors_by_model = errors_by_model or {}
        self.models = SimpleNamespace(generate_content=self._generate_content)

    def _generate_content(self, model, contents, config):
        self.calls.append({'model': model, 'contents': contents, 'config': config})
        if model in self._errors_by_model:
            raise self._errors_by_model[model]
        if self._error is not None:
            raise self._error
        return SimpleNamespace(
            text=self._text,
            model_version=model,
            prompt_feedback=SimpleNamespace(block_reason=self._block_reason) if self._block_reason else None,
        )


def assessment(**overrides):
    values = dict(
        detected_product='tomato',
        freshness_score=94,
        confidence=0.93,
        status=fs.AssessmentStatus.FRESH,
        image_quality=fs.ImageQuality.GOOD,
        visible_indicators=[],
        model_version='test-model',
    )
    values.update(overrides)
    return fs.FreshnessAssessment(**values)


# ---------------------------------------------------------------------------
# AI service: image validation, SDK call, structured output validation
# ---------------------------------------------------------------------------

@override_settings(GEMINI_API_KEY='test-key', GEMINI_FRESHNESS_MODEL='test-model', FRESHNESS_MAX_IMAGE_MB=5,
                   GEMINI_FRESHNESS_FALLBACK_MODELS=['fallback-model'])
class FreshnessServiceTests(SimpleTestCase):

    def setUp(self):
        # Model cooldowns live in the cache; each test starts with none.
        caches['default'].clear()

    def test_valid_structured_output_is_normalized(self):
        client = FakeGeminiClient(text=gemini_json(estimated_harvest_age='1-2 days'))
        result = fs.assess_freshness(image_bytes(), client=client)

        self.assertEqual(result.status, fs.AssessmentStatus.FRESH)
        self.assertEqual(result.freshness_score, 94)
        self.assertEqual(result.confidence, 0.93)
        self.assertEqual(result.image_quality, fs.ImageQuality.GOOD)
        self.assertEqual(result.detected_product, 'tomato')
        self.assertEqual(result.estimated_harvest, '1-2 days')
        self.assertEqual(result.summary, 'The product looks fresh.')
        self.assertEqual(len(client.calls), 1)

        call = client.calls[0]
        self.assertEqual(call['model'], 'test-model')
        self.assertEqual(call['config'].response_mime_type, 'application/json')
        self.assertEqual(call['config'].response_json_schema, fs.RESPONSE_JSON_SCHEMA)
        # The image is sent as inline JPEG bytes, never as a URL.
        self.assertEqual(call['contents'][0].inline_data.mime_type, 'image/jpeg')

    def test_malformed_json_is_rejected(self):
        client = FakeGeminiClient(text='{"status": "FRESH", ')
        with self.assertRaises(fs.FreshnessResponseError):
            fs.assess_freshness(image_bytes(), client=client)

    def test_empty_response_is_rejected(self):
        with self.assertRaises(fs.FreshnessResponseError):
            fs.assess_freshness(image_bytes(), client=FakeGeminiClient(text=None))

    def test_schema_violations_are_rejected(self):
        bad_payloads = [
            gemini_json(freshness_score=150),
            gemini_json(confidence=140),
            gemini_json(status='safe_to_eat'),
            gemini_json(image_quality='EXCELLENT'),
            json.dumps({'freshness_status': 'fresh'}),
            json.dumps(['fresh']),
            # A detected product must come with real numbers; none are invented.
            gemini_json(freshness_score=None),
            gemini_json(confidence=None),
        ]
        for text in bad_payloads:
            with self.subTest(text=text), self.assertRaises(fs.FreshnessResponseError):
                fs.assess_freshness(image_bytes(), client=FakeGeminiClient(text=text))

    def test_visible_product_that_cannot_be_judged_is_a_photo_problem(self):
        # Seen live with a blurred photo: product detected, no score given.
        for overrides in ({'status': 'uncertain', 'freshness_score': None, 'confidence': None},
                          {'status': 'uncertain', 'freshness_score': None},
                          {'freshness_score': None, 'confidence': None, 'image_quality': 'POOR'}):
            with self.subTest(overrides=overrides):
                with self.assertRaises(fs.FreshnessPoorImageError) as ctx:
                    fs.assess_freshness(image_bytes(), client=FakeGeminiClient(text=gemini_json(**overrides)))
                self.assertEqual(ctx.exception.code, 'POOR_IMAGE_QUALITY')

    def test_long_text_fields_are_trimmed_not_rejected(self):
        result = fs.assess_freshness(image_bytes(), client=FakeGeminiClient(text=gemini_json(
            assessment='x' * 900, visible_indicators=[f'note {i}' for i in range(20)], quality_concerns=None)))
        self.assertEqual(len(result.summary), 600)
        self.assertEqual(len(result.visible_indicators), 12)
        self.assertEqual(result.quality_concerns, [])

    def test_blocked_response_is_rejected(self):
        client = FakeGeminiClient(text=gemini_json(), block_reason='SAFETY')
        with self.assertRaises(fs.FreshnessResponseError):
            fs.assess_freshness(image_bytes(), client=client)

    def test_missing_image(self):
        with self.assertRaises(fs.FreshnessMissingImageError):
            fs.assess_freshness(b'', client=FakeGeminiClient(text=gemini_json()))

    def test_corrupted_image(self):
        client = FakeGeminiClient(text=gemini_json())
        with self.assertRaises(fs.FreshnessImageError):
            fs.assess_freshness(b'\xff\xd8\xff not really a jpeg', client=client)
        self.assertEqual(client.calls, [])

    def test_unsupported_image_type(self):
        client = FakeGeminiClient(text=gemini_json())
        with self.assertRaises(fs.FreshnessImageError):
            fs.assess_freshness(image_bytes(fmt='GIF'), client=client)
        self.assertEqual(client.calls, [])

    @override_settings(FRESHNESS_MAX_IMAGE_MB=1)
    def test_oversized_image(self):
        client = FakeGeminiClient(text=gemini_json())
        with self.assertRaises(fs.FreshnessImageError):
            fs.assess_freshness(b'\xff' * (1024 * 1024 + 1), client=client)
        self.assertEqual(client.calls, [])

    def test_huge_canvas_is_refused_before_decoding(self):
        # A flat 7000x7000 PNG is a few hundred KB on disk but 49 MP decoded.
        buf = io.BytesIO()
        PILImage.new('L', (7000, 7000), 128).save(buf, 'PNG')
        client = FakeGeminiClient(text=gemini_json())
        with mock.patch('PIL.ImageOps.exif_transpose') as decode:
            with self.assertRaises(fs.FreshnessImageError) as ctx:
                fs.assess_freshness(buf.getvalue(), client=client)
        self.assertIn('dimensions', ctx.exception.user_message)
        decode.assert_not_called()
        self.assertEqual(client.calls, [])

    def test_markdown_fenced_json_is_still_validated(self):
        fenced = '```json\n' + gemini_json() + '\n```'
        result = fs.assess_freshness(image_bytes(), client=FakeGeminiClient(text=fenced))
        self.assertEqual(result.detected_product, 'tomato')
        with self.assertRaises(fs.FreshnessResponseError):
            fs.assess_freshness(image_bytes(), client=FakeGeminiClient(text='```json\n{"product_detected": tru\n```'))

    def test_wrong_shapes_and_types_are_rejected(self):
        for text in ('[]', '"fresh"', '42', gemini_json(freshness_score='very fresh'),
                     gemini_json(confidence=140), gemini_json(image_quality='AMAZING'),
                     gemini_json(visible_indicators='firm skin')):
            with self.subTest(text=text[:40]):
                with self.assertRaises(fs.FreshnessResponseError):
                    fs.assess_freshness(image_bytes(), client=FakeGeminiClient(text=text))

    def test_unusable_images_are_refused_without_calling_gemini(self):
        def flat(color):
            buf = io.BytesIO()
            PILImage.new('RGB', (400, 400), color).save(buf, 'JPEG')
            return buf.getvalue()

        cases = {
            'too small': image_bytes(size=(64, 64)),
            'blank': flat('white'),
            'too dark': flat((6, 6, 6)),
        }
        for name, data in cases.items():
            with self.subTest(name):
                client = FakeGeminiClient(text=gemini_json())
                with self.assertRaises(fs.FreshnessPoorImageError) as ctx:
                    fs.assess_freshness(data, client=client)
                self.assertEqual(ctx.exception.code, 'POOR_IMAGE_QUALITY')
                self.assertEqual(client.calls, [])

    def test_no_product_detected_raises_and_carries_no_result(self):
        for text in (undetected_json(),
                     # The model's other fields are ignored once it says no product.
                     undetected_json(freshness_status='fresh', freshness_score=99, confidence=99),
                     gemini_json(detected_product='unknown'),
                     gemini_json(detected_product=None)):
            with self.subTest(text=text):
                with self.assertRaises(fs.FreshnessProductUndetectedError) as ctx:
                    fs.assess_freshness(image_bytes(), client=FakeGeminiClient(text=text))
                self.assertEqual(ctx.exception.code, 'PRODUCT_UNDETECTED')
                self.assertEqual(ctx.exception.user_message,
                                 'Product undetected. Please upload a clear photo of the product.')

    def test_detection_is_asked_for_before_freshness(self):
        client = FakeGeminiClient(text=gemini_json())
        fs.assess_freshness(image_bytes(), client=client)
        schema = client.calls[0]['config'].response_json_schema
        self.assertIn('product_detected', schema['required'])
        self.assertEqual(schema['propertyOrdering'][0], 'product_detected')
        self.assertIn('PRODUCT DETECTION', client.calls[0]['config'].system_instruction)

    def test_uncertain_and_moderately_fresh_statuses(self):
        cases = [('uncertain', fs.AssessmentStatus.REVIEW),
                 ('moderately_fresh', fs.AssessmentStatus.MODERATELY_FRESH),
                 ('not_fresh', fs.AssessmentStatus.NOT_FRESH)]
        for value, expected in cases:
            with self.subTest(value):
                result = fs.assess_freshness(
                    image_bytes(), client=FakeGeminiClient(text=gemini_json(status=value, freshness_score=70)))
                self.assertEqual(result.status, expected)

    def test_overloaded_model_falls_back_to_the_next_model(self):
        from google.genai import errors as genai_errors
        for code in (503, 429, 404, 500):
            with self.subTest(code=code):
                caches['default'].clear()
                client = FakeGeminiClient(text=gemini_json(), errors_by_model={
                    'test-model': genai_errors.APIError(code, {'error': {'message': 'busy', 'status': 'X'}}),
                })
                result = fs.assess_freshness(image_bytes(), client=client)
                self.assertEqual([c['model'] for c in client.calls], ['test-model', 'fallback-model'])
                self.assertEqual(result.model_version, 'fallback-model')

    def test_overloaded_model_is_tried_last_by_the_next_scan(self):
        from google.genai import errors as genai_errors
        overloaded = {'test-model': genai_errors.ServerError(503, {'error': {'message': 'busy'}})}
        fs.assess_freshness(image_bytes(), client=FakeGeminiClient(text=gemini_json(), errors_by_model=overloaded))

        # The next scan goes straight to the model that answered.
        client = FakeGeminiClient(text=gemini_json())
        result = fs.assess_freshness(image_bytes(), client=client)
        self.assertEqual([c['model'] for c in client.calls], ['fallback-model'])
        self.assertEqual(result.model_version, 'fallback-model')

        # Still tried as the last resort, never dropped.
        client = FakeGeminiClient(text=gemini_json(), errors_by_model={
            'fallback-model': genai_errors.ServerError(503, {'error': {'message': 'busy'}})})
        result = fs.assess_freshness(image_bytes(), client=client)
        self.assertEqual([c['model'] for c in client.calls], ['fallback-model', 'test-model'])
        self.assertEqual(result.model_version, 'test-model')

    def test_model_that_times_out_falls_back_and_cools_down(self):
        caches['default'].clear()
        hung = {'test-model': httpx.ReadTimeout('slow')}
        client = FakeGeminiClient(text=gemini_json(), errors_by_model=hung)
        result = fs.assess_freshness(image_bytes(), client=client)
        self.assertEqual([c['model'] for c in client.calls], ['test-model', 'fallback-model'])
        self.assertEqual(result.model_version, 'fallback-model')

        client = FakeGeminiClient(text=gemini_json(), errors_by_model=hung)
        fs.assess_freshness(image_bytes(), client=client)
        self.assertEqual([c['model'] for c in client.calls], ['fallback-model'])

    @override_settings(GEMINI_FRESHNESS_FALLBACK_MODELS=['fallback-a', 'fallback-b'],
                       GEMINI_REQUEST_TIMEOUT_SECONDS=45, GEMINI_TOTAL_TIMEOUT_SECONDS=90)
    def test_time_budget_is_shared_between_the_models(self):
        from google.genai import errors as genai_errors
        caches['default'].clear()
        busy = genai_errors.ServerError(503, {'error': {'message': 'busy'}})
        client = FakeGeminiClient(text=gemini_json(), errors_by_model={'test-model': busy, 'fallback-a': busy})
        fs.assess_freshness(image_bytes(), client=client)
        timeouts = [c['config'].http_options.timeout for c in client.calls]
        # A third of the budget for the first of three, never the whole 45s.
        self.assertLessEqual(timeouts[0], 30_000)
        self.assertGreater(timeouts[0], 25_000)
        # The last model may use what is left, up to the per-request limit.
        self.assertEqual(timeouts[2], 45_000)

    def test_key_and_request_errors_do_not_fall_back(self):
        from google.genai import errors as genai_errors
        for code, expected in ((400, fs.FreshnessAuthError), (403, fs.FreshnessAuthError)):
            with self.subTest(code=code):
                client = FakeGeminiClient(error=genai_errors.ClientError(
                    code, {'error': {'message': 'API key not valid. Please pass a valid API key.',
                                     'status': 'INVALID_ARGUMENT'}}))
                with self.assertRaises(expected):
                    fs.assess_freshness(image_bytes(), client=client)
                self.assertEqual(len(client.calls), 1)

    def test_all_models_overloaded(self):
        from google.genai import errors as genai_errors
        client = FakeGeminiClient(error=genai_errors.ServerError(503, {'error': {'message': 'busy'}}))
        with self.assertRaises(fs.FreshnessUnavailableError):
            fs.assess_freshness(image_bytes(), client=client)
        self.assertEqual([c['model'] for c in client.calls], ['test-model', 'fallback-model'])

    def test_logs_never_contain_the_api_key(self):
        from google.genai import errors as genai_errors
        leaked = 'AIzaSyD-THIS-IS-NOT-A-REAL-KEY-1234567890'
        error = genai_errors.ClientError(
            400, {'error': {'message': f'API key not valid: test-key {leaked} ?key=abc', 'status': 'INVALID_ARGUMENT'}})
        with self.assertLogs('ai_services', level='INFO') as logs:
            with self.assertRaises(fs.FreshnessAuthError):
                fs.assess_freshness(image_bytes(), client=FakeGeminiClient(error=error))
        output = '\n'.join(logs.output)
        self.assertIn('http=400', output)
        for secret in ('test-key', leaked, 'key=abc'):
            self.assertNotIn(secret, output)

    def test_large_image_is_downscaled_before_upload(self):
        client = FakeGeminiClient(text=gemini_json())
        fs.assess_freshness(image_bytes(size=(3000, 2000)), client=client)
        sent = client.calls[0]['contents'][0].inline_data.data
        self.assertLessEqual(max(PILImage.open(io.BytesIO(sent)).size), fs.MAX_IMAGE_SIDE_PX)

    @override_settings(GEMINI_API_KEY='')
    def test_missing_api_key(self):
        with self.assertRaises(fs.FreshnessNotConfiguredError):
            fs.assess_freshness(image_bytes())

    def test_sdk_errors_are_translated(self):
        from google.genai import errors as genai_errors

        cases = [
            (httpx.ReadTimeout('timed out'), fs.FreshnessTimeoutError),
            (httpx.ConnectError('no route'), fs.FreshnessNetworkError),
            (genai_errors.ClientError(429, {'error': {'message': 'quota', 'status': 'RESOURCE_EXHAUSTED'}}),
             fs.FreshnessRateLimitedError),
            (genai_errors.ClientError(400, {'error': {'message': 'API key not valid.', 'status': 'INVALID_ARGUMENT'}}),
             fs.FreshnessAuthError),
            (genai_errors.ClientError(400, {'error': {'message': 'Bad image.', 'status': 'INVALID_ARGUMENT'}}),
             fs.FreshnessRequestRejectedError),
            (genai_errors.ClientError(404, {'error': {'message': 'models/x is not found', 'status': 'NOT_FOUND'}}),
             fs.FreshnessModelUnavailableError),
            (genai_errors.ServerError(503, {'error': {'message': 'overloaded', 'status': 'UNAVAILABLE'}}),
             fs.FreshnessUnavailableError),
            (RuntimeError('boom'), fs.FreshnessServiceError),
        ]
        for error, expected in cases:
            with self.subTest(error=f'{type(error).__name__} {getattr(error, "message", "")}'):
                with self.assertRaises(expected) as ctx:
                    fs.assess_freshness(image_bytes(), client=FakeGeminiClient(error=error))
                self.assertIs(type(ctx.exception), expected)
                # Seller-facing text never carries SDK details.
                self.assertNotIn('API key', ctx.exception.user_message)
                self.assertNotIn('test-key', ctx.exception.user_message)


# ---------------------------------------------------------------------------
# Django business rules
# ---------------------------------------------------------------------------

@override_settings(FRESHNESS_MIN_SCORE=90, FRESHNESS_MIN_CONFIDENCE=0.80, FRESHNESS_NOT_FRESH_MAX_SCORE=50)
class FreshnessDecisionTests(SimpleTestCase):

    def test_fresh_requires_score_and_confidence(self):
        self.assertEqual(fv.decide(assessment(freshness_score=90, confidence=0.80)),
                         fv.FreshnessDecision('FRESH', True))

    def test_low_confidence_fresh_is_review(self):
        self.assertEqual(fv.decide(assessment(freshness_score=95, confidence=0.79)),
                         fv.FreshnessDecision('REVIEW', False))

    def test_low_score_fresh_is_review(self):
        self.assertEqual(fv.decide(assessment(freshness_score=89, confidence=0.95)),
                         fv.FreshnessDecision('REVIEW', False))

    def test_ai_not_fresh(self):
        self.assertEqual(fv.decide(assessment(status=fs.AssessmentStatus.NOT_FRESH, freshness_score=95)),
                         fv.FreshnessDecision('NOT_FRESH', False))

    def test_confident_low_score_is_not_fresh(self):
        self.assertEqual(fv.decide(assessment(status=fs.AssessmentStatus.REVIEW, freshness_score=30, confidence=0.9)),
                         fv.FreshnessDecision('NOT_FRESH', False))

    def test_invalid_image_and_poor_quality(self):
        self.assertEqual(fv.decide(assessment(status=fs.AssessmentStatus.INVALID_IMAGE)),
                         fv.FreshnessDecision('INVALID_IMAGE', False))
        self.assertEqual(fv.decide(assessment(image_quality=fs.ImageQuality.POOR)),
                         fv.FreshnessDecision('INVALID_IMAGE', False))


# ---------------------------------------------------------------------------
# Endpoint, persistence, expiry, invalidation, buyer visibility
# ---------------------------------------------------------------------------

@override_settings(
    MEDIA_ROOT=tempfile.mkdtemp(prefix='bagsakani-test-freshness-'),
    GEMINI_API_KEY='test-key',
    GEMINI_FRESHNESS_MODEL='test-model',
    FRESHNESS_MIN_SCORE=90,
    FRESHNESS_MIN_CONFIDENCE=0.80,
    AI_VERIFICATION_DURATION_HOURS=24,
)
class FreshnessCheckEndpointTests(APITestCase):

    @classmethod
    def tearDownClass(cls):
        from django.conf import settings
        shutil.rmtree(settings.MEDIA_ROOT, ignore_errors=True)
        super().tearDownClass()

    def setUp(self):
        self.seller_user = User.objects.create_user(
            email='fresh_seller@example.com', name='Fresh Seller', password=PASSWORD, role=User.Role.SELLER)
        self.seller = SellerProfile.objects.create(
            user=self.seller_user, shop_name='Fresh Farm', status=SellerProfile.Status.APPROVED)
        # AI freshness verification is a Premium feature, granted the only way
        # it can be: an administrator approving a Premium request.
        self.admin = User.objects.create_superuser(
            email='fresh_admin@example.com', name='Admin', password=PASSWORD)
        self.premium_request = self._grant(self.seller_user, 'premium')

        self.other_user = User.objects.create_user(
            email='other_seller@example.com', name='Other Seller', password=PASSWORD, role=User.Role.SELLER)
        SellerProfile.objects.create(
            user=self.other_user, shop_name='Other Farm', status=SellerProfile.Status.APPROVED)

        self.buyer = User.objects.create_user(
            email='fresh_buyer@example.com', name='Buyer', password=PASSWORD)

        self.category = Category.objects.create(name='Vegetables')
        self.other_category = Category.objects.create(name='Fruits')
        self.product = self._product_with_photo()
        self.url = f'/api/products/{self.product.id}/freshness-check/'

    def _grant(self, user, plan):
        req, _ = submit_subscription_request(user, plan, **gcash_payment(plan))
        return approve_subscription_request(req, self.admin)

    def _set_plan_state(self, state):
        """Replaces the seller's Premium with ``state``: free, pending, rejected, expired or pro."""
        SellerSubscription.objects.filter(user=self.seller_user).delete()
        SubscriptionRequest.objects.filter(user=self.seller_user).delete()
        if state == 'pending':
            submit_subscription_request(self.seller_user, 'premium', **gcash_payment('premium'))
        elif state == 'rejected':
            req, _ = submit_subscription_request(self.seller_user, 'premium', **gcash_payment('premium'))
            reject_subscription_request(req, self.admin, 'Unverified payment')
        elif state == 'expired':
            self._grant(self.seller_user, 'premium')
            SellerSubscription.objects.filter(user=self.seller_user).update(
                end_date=timezone.now() - timedelta(minutes=1))
        elif state == 'pro':
            self._grant(self.seller_user, 'pro')
        self.seller_user = User.objects.get(pk=self.seller_user.pk)

    def _product_with_photo(self, name='Native Tomatoes'):
        product = Product.objects.create(
            seller=self.seller, category=self.category, name=name,
            price='55.00', quantity='10.00', unit='kg',
        )
        upload = SimpleUploadedFile('tomatoes.jpg', image_bytes(), content_type='image/jpeg')
        primary = ProductImage.objects.create(product=product, image=upload, is_primary=True, display_order=0)
        product.sync_primary_image(primary)
        product.refresh_from_db()
        return product

    def _check(self, text=None, error=None, user=None, data=None):
        client = FakeGeminiClient(text=text, error=error)
        self.client.force_authenticate(user=user or self.seller_user)
        with mock.patch('ai_services.freshness_service._build_client', return_value=client):
            response = self.client.post(self.url, data or {}, format='json')
        return response, client

    def _verify_now(self):
        response, _ = self._check(text=gemini_json())
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.product.refresh_from_db()

    # -- 1, 7: seller can request; FRESH saves correctly ------------------------

    def test_owner_fresh_result_is_verified_for_exactly_24_hours(self):
        response, client = self._check(text=gemini_json(freshness_score=92, confidence=0.94))

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.assertEqual(len(client.calls), 1)
        body = response.data
        self.assertTrue(body['success'])
        self.assertEqual(body['freshness_status'], 'FRESH')
        self.assertTrue(body['ai_verified'])
        self.assertTrue(body['ai_verification_active'])
        self.assertEqual(body['freshness_score'], 92)
        self.assertEqual(body['ai_confidence'], 0.94)
        self.assertEqual(body['message'], 'Product passed the AI visual freshness assessment.')
        self.assertIn('does not guarantee', body['disclaimer'])
        self.assertNotIn('test-key', json.dumps(body, default=str))

        self.product.refresh_from_db()
        self.assertEqual(self.product.freshness_status, 'FRESH')
        self.assertTrue(self.product.ai_verified)
        self.assertEqual(self.product.ai_verification_expires_at - self.product.ai_verified_at, timedelta(hours=24))
        self.assertEqual(self.product.ai_image_reference, self.product.image.name)
        self.assertEqual(self.product.ai_model_version, 'test-model')

    def test_new_successful_scan_starts_a_new_24_hour_window(self):
        self._verify_now()
        first_expiry = self.product.ai_verification_expires_at
        later = timezone.now() + timedelta(hours=10)
        with mock.patch('django.utils.timezone.now', return_value=later):
            self._verify_now()
        self.assertEqual(self.product.ai_verified_at, later)
        self.assertEqual(self.product.ai_verification_expires_at, later + timedelta(hours=24))
        self.assertGreater(self.product.ai_verification_expires_at, first_expiry)

    # -- 8, 9, 10: non-FRESH outcomes never verify ------------------------------

    def test_review_result_is_not_verified(self):
        response, _ = self._check(text=gemini_json(status='REVIEW', freshness_score=71, confidence=0.62))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertTrue(response.data['success'])
        self.assertEqual(response.data['freshness_status'], 'REVIEW')
        self.assertFalse(response.data['ai_verified'])
        self.assertFalse(response.data['ai_verification_active'])
        self.product.refresh_from_db()
        self.assertFalse(self.product.ai_verified)
        self.assertIsNone(self.product.ai_verification_expires_at)

    def test_not_fresh_result_is_not_verified(self):
        response, _ = self._check(text=gemini_json(status='NOT_FRESH', freshness_score=35, confidence=0.9))
        self.assertEqual(response.data['freshness_status'], 'NOT_FRESH')
        self.assertFalse(response.data['ai_verified'])
        self.product.refresh_from_db()
        self.assertEqual(self.product.freshness_status, 'NOT_FRESH')
        self.assertFalse(self.product.ai_verified)

    def test_invalid_image_result_is_not_verified(self):
        response, _ = self._check(text=gemini_json(status='INVALID_IMAGE', image_quality='POOR',
                                                   freshness_score=0, confidence=0.2))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertFalse(response.data['success'])
        self.assertEqual(response.data['freshness_status'], 'INVALID_IMAGE')
        self.assertFalse(response.data['ai_verified'])
        self.assertEqual(response.data['message'], 'The image is not clear enough for a reliable visual assessment.')
        self.product.refresh_from_db()
        self.assertEqual(self.product.freshness_status, 'INVALID_IMAGE')
        self.assertFalse(self.product.ai_verified)

    def test_ai_confident_fresh_below_threshold_is_review(self):
        response, _ = self._check(text=gemini_json(freshness_score=85, confidence=0.99))
        self.assertEqual(response.data['freshness_status'], 'REVIEW')
        self.assertFalse(response.data['ai_verified'])

    # -- 2: ownership and authentication ---------------------------------------

    def test_other_seller_cannot_check_product(self):
        response, client = self._check(text=gemini_json(), user=self.other_user)
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(client.calls, [])
        self.product.refresh_from_db()
        self.assertFalse(self.product.ai_verified)

    def test_buyer_cannot_check_product(self):
        response, client = self._check(text=gemini_json(), user=self.buyer)
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(client.calls, [])

    def test_unapproved_owner_cannot_check_product(self):
        self.seller.status = SellerProfile.Status.PENDING
        self.seller.save(update_fields=['status'])
        response, client = self._check(text=gemini_json())
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(client.calls, [])

    # -- Plan gate (Free 5 / month, Trial 30, Pro 30 / month, Premium 150 / term) --

    def _end_trial(self):
        from subscriptions.entitlements import get_subscription
        get_subscription(self.seller_user)  # the trial is granted on first use; then backdate it
        SellerSubscription.objects.filter(user=self.seller_user).update(
            trial_started_at=timezone.now() - timedelta(days=20),
            trial_ends_at=timezone.now() - timedelta(days=6),
        )
        from subscriptions.models import TrialRedemption
        TrialRedemption.objects.filter(user=self.seller_user).update(
            started_at=timezone.now() - timedelta(days=20),
            ends_at=timezone.now() - timedelta(days=6),
        )
        self.seller_user = User.objects.get(pk=self.seller_user.pk)

    def test_unpaid_states_check_on_the_free_allowance(self):
        # Every plan includes AI freshness now; without an active paid plan
        # (or trial) the account checks on Free's 5 scans a month.
        for state in ('free', 'pending', 'rejected', 'expired'):
            with self.subTest(state=state):
                self._set_plan_state(state)
                self._end_trial()
                response, client = self._check(text=gemini_json())
                self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
                self.assertEqual(len(client.calls), 1)
                allowance = response.data['scan_allowance']
                self.assertEqual((allowance['plan'], allowance['limit']), ('free', 5))

    def test_pro_seller_can_check_within_the_monthly_allowance(self):
        self._set_plan_state('pro')
        response, client = self._check(text=gemini_json())
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.assertEqual(len(client.calls), 1)
        self.assertEqual(response.data['scan_allowance']['remaining'], 29)

    def test_approval_raises_the_allowance(self):
        self._set_plan_state('pending')
        self._end_trial()
        pending = self._check(text=gemini_json())[0]
        self.assertEqual(pending.data['scan_allowance']['limit'], 5)  # submitting grants nothing

        approve_subscription_request(SubscriptionRequest.objects.get(user=self.seller_user), self.admin)
        self.seller_user = User.objects.get(pk=self.seller_user.pk)

        response, client = self._check(text=gemini_json())
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.assertEqual(len(client.calls), 1)
        allowance = response.data['scan_allowance']
        self.assertEqual(allowance['limit'], plan_matrix.PLANS[allowance['plan']]['ai_scan_limit'])
        self.assertIn(allowance['plan'], ('pro', 'premium'))

    def test_unauthenticated_request_is_rejected(self):
        response = self.client.post(self.url, {}, format='json')
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)

    def test_unknown_product(self):
        self.client.force_authenticate(user=self.seller_user)
        response = self.client.post('/api/products/999999/freshness-check/', {}, format='json')
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

    # -- 3, 4: missing / invalid image -------------------------------------------

    def test_product_without_photo(self):
        bare = Product.objects.create(seller=self.seller, category=self.category, name='Okra',
                                      price='30.00', quantity='5.00', unit='kg')
        self.url = f'/api/products/{bare.id}/freshness-check/'
        response, client = self._check(text=gemini_json())
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertFalse(response.data['success'])
        self.assertEqual(response.data['error_code'], 'MISSING_IMAGE')
        self.assertEqual(client.calls, [])

    def test_corrupted_stored_photo(self):
        with open(self.product.image.path, 'wb') as fh:
            fh.write(b'corrupted bytes')
        response, client = self._check(text=gemini_json())
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data['error_code'], 'INVALID_IMAGE_FILE')
        self.assertEqual(client.calls, [])

    def test_stored_photo_missing_from_storage(self):
        import os
        os.remove(self.product.image.path)
        response, _ = self._check(text=gemini_json())
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertFalse(response.data['success'])

    # -- 5, 6: Gemini failures never verify and never crash ----------------------

    def test_gemini_unavailable_returns_clean_error_and_saves_nothing(self):
        from google.genai import errors as genai_errors
        error = genai_errors.ServerError(503, {'error': {'message': 'internal detail', 'status': 'UNAVAILABLE'}})
        response, _ = self._check(error=error)
        self.assertEqual(response.status_code, status.HTTP_503_SERVICE_UNAVAILABLE)
        self.assertFalse(response.data['success'])
        self.assertEqual(response.data['error_code'], 'AI_UNAVAILABLE')
        self.assertFalse(response.data['ai_verified'])
        self.assertNotIn('internal detail', json.dumps(response.data))
        self.product.refresh_from_db()
        self.assertEqual(self.product.freshness_status, 'PENDING')
        self.assertFalse(self.product.ai_verified)

    def test_gemini_timeout_and_rate_limit(self):
        from google.genai import errors as genai_errors
        response, _ = self._check(error=httpx.ReadTimeout('slow'))
        self.assertEqual(response.status_code, status.HTTP_504_GATEWAY_TIMEOUT)
        response, _ = self._check(error=genai_errors.ClientError(429, {'error': {'message': 'quota'}}))
        self.assertEqual(response.status_code, status.HTTP_429_TOO_MANY_REQUESTS)
        self.product.refresh_from_db()
        self.assertFalse(self.product.ai_verified)

    def test_failed_request_keeps_existing_verification_unchanged(self):
        self._verify_now()
        expires = self.product.ai_verification_expires_at
        response, _ = self._check(error=httpx.ConnectError('down'))
        self.assertEqual(response.status_code, status.HTTP_503_SERVICE_UNAVAILABLE)
        self.product.refresh_from_db()
        self.assertTrue(self.product.ai_verified)
        self.assertEqual(self.product.ai_verification_expires_at, expires)

    def test_malformed_ai_response_returns_clean_error(self):
        response, _ = self._check(text='not json at all')
        self.assertEqual(response.status_code, status.HTTP_502_BAD_GATEWAY)
        self.assertEqual(response.data['error_code'], 'AI_INVALID_RESPONSE')
        self.product.refresh_from_db()
        self.assertNotEqual(self.product.freshness_status, 'FRESH')

    def test_product_undetected_saves_nothing_and_is_not_charged(self):
        self._verify_now()
        before = self.product.ai_verification_expires_at
        from subscriptions.entitlements import ai_scan_usage
        used_before = ai_scan_usage(self.seller_user)['used']
        self.assertEqual(used_before, 1)

        response, client = self._check(text=undetected_json())

        self.assertEqual(len(client.calls), 1)
        self.assertEqual(response.status_code, status.HTTP_422_UNPROCESSABLE_ENTITY)
        body = response.data
        self.assertFalse(body['success'])
        self.assertEqual(body['error_code'], 'PRODUCT_UNDETECTED')
        self.assertFalse(body['product_detected'])
        self.assertIsNone(body['product_name'])
        self.assertIsNone(body['freshness_score'])
        self.assertIsNone(body['confidence'])
        self.assertIsNone(body['ai_confidence'])
        self.assertEqual(body['visible_indicators'], [])
        self.assertEqual(body['message'],
                         'Product undetected. Please upload a clear photo of the product.')
        self.assertEqual(body['scan_allowance']['used'], used_before)
        # The existing verification of the real photo is untouched.
        self.product.refresh_from_db()
        self.assertTrue(self.product.ai_verified)
        self.assertEqual(self.product.ai_verification_expires_at, before)

    def test_success_returns_the_structured_ai_result(self):
        response, _ = self._check(text=gemini_json(
            detected_product='Tomato', estimated_harvest_age='1-2 days',
            assessment='Bright red and firm.', visible_indicators=['Normal color', 'Firm appearance'],
        ))
        body = response.data
        self.assertEqual(response.status_code, status.HTTP_200_OK, body)
        self.assertTrue(body['product_detected'])
        self.assertEqual(body['product_name'], 'Tomato')
        self.assertEqual(body['freshness_result'], 'fresh')
        self.assertEqual(body['confidence'], 93)
        self.assertEqual(body['estimated_harvest_age'], '1-2 days')
        self.assertEqual(body['assessment'], 'Bright red and firm.')
        self.assertEqual(body['visible_indicators'], ['Normal color', 'Firm appearance'])

    def test_result_vocabulary(self):
        uncertain = "We couldn't confidently assess this product. Try taking a clearer photo."
        poor = 'The image is not clear enough for a reliable visual assessment.'
        cases = [
            (gemini_json(status='moderately_fresh', freshness_score=78, confidence=0.9),
             'REVIEW', 'moderately_fresh', None, 90),
            (gemini_json(status='uncertain', freshness_score=60, confidence=0.5), 'REVIEW', 'uncertain', uncertain, 50),
            (gemini_json(status='not_fresh', freshness_score=30, confidence=0.9), 'NOT_FRESH', 'not_fresh', None, 90),
            # A visible product in a poor photo: no number is shown.
            (gemini_json(status='fresh', image_quality='POOR'), 'INVALID_IMAGE', 'uncertain', poor, None),
        ]
        for text, stored, shown, message, confidence in cases:
            with self.subTest(shown=shown, stored=stored):
                response, _ = self._check(text=text)
                self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
                self.assertEqual(response.data['freshness_status'], stored)
                self.assertEqual(response.data['freshness_result'], shown)
                self.assertEqual(response.data['confidence'], confidence)
                self.assertFalse(response.data['ai_verified'])
                if message:
                    self.assertEqual(response.data['message'], message)

    def test_invalid_api_key_is_reported_distinctly(self):
        from google.genai import errors as genai_errors
        error = genai_errors.ClientError(400, {'error': {'message': 'API key not valid.', 'status': 'INVALID_ARGUMENT'}})
        response, client = self._check(error=error)
        self.assertEqual(len(client.calls), 1)
        self.assertEqual(response.status_code, status.HTTP_503_SERVICE_UNAVAILABLE)
        self.assertEqual(response.data['error_code'], 'AI_AUTH_ERROR')
        self.assertEqual(response.data['message'],
                         'The freshness scanner could not process the image. Please try again.')
        self.assertIn('details', response.data)
        self.assertNotIn('API key not valid', json.dumps(response.data))

    @override_settings(GEMINI_API_KEY='')
    def test_feature_disabled_without_api_key(self):
        self.client.force_authenticate(user=self.seller_user)
        response = self.client.post(self.url, {}, format='json')
        self.assertEqual(response.status_code, status.HTTP_503_SERVICE_UNAVAILABLE)
        self.assertEqual(response.data['error_code'], 'AI_NOT_CONFIGURED')

    def test_photo_replaced_during_assessment_is_not_verified(self):
        def swap_photo_mid_request(*args, **kwargs):
            Product.objects.filter(pk=self.product.pk).update(image='products/some-other-photo.jpg')
            return assessment()

        self.client.force_authenticate(user=self.seller_user)
        with mock.patch('products.services.freshness_verification.assess_freshness',
                        side_effect=swap_photo_mid_request):
            response = self.client.post(self.url, {}, format='json')
        self.assertEqual(response.status_code, status.HTTP_409_CONFLICT)
        self.product.refresh_from_db()
        self.assertFalse(self.product.ai_verified)

    # -- 14: client-supplied verification values are ignored ---------------------

    def test_request_body_cannot_force_verification(self):
        response, _ = self._check(
            text=gemini_json(status='REVIEW', freshness_score=60, confidence=0.5),
            data={'ai_verified': True, 'freshness_status': 'FRESH', 'freshness_score': 100,
                  'ai_confidence': 1.0, 'ai_verification_expires_at': '2099-01-01T00:00:00Z'},
        )
        self.assertEqual(response.data['freshness_status'], 'REVIEW')
        self.product.refresh_from_db()
        self.assertFalse(self.product.ai_verified)
        self.assertEqual(self.product.freshness_score, 60)

    def test_seller_cannot_set_verification_through_product_edit(self):
        self.client.force_authenticate(user=self.seller_user)
        response = self.client.patch(f'/api/products/{self.product.id}/', {
            'ai_verified': True,
            'freshness_status': 'FRESH',
            'freshness_score': 100,
            'ai_confidence': 1.0,
            'ai_verified_at': timezone.now().isoformat(),
            'ai_verification_expires_at': (timezone.now() + timedelta(days=30)).isoformat(),
        }, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.assertFalse(response.data['ai_verified'])
        self.assertEqual(response.data['freshness_status'], 'PENDING')
        self.product.refresh_from_db()
        self.assertFalse(self.product.ai_verified)
        self.assertEqual(self.product.freshness_status, 'PENDING')
        self.assertIsNone(self.product.freshness_score)
        self.assertIsNone(self.product.ai_verification_expires_at)

    def test_seller_cannot_set_verification_on_create(self):
        self.client.force_authenticate(user=self.seller_user)
        response = self.client.post('/api/products/', {
            'name': 'Claimed Mangoes', 'price': '80.00', 'quantity': '5.00', 'unit': 'kg',
            'category_id': self.category.id, 'municipality': 'Barotac Nuevo',
            'ai_verified': True, 'freshness_status': 'FRESH',
            'ai_verification_expires_at': '2099-01-01T00:00:00Z',
        }, format='json')
        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        created = Product.objects.get(id=response.data['id'])
        self.assertFalse(created.ai_verified)
        self.assertEqual(created.freshness_status, 'PENDING')
        self.assertIsNone(created.ai_verification_expires_at)

    # -- 11, 12, 15: expiry and buyer visibility -----------------------------------

    def test_verification_expires_at_exactly_24_hours_with_no_grace_period(self):
        self._verify_now()
        expires = self.product.ai_verification_expires_at

        with mock.patch('django.utils.timezone.now', return_value=expires - timedelta(microseconds=1)):
            self.assertTrue(self.product.is_ai_verification_active)
            self.assertEqual(self.product.effective_freshness_status, 'FRESH')

        with mock.patch('django.utils.timezone.now', return_value=expires):
            self.assertFalse(self.product.is_ai_verification_active)
            self.assertEqual(self.product.effective_freshness_status, 'EXPIRED')
            self.assertTrue(self.product.expire_ai_verification_if_due())

        self.product.refresh_from_db()
        self.assertEqual(self.product.freshness_status, 'EXPIRED')
        self.assertFalse(self.product.ai_verified)

    def test_buyer_sees_active_verification_then_it_disappears_after_expiry(self):
        self._verify_now()
        self.client.force_authenticate(user=self.buyer)

        detail = self.client.get(f'/api/products/{self.product.id}/')
        self.assertTrue(detail.data['ai_verification_active'])
        self.assertTrue(detail.data['ai_verified'])
        self.assertEqual(detail.data['freshness_status'], 'FRESH')

        listing = self.client.get('/api/products/')
        row = next(p for p in listing.data['results'] if p['id'] == self.product.id)
        self.assertTrue(row['ai_verification_active'])
        self.assertNotIn('ai_image_reference', row)

        after = self.product.ai_verification_expires_at
        with mock.patch('django.utils.timezone.now', return_value=after):
            listing = self.client.get('/api/products/')
            row = next(p for p in listing.data['results'] if p['id'] == self.product.id)
            self.assertFalse(row['ai_verification_active'])
            self.assertFalse(row['ai_verified'])
            self.assertEqual(row['freshness_status'], 'EXPIRED')

            detail = self.client.get(f'/api/products/{self.product.id}/')
            self.assertFalse(detail.data['ai_verification_active'])
            self.assertEqual(detail.data['freshness_status'], 'EXPIRED')

        # The detail view persisted the expiry.
        self.product.refresh_from_db()
        self.assertEqual(self.product.freshness_status, 'EXPIRED')

    def test_non_fresh_statuses_are_never_active(self):
        future = timezone.now() + timedelta(hours=5)
        for value in ('PENDING', 'REVIEW', 'NOT_FRESH', 'INVALID_IMAGE', 'EXPIRED'):
            with self.subTest(status=value):
                Product.objects.filter(pk=self.product.pk).update(
                    freshness_status=value, ai_verified=True,
                    ai_verified_at=timezone.now(), ai_verification_expires_at=future,
                    ai_image_reference=self.product.image.name,
                )
                self.product.refresh_from_db()
                self.assertFalse(self.product.is_ai_verification_active)
                response = self.client.get(f'/api/products/{self.product.id}/')
                self.assertFalse(response.data['ai_verification_active'])
                self.assertFalse(response.data['ai_verified'])

    def test_expire_command(self):
        from django.core.management import call_command
        self._verify_now()
        Product.objects.filter(pk=self.product.pk).update(
            ai_verification_expires_at=timezone.now() - timedelta(seconds=1))
        out = io.StringIO()
        call_command('expire_freshness_verifications', stdout=out)
        self.product.refresh_from_db()
        self.assertEqual(self.product.freshness_status, 'EXPIRED')
        self.assertFalse(self.product.ai_verified)

    # -- 13: edits that change what was assessed invalidate it ---------------------

    def test_replacing_cover_photo_invalidates_verification(self):
        self._verify_now()
        first = self.product.images.get(is_primary=True)
        second = ProductImage.objects.create(
            product=self.product,
            image=SimpleUploadedFile('other.jpg', image_bytes(color=(120, 60, 20)), content_type='image/jpeg'),
            display_order=1,
        )
        self.client.force_authenticate(user=self.seller_user)
        response = self.client.patch(f'/api/products/{self.product.id}/', {
            'remove_image_ids': [first.id],
            'primary_image_id': second.id,
        }, format='json')

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.assertFalse(response.data['ai_verification_active'])
        self.assertEqual(response.data['freshness_status'], 'PENDING')
        self.product.refresh_from_db()
        self.assertFalse(self.product.ai_verified)
        self.assertEqual(self.product.freshness_status, 'PENDING')
        self.assertIsNone(self.product.ai_verified_at)
        self.assertIsNone(self.product.ai_verification_expires_at)
        # History is kept.
        self.assertEqual(self.product.freshness_score, 94)

    def test_uploading_new_legacy_image_invalidates_verification(self):
        self._verify_now()
        self.client.force_authenticate(user=self.seller_user)
        response = self.client.patch(f'/api/products/{self.product.id}/', {
            'image': SimpleUploadedFile('new.jpg', image_bytes(color=(10, 10, 200)), content_type='image/jpeg'),
        }, format='multipart')
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.product.refresh_from_db()
        self.assertFalse(self.product.ai_verified)
        self.assertEqual(self.product.freshness_status, 'PENDING')

    def test_changing_category_or_name_invalidates_verification(self):
        for patch in ({'category_id': None}, {'name': 'Ripe Mangoes'}):
            with self.subTest(patch=patch):
                self._verify_now()
                data = dict(patch)
                if 'category_id' in data:
                    data['category_id'] = self.other_category.id
                self.client.force_authenticate(user=self.seller_user)
                response = self.client.patch(f'/api/products/{self.product.id}/', data, format='json')
                self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
                self.product.refresh_from_db()
                self.assertFalse(self.product.ai_verified)
                self.assertEqual(self.product.freshness_status, 'PENDING')

    def test_unrelated_edits_keep_verification(self):
        self._verify_now()
        ProductImage.objects.create(
            product=self.product,
            image=SimpleUploadedFile('extra.jpg', image_bytes(), content_type='image/jpeg'),
            display_order=1,
        )
        cover = self.product.images.get(is_primary=True)
        self.client.force_authenticate(user=self.seller_user)
        # Same payload shape the Flutter edit screen sends: unchanged name,
        # category and cover id, plus a price change.
        response = self.client.patch(f'/api/products/{self.product.id}/', {
            'name': self.product.name,
            'category_id': self.category.id,
            'price': '60.00',
            'primary_image_id': cover.id,
        }, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.assertTrue(response.data['ai_verification_active'])
        self.product.refresh_from_db()
        self.assertTrue(self.product.ai_verified)

    def test_photo_changed_outside_serializer_hides_verification(self):
        self._verify_now()
        Product.objects.filter(pk=self.product.pk).update(image='products/swapped-in-admin.jpg')
        self.product.refresh_from_db()
        self.assertFalse(self.product.is_ai_verification_active)
        self.assertEqual(self.product.effective_freshness_status, 'PENDING')

    # -- rate limiting ------------------------------------------------------------

    @override_settings(CACHES={
        'default': {'BACKEND': 'django.core.cache.backends.locmem.LocMemCache', 'LOCATION': 'fresh-default'},
        'throttle': {'BACKEND': 'django.core.cache.backends.locmem.LocMemCache', 'LOCATION': 'fresh-throttle'},
    })
    def test_freshness_checks_are_rate_limited(self):
        from django.conf import settings
        rates = {**settings.REST_FRAMEWORK['DEFAULT_THROTTLE_RATES'], 'freshness_check': '2/h'}
        caches['throttle'].clear()
        with override_settings(REST_FRAMEWORK={**settings.REST_FRAMEWORK, 'DEFAULT_THROTTLE_RATES': rates}):
            codes = [self._check(text=gemini_json())[0].status_code for _ in range(3)]
        self.assertEqual(codes[:2], [status.HTTP_200_OK, status.HTTP_200_OK])
        self.assertEqual(codes[2], status.HTTP_429_TOO_MANY_REQUESTS)


# ---------------------------------------------------------------------------
# Scan before publishing (Add Product): POST /api/products/freshness-scan/
# ---------------------------------------------------------------------------
    # -- freshness percentage badge ("75% Fresh") --------------------------------

    def _api_product(self, user=None):
        self.client.force_authenticate(user=user or self.buyer)
        response = self.client.get(f'/api/products/{self.product.id}/')
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        return response.data

    def assertBadge(self, data, percentage, label, level):
        self.assertTrue(data['freshness_scanned'])
        self.assertEqual(data['freshness_percentage'], percentage)
        self.assertEqual(data['freshness_label'], label)
        self.assertEqual(data['freshness_level'], level)
        self.assertIsNotNone(data['freshness_scanned_at'])

    def assertNoBadge(self, data):
        self.assertFalse(data['freshness_scanned'])
        self.assertIsNone(data['freshness_percentage'])
        self.assertIsNone(data['freshness_label'])
        self.assertIsNone(data['freshness_level'])
        self.assertIsNone(data['freshness_scanned_at'])

    def test_unscanned_product_has_no_percentage_never_zero(self):
        self.assertNoBadge(self._api_product())

    def test_scan_result_percentage_reaches_the_product_api(self):
        cases = [
            # (Gemini answer, percentage, label, level, verified)
            (gemini_json(freshness_score=94, confidence=0.93), 94, 'Very Fresh', 'very_fresh', True),
            (gemini_json(freshness_score=75, confidence=0.9), 75, 'Fresh', 'fresh', False),
            (gemini_json(status='MODERATELY_FRESH', freshness_score=65, confidence=0.88),
             65, 'Moderately Fresh', 'moderately_fresh', False),
            (gemini_json(status='NOT_FRESH', freshness_score=40, confidence=0.9), 40, 'Less Fresh', 'less_fresh', False),
            (gemini_json(status='NOT_FRESH', freshness_score=20, confidence=0.9), 20, 'Not Fresh', 'not_fresh', False),
        ]
        for text, percentage, label, level, verified in cases:
            with self.subTest(percentage=percentage):
                scanned_at = timezone.now()
                with mock.patch('products.services.freshness_verification.timezone.now', return_value=scanned_at):
                    response, _ = self._check(text=text)
                self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
                # The scanner answer itself carries the same clean values.
                self.assertEqual(response.data['freshness_percentage'], percentage)
                self.assertEqual(response.data['freshness_label'], label)
                self.assertBadge(response.data['product'], percentage, label, level)
                self.assertEqual(response.data['ai_verified'], verified)

                data = self._api_product()
                self.assertBadge(data, percentage, label, level)
                self.assertEqual(datetime.fromisoformat(data['freshness_scanned_at']), scanned_at)
                # The percentage is the freshness score, never the AI confidence.
                self.assertNotEqual(data['freshness_percentage'], round(data['ai_confidence'] * 100))

    def test_uncertain_or_unusable_scan_saves_no_percentage(self):
        self._check(text=gemini_json(freshness_score=94, confidence=0.93))
        self.assertBadge(self._api_product(), 94, 'Very Fresh', 'very_fresh')
        cases = (
            gemini_json(status='REVIEW', freshness_score=71, confidence=0.62),
            gemini_json(status='FRESH', freshness_score=88, confidence=0.4),
            gemini_json(status='INVALID_IMAGE', image_quality='POOR', freshness_score=0, confidence=0.2),
        )
        for text in cases:
            with self.subTest(text=text):
                response, _ = self._check(text=text)
                self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
                self.assertIsNone(response.data['freshness_percentage'])
                # The older percentage does not survive a newer uncertain scan.
                self.assertNoBadge(self._api_product())

    def test_failed_scan_saves_no_percentage(self):
        from google.genai import errors as genai_errors
        error = genai_errors.ServerError(503, {'error': {'message': 'busy', 'status': 'UNAVAILABLE'}})
        response, _ = self._check(error=error)
        self.assertEqual(response.status_code, status.HTTP_503_SERVICE_UNAVAILABLE)
        self.assertNoBadge(self._api_product())
        response, _ = self._check(text=undetected_json())
        self.assertEqual(response.status_code, status.HTTP_422_UNPROCESSABLE_ENTITY)
        self.assertNoBadge(self._api_product())

    def test_replacing_the_photo_removes_the_percentage(self):
        self._check(text=gemini_json(freshness_score=75, confidence=0.9))
        self.assertBadge(self._api_product(), 75, 'Fresh', 'fresh')
        self.client.force_authenticate(user=self.seller_user)
        response = self.client.patch(f'/api/products/{self.product.id}/', {
            'image': SimpleUploadedFile('new.jpg', image_bytes(color=(10, 10, 200)), content_type='image/jpeg'),
        }, format='multipart')
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.assertNoBadge(response.data)
        self.assertNoBadge(self._api_product())

    def test_price_quantity_and_description_edits_keep_the_percentage(self):
        self._check(text=gemini_json(freshness_score=75, confidence=0.9))
        self.client.force_authenticate(user=self.seller_user)
        response = self.client.patch(f'/api/products/{self.product.id}/', {
            'name': self.product.name, 'category_id': self.category.id,
            'price': '60.00', 'quantity': '4.00', 'description': 'Picked this morning',
            'available_for_delivery': False,
        }, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.assertBadge(response.data, 75, 'Fresh', 'fresh')

    def test_percentage_ends_with_the_verification_window(self):
        self._check(text=gemini_json(freshness_score=75, confidence=0.9))
        later = timezone.now() + timedelta(hours=24, seconds=1)
        with mock.patch('django.utils.timezone.now', return_value=later):
            self.assertNoBadge(self._api_product())

    def test_feed_and_seller_list_show_the_percentage(self):
        self._check(text=gemini_json(freshness_score=75, confidence=0.9))
        unscanned = self._product_with_photo(name='Okra')
        self.client.force_authenticate(user=self.buyer)
        response = self.client.get('/api/products/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        rows = response.data['results'] if isinstance(response.data, dict) else response.data
        by_id = {row['id']: row for row in rows}
        self.assertBadge(by_id[self.product.id], 75, 'Fresh', 'fresh')
        self.assertNoBadge(by_id[unscanned.id])


@override_settings(
    MEDIA_ROOT=tempfile.mkdtemp(prefix='bagsakani-test-freshness-scan-'),
    GEMINI_API_KEY='test-key',
    GEMINI_FRESHNESS_MODEL='test-model',
    FRESHNESS_MIN_SCORE=90,
    FRESHNESS_MIN_CONFIDENCE=0.80,
    AI_VERIFICATION_DURATION_HOURS=24,
    FRESHNESS_SCAN_TOKEN_MAX_AGE_MINUTES=60,
    FRESHNESS_MAX_IMAGE_MB=5,
)
class FreshnessScanBeforePublishTests(APITestCase):
    url = '/api/products/freshness-scan/'

    @classmethod
    def tearDownClass(cls):
        from django.conf import settings
        shutil.rmtree(settings.MEDIA_ROOT, ignore_errors=True)
        super().tearDownClass()

    def setUp(self):
        self.admin = User.objects.create_superuser(email='scan_admin@example.com', name='Admin', password=PASSWORD)
        self.seller_user = self._seller('scan_seller@example.com', plan='premium')
        self.other_seller = self._seller('scan_other@example.com', plan='premium')
        self.category = Category.objects.create(name='Vegetables')
        self.photo = image_bytes(color=(200, 40, 40))

    def _seller(self, email, plan=None):
        user = User.objects.create_user(email=email, name='Seller', password=PASSWORD, role=User.Role.SELLER)
        SellerProfile.objects.create(user=user, shop_name=f'Farm {email}', status=SellerProfile.Status.APPROVED)
        if plan:
            req, _ = submit_subscription_request(user, plan, **gcash_payment(plan))
            approve_subscription_request(req, self.admin)
        return User.objects.get(pk=user.pk)

    def _scan(self, text=None, error=None, user=None, photo=None, data=None):
        client = FakeGeminiClient(text=text, error=error)
        self.client.force_authenticate(user=user or self.seller_user)
        if data is None:
            data = {'image': SimpleUploadedFile('cover.jpg', photo or self.photo, content_type='image/jpeg')}
        with mock.patch('ai_services.freshness_service._build_client', return_value=client):
            response = self.client.post(self.url, data, format='multipart')
        return response, client

    def _publish(self, token, photo=None, user=None):
        self.client.force_authenticate(user=user or self.seller_user)
        payload = {
            'name': 'Native Tomatoes', 'price': '55.00', 'quantity': '10.00', 'unit': 'kg',
            'category_id': self.category.id,
            'new_images': [SimpleUploadedFile('cover.jpg', photo or self.photo, content_type='image/jpeg')],
        }
        if token is not None:
            payload['freshness_scan_token'] = token
        response = self.client.post('/api/products/', payload, format='multipart')
        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        return response, Product.objects.get(pk=response.data['id'])

    # -- scanning the selected photo -------------------------------------------

    def test_premium_seller_scans_the_selected_photo_without_saving_anything(self):
        response, client = self._scan(text=gemini_json())

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.assertTrue(response.data['success'])
        self.assertEqual(response.data['freshness_status'], 'FRESH')
        self.assertEqual(response.data['freshness_score'], 94)
        self.assertEqual(response.data['ai_confidence'], 0.93)
        self.assertTrue(response.data['scan_token'])
        # A scan alone never verifies anything; there is no product yet.
        self.assertFalse(response.data['ai_verified'])
        self.assertFalse(response.data['ai_verification_active'])
        self.assertEqual(Product.objects.count(), 0)
        # The real uploaded photo reached Gemini as image bytes.
        self.assertEqual(len(client.calls), 1)
        self.assertGreater(len(client.calls[0]['contents'][0].inline_data.data), 0)
        self.assertNotIn('test-key', json.dumps(response.data, default=str))

    def test_missing_image_is_reported_without_calling_gemini(self):
        response, client = self._scan(text=gemini_json(), data={})
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data['error_code'], 'MISSING_IMAGE')
        self.assertEqual(response.data['message'], 'Please add a product photo first before scanning freshness.')
        self.assertEqual(client.calls, [])

    def test_corrupted_image_is_rejected_without_calling_gemini(self):
        response, client = self._scan(text=gemini_json(), photo=b'not really an image')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data['error_code'], 'INVALID_IMAGE_FILE')
        self.assertEqual(client.calls, [])

    @override_settings(FRESHNESS_MAX_IMAGE_MB=0)
    def test_oversized_image_is_rejected(self):
        response, client = self._scan(text=gemini_json())
        self.assertEqual(response.status_code, status.HTTP_413_REQUEST_ENTITY_TOO_LARGE)
        self.assertEqual(response.data['error_code'], 'INVALID_IMAGE_FILE')
        self.assertIn('too large', response.data['message'])
        self.assertEqual(client.calls, [])

    def test_unauthenticated_scan_is_rejected_without_calling_gemini(self):
        client = FakeGeminiClient(text=gemini_json())
        self.client.force_authenticate(user=None)
        with mock.patch('ai_services.freshness_service._build_client', return_value=client):
            response = self.client.post(
                self.url, {'image': SimpleUploadedFile('cover.jpg', self.photo, content_type='image/jpeg')},
                format='multipart')
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)
        self.assertEqual(client.calls, [])

    def test_wrong_extension_is_judged_by_its_bytes(self):
        # A text file named .jpg is refused; a real JPEG named .txt is scanned.
        self.client.force_authenticate(user=self.seller_user)
        client = FakeGeminiClient(text=gemini_json())
        with mock.patch('ai_services.freshness_service._build_client', return_value=client):
            bad = self.client.post(
                self.url, {'image': SimpleUploadedFile('cover.jpg', b'hello, not a photo', content_type='image/jpeg')},
                format='multipart')
            good = self.client.post(
                self.url, {'image': SimpleUploadedFile('cover.txt', self.photo, content_type='text/plain')},
                format='multipart')
        self.assertEqual(bad.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(good.status_code, status.HTTP_200_OK, good.data)
        self.assertEqual(len(client.calls), 1)

    def test_each_photo_gets_its_own_result(self):
        first, _ = self._scan(text=gemini_json(detected_product='tomato'))
        second, _ = self._scan(text=gemini_json(detected_product='eggplant', status='NOT_FRESH', freshness_score=20),
                               photo=image_bytes(color=(90, 30, 120)))
        self.assertEqual(first.data['product_name'], 'tomato')
        self.assertEqual(second.data['product_name'], 'eggplant')
        self.assertEqual(second.data['freshness_result'], 'not_fresh')
        self.assertIsNone(second.data.get('replayed'))

    def test_uncertain_outcomes_return_no_scan_token(self):
        cases = [
            (gemini_json(status='REVIEW', freshness_score=71, confidence=0.62), 'REVIEW', True),
            (gemini_json(status='INVALID_IMAGE', image_quality='POOR', freshness_score=0, confidence=0.1),
             'INVALID_IMAGE', False),
        ]
        for text, expected, success in cases:
            with self.subTest(expected=expected):
                response, _ = self._scan(text=text)
                self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
                self.assertEqual(response.data['freshness_status'], expected)
                self.assertEqual(response.data['success'], success)
                self.assertIsNone(response.data['scan_token'])
                self.assertIsNone(response.data['freshness_percentage'])
                self.assertFalse(response.data['ai_verified'])

    def test_confident_unverified_outcomes_return_a_percentage_token(self):
        cases = [
            (gemini_json(status='NOT_FRESH', freshness_score=30, confidence=0.9), 'NOT_FRESH', 30, 'Less Fresh'),
            # AI says FRESH but below Django's threshold: a percentage, not verified.
            (gemini_json(status='FRESH', freshness_score=85, confidence=0.95), 'REVIEW', 85, 'Fresh'),
        ]
        for text, expected, percentage, label in cases:
            with self.subTest(expected=expected):
                response, _ = self._scan(text=text)
                self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
                self.assertEqual(response.data['freshness_status'], expected)
                self.assertTrue(response.data['scan_token'])
                self.assertEqual(response.data['freshness_percentage'], percentage)
                self.assertEqual(response.data['freshness_label'], label)
                self.assertFalse(response.data['ai_verified'])

    def test_gemini_failure_returns_clean_error_and_no_token(self):
        from google.genai import errors as genai_errors
        error = genai_errors.ServerError(503, {'error': {'message': 'internal detail', 'status': 'UNAVAILABLE'}})
        response, _ = self._scan(error=error)
        self.assertEqual(response.status_code, status.HTTP_503_SERVICE_UNAVAILABLE)
        self.assertFalse(response.data['success'])
        self.assertNotIn('scan_token', response.data)
        self.assertNotIn('internal detail', json.dumps(response.data))

    def test_gemini_timeout_returns_504(self):
        response, _ = self._scan(error=httpx.ReadTimeout('slow'))
        self.assertEqual(response.status_code, status.HTTP_504_GATEWAY_TIMEOUT)
        self.assertEqual(response.data['error_code'], 'AI_TIMEOUT')

    def test_unrelated_photo_is_product_undetected_and_not_charged(self):
        from subscriptions.models import AIScanUsage

        response, client = self._scan(text=undetected_json())

        self.assertEqual(len(client.calls), 1)
        self.assertEqual(response.status_code, status.HTTP_422_UNPROCESSABLE_ENTITY)
        self.assertEqual(response.data['error_code'], 'PRODUCT_UNDETECTED')
        self.assertFalse(response.data['product_detected'])
        self.assertIsNone(response.data['confidence'])
        self.assertIsNone(response.data['freshness_score'])
        self.assertNotIn('scan_token', response.data)
        self.assertEqual(response.data['scan_allowance']['used'], 0)
        self.assertFalse(AIScanUsage.objects.filter(
            user=self.seller_user, status__in=AIScanUsage.COUNTED_STATUSES).exists())
        self.assertEqual(Product.objects.count(), 0)

    def test_blank_photo_is_poor_quality_and_not_charged(self):
        buf = io.BytesIO()
        PILImage.new('RGB', (500, 500), 'white').save(buf, 'JPEG')
        response, client = self._scan(text=gemini_json(), photo=buf.getvalue())
        self.assertEqual(response.status_code, status.HTTP_422_UNPROCESSABLE_ENTITY)
        self.assertEqual(response.data['error_code'], 'POOR_IMAGE_QUALITY')
        self.assertEqual(response.data['scan_allowance']['used'], 0)
        self.assertEqual(client.calls, [])

    def test_successful_scan_is_charged_once(self):
        response, _ = self._scan(text=gemini_json())
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['scan_allowance']['used'], 1)
        self.assertEqual(response.data['freshness_result'], 'fresh')
        self.assertTrue(response.data['product_detected'])

    def test_unauthenticated_request_is_refused(self):
        response = self.client.post(self.url, {}, format='multipart')
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)

    def test_buyer_cannot_scan(self):
        buyer = User.objects.create_user(email='scan_buyer@example.com', name='Buyer', password=PASSWORD)
        response, client = self._scan(text=gemini_json(), user=buyer)
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(client.calls, [])

    @staticmethod
    def _without_trial(user):
        from subscriptions.entitlements import get_subscription
        from subscriptions.models import TrialRedemption
        get_subscription(user)  # the trial is granted on first use; then backdate it
        past = dict(trial_started_at=timezone.now() - timedelta(days=20), trial_ends_at=timezone.now() - timedelta(days=6))
        SellerSubscription.objects.filter(user=user).update(**past)
        TrialRedemption.objects.filter(user=user).update(started_at=past['trial_started_at'], ends_at=past['trial_ends_at'])
        return User.objects.get(pk=user.pk)

    def test_unpaid_states_scan_on_the_free_allowance(self):
        def free():
            return self._without_trial(self._seller('scan_free@example.com'))

        def pending():
            user = self._seller('scan_pending@example.com')
            submit_subscription_request(user, 'premium', **gcash_payment('premium'))
            return self._without_trial(user)

        def rejected():
            user = self._seller('scan_rejected@example.com')
            req, _ = submit_subscription_request(user, 'premium', **gcash_payment('premium'))
            reject_subscription_request(req, self.admin, 'Unverified payment')
            return self._without_trial(user)

        def expired():
            user = self._seller('scan_expired@example.com', plan='premium')
            SellerSubscription.objects.filter(user=user).update(end_date=timezone.now() - timedelta(minutes=1))
            return self._without_trial(user)

        for make in (free, pending, rejected, expired):
            with self.subTest(plan=make.__name__):
                response, client = self._scan(text=gemini_json(), user=make())
                self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
                self.assertEqual(len(client.calls), 1)
                self.assertEqual(response.data['scan_allowance']['limit'], 5)

    def test_trial_and_pro_sellers_can_scan(self):
        for email, plan in (('scan_trial@example.com', None), ('scan_pro@example.com', 'pro')):
            with self.subTest(plan=plan or 'trial'):
                response, client = self._scan(text=gemini_json(), user=self._seller(email, plan=plan))
                self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
                self.assertEqual(len(client.calls), 1)

    # -- publishing with the scanned photo ---------------------------------------

    def test_publishing_the_scanned_photo_applies_the_verification(self):
        scanned_at = timezone.now() - timedelta(minutes=5)
        with mock.patch('products.services.freshness_verification.timezone.now', return_value=scanned_at):
            scan, _ = self._scan(text=gemini_json())
        response, product = self._publish(scan.data['scan_token'])

        self.assertTrue(response.data['ai_verification_active'])
        self.assertTrue(response.data['ai_verified'])
        self.assertEqual(response.data['freshness_status'], 'FRESH')
        self.assertEqual(product.freshness_score, 94)
        # The 24 hours run from the scan itself, not from publishing.
        self.assertEqual(product.ai_verified_at, scanned_at)
        self.assertEqual(product.ai_verification_expires_at, scanned_at + timedelta(hours=24))
        self.assertEqual(product.ai_image_reference, product.image.name)

    def test_publishing_without_a_token_leaves_the_product_pending(self):
        response, product = self._publish(None)
        self.assertFalse(response.data['ai_verification_active'])
        self.assertEqual(product.freshness_status, 'PENDING')

    def test_token_for_a_different_photo_is_ignored(self):
        scan, _ = self._scan(text=gemini_json())
        response, product = self._publish(scan.data['scan_token'], photo=image_bytes(color=(10, 10, 200)))
        self.assertFalse(response.data['ai_verification_active'])
        self.assertFalse(product.ai_verified)
        self.assertEqual(product.freshness_status, 'PENDING')

    def test_token_issued_to_another_seller_is_ignored(self):
        scan, _ = self._scan(text=gemini_json(), user=self.other_seller)
        _, product = self._publish(scan.data['scan_token'])
        self.assertFalse(product.ai_verified)

    def test_tampered_or_forged_token_is_ignored_and_product_still_saves(self):
        scan, _ = self._scan(text=gemini_json())
        _, product = self._publish(scan.data['scan_token'][:-4] + 'AAAA')
        self.assertFalse(product.ai_verified)
        _, product = self._publish('ai_verified=true')
        self.assertFalse(product.ai_verified)

    def test_stale_token_is_ignored(self):
        scan, _ = self._scan(text=gemini_json())
        later = (timezone.now() + timedelta(minutes=61)).timestamp()
        with mock.patch('django.core.signing.time.time', return_value=later):
            _, product = self._publish(scan.data['scan_token'])
        self.assertFalse(product.ai_verified)

    def test_plan_lapse_between_scan_and_publish_keeps_the_scanned_result(self):
        # The scan was already charged, and every plan includes AI freshness,
        # so a lapse to Free before publishing does not discard the result.
        scan, _ = self._scan(text=gemini_json())
        SellerSubscription.objects.filter(user=self.seller_user).update(
            end_date=timezone.now() - timedelta(minutes=1))
        # Real requests load the user afresh; the test client reuses one instance.
        self.seller_user = self._without_trial(self.seller_user)
        _, product = self._publish(scan.data['scan_token'])
        self.assertTrue(product.ai_verified)

    def test_client_cannot_claim_verification_while_publishing(self):
        self.client.force_authenticate(user=self.seller_user)
        response = self.client.post('/api/products/', {
            'name': 'Native Tomatoes', 'price': '55.00', 'quantity': '10.00', 'unit': 'kg',
            'category_id': self.category.id,
            'ai_verified': 'true', 'freshness_status': 'FRESH', 'freshness_score': '99',
            'ai_verification_expires_at': (timezone.now() + timedelta(days=9)).isoformat(),
        }, format='multipart')
        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        product = Product.objects.get(pk=response.data['id'])
        self.assertFalse(product.ai_verified)
        self.assertEqual(product.freshness_status, 'PENDING')
        self.assertIsNone(product.freshness_score)

    def test_token_is_ignored_on_edit(self):
        scan, _ = self._scan(text=gemini_json())
        _, product = self._publish(None)
        self.client.force_authenticate(user=self.seller_user)
        response = self.client.patch(f'/api/products/{product.id}/', {
            'price': '60.00', 'freshness_scan_token': scan.data['scan_token'],
        }, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        product.refresh_from_db()
        self.assertFalse(product.ai_verified)

    # -- freshness percentage carried from the scan to the feed ------------------

    def test_publishing_a_scanned_photo_shows_its_percentage_in_the_feed(self):
        scan, _ = self._scan(text=gemini_json(freshness_score=75, confidence=0.9))
        self.assertEqual(scan.data['freshness_percentage'], 75)
        self.assertEqual(scan.data['freshness_label'], 'Fresh')
        response, product = self._publish(scan.data['scan_token'])

        self.assertTrue(response.data['freshness_scanned'])
        self.assertEqual(response.data['freshness_percentage'], 75)
        self.assertEqual(response.data['freshness_label'], 'Fresh')
        # 75 is a percentage for buyers, not the "Fresh & Verified" badge.
        self.assertFalse(response.data['ai_verified'])
        self.assertEqual(product.freshness_status, 'REVIEW')
        self.assertIsNotNone(product.freshness_scanned_at)

        # A multipart form without is_available saves the listing hidden; list it.
        Product.objects.filter(pk=product.pk).update(is_available=True)
        buyer = User.objects.create_user(email='feed_buyer@example.com', name='Buyer', password=PASSWORD)
        self.client.force_authenticate(user=buyer)
        feed = self.client.get('/api/products/')
        rows = feed.data['results'] if isinstance(feed.data, dict) else feed.data
        row = next(r for r in rows if r['id'] == product.id)
        self.assertEqual((row['freshness_percentage'], row['freshness_label']), (75, 'Fresh'))

    def test_publishing_a_verified_scan_shows_very_fresh(self):
        scan, _ = self._scan(text=gemini_json(freshness_score=91, confidence=0.93))
        response, _ = self._publish(scan.data['scan_token'])
        self.assertTrue(response.data['ai_verified'])
        self.assertEqual(response.data['freshness_percentage'], 91)
        self.assertEqual(response.data['freshness_label'], 'Very Fresh')

    def test_publishing_without_a_scan_has_no_percentage(self):
        response, product = self._publish(None)
        self.assertFalse(response.data['freshness_scanned'])
        self.assertIsNone(response.data['freshness_percentage'])
        self.assertIsNone(response.data['freshness_label'])
        self.assertIsNone(product.freshness_scanned_at)

    def test_token_for_a_different_photo_gives_no_percentage(self):
        scan, _ = self._scan(text=gemini_json(freshness_score=75, confidence=0.9))
        response, _ = self._publish(scan.data['scan_token'], photo=image_bytes(color=(10, 10, 200)))
        self.assertFalse(response.data['freshness_scanned'])
        self.assertIsNone(response.data['freshness_percentage'])


class FreshnessLevelTests(SimpleTestCase):

    def test_bands(self):
        from products.freshness_levels import freshness_level
        cases = {
            100: 'Very Fresh', 95: 'Very Fresh', 90: 'Very Fresh',
            89: 'Fresh', 75: 'Fresh',
            74: 'Moderately Fresh', 50: 'Moderately Fresh',
            49: 'Less Fresh', 25: 'Less Fresh',
            24: 'Not Fresh', 0: 'Not Fresh',
        }
        for score, label in cases.items():
            with self.subTest(score=score):
                self.assertEqual(freshness_level(score).label, label)

    def test_no_score_has_no_label_or_percentage(self):
        from products.freshness_levels import percentage_payload
        self.assertEqual(percentage_payload(None), {
            'freshness_percentage': None, 'freshness_label': None, 'freshness_level': None,
        })
