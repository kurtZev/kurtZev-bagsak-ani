"""
ID Analyzer client, response normalization and SMS delivery -- all with
mocked HTTP; nothing here reaches the real ID Analyzer or Semaphore APIs.

``scan_response`` / ``face_response`` build provider-shaped bodies
(https://developer.idanalyzer.com/help/understanding-scan-response) for the
API tests as well.
"""
from unittest import mock

import requests
from django.test import SimpleTestCase, override_settings

from seller_verification.services import id_analyzer_service as provider
from seller_verification.services import otp, sms

FAKE_KEY = 'test-idanalyzer-key-not-real'


def _warning(code, decision='reject'):
    return {'code': code, 'description': 'x', 'severity': 'high', 'confidence': 0.99, 'decision': decision}


def scan_response(decision='accept', warnings=(), name='JUAN SANTOS DELA CRUZ', number='1234-5678-9012-3456',
                  dob='1980/05/17', country='PH', doc_type='I', txn='txn-doc-1'):
    data = {}
    if name:
        data['fullName'] = [{'value': name, 'confidence': 0.98, 'source': 'visual', 'index': 0}]
    if number:
        data['documentNumber'] = [{'value': number, 'confidence': 0.97, 'source': 'visual', 'index': 0}]
    if dob:
        data['dob'] = [{'value': dob, 'confidence': 0.97, 'source': 'visual', 'index': 0}]
    if country:
        data['countryIso2'] = [{'value': country, 'confidence': 1, 'source': 'visual', 'index': 0}]
    if doc_type:
        data['documentType'] = [{'value': doc_type, 'confidence': 1, 'source': 'visual', 'index': 0}]
    return {
        'success': True,
        'transactionId': txn,
        'data': data,
        'warning': [w if isinstance(w, dict) else _warning(w) for w in warnings],
        'decision': decision,
        'reviewScore': 0,
        'rejectScore': 0,
    }


def face_response(decision='accept', warnings=(), score=0.91, txn='txn-face-1'):
    body = {
        'success': True,
        'transactionId': txn,
        'warning': [w if isinstance(w, dict) else _warning(w) for w in warnings],
        'decision': decision,
    }
    if score is not None:
        body['scores'] = {'faceCompare': score}
    return body


def _http(status_code=200, body=None):
    response = mock.Mock(status_code=status_code)
    if body is None:
        response.json.side_effect = ValueError('no json')
    else:
        response.json.return_value = body
    return response


class DocumentNormalizationTests(SimpleTestCase):

    def test_accepted_document_passes_with_ocr_supported_and_authentic(self):
        result = provider.normalize_document_response(scan_response(), expected_type='I')
        self.assertEqual(result.outcome, 'PASSED')
        self.assertTrue(result.ocr_succeeded)
        self.assertTrue(result.document_supported)
        self.assertTrue(result.authenticity_passed)
        self.assertEqual(result.full_name, 'JUAN SANTOS DELA CRUZ')
        self.assertEqual(result.date_of_birth, '1980-05-17')
        self.assertEqual(result.transaction_id, 'txn-doc-1')

    def test_readable_text_is_not_proof_of_authenticity(self):
        # OCR worked perfectly, but the provider flagged forgery.
        result = provider.normalize_document_response(
            scan_response(decision='reject', warnings=['IMAGE_FORGERY']), expected_type='I',
        )
        self.assertTrue(result.ocr_succeeded)
        self.assertFalse(result.authenticity_passed)
        self.assertEqual(result.outcome, 'FAILED')

    def test_review_decision_is_neither_passed_nor_failed(self):
        result = provider.normalize_document_response(
            scan_response(decision='review', warnings=[_warning('IMAGE_EDITED', 'review')]), expected_type='I',
        )
        self.assertEqual(result.outcome, 'REVIEW')
        self.assertFalse(result.authenticity_passed)

    def test_review_without_authenticity_warnings_leaves_authenticity_undetermined(self):
        result = provider.normalize_document_response(
            scan_response(decision='review', warnings=[_warning('MISSING_ADDRESS', 'review')]), expected_type='I',
        )
        self.assertEqual(result.outcome, 'REVIEW')
        self.assertIsNone(result.authenticity_passed)

    def test_unrecognized_document_is_unsupported(self):
        result = provider.normalize_document_response(
            scan_response(decision='reject', warnings=['UNRECOGNIZED_DOCUMENT'], name='', number='', dob='',
                          country='', doc_type=''),
        )
        self.assertEqual(result.outcome, 'UNSUPPORTED')
        self.assertFalse(result.document_supported)
        self.assertFalse(result.ocr_succeeded)

    def test_foreign_document_is_unsupported_even_if_accepted(self):
        result = provider.normalize_document_response(scan_response(country='US'), expected_type='I')
        self.assertEqual(result.outcome, 'UNSUPPORTED')

    def test_wrong_document_type_is_reported_as_type_mismatch(self):
        result = provider.normalize_document_response(scan_response(doc_type='D'), expected_type='P')
        self.assertEqual(result.outcome, 'UNSUPPORTED')
        self.assertEqual(result.detail, 'TYPE_MISMATCH')

    def test_expired_document(self):
        result = provider.normalize_document_response(
            scan_response(decision='reject', warnings=['DOCUMENT_EXPIRED']), expected_type='I',
        )
        self.assertEqual(result.outcome, 'EXPIRED')

    def test_blurry_photo_asks_for_a_retake(self):
        result = provider.normalize_document_response(
            scan_response(decision='reject', warnings=['IMAGE_TOO_BLURRY'], name='', number='', dob=''),
            expected_type='I',
        )
        self.assertEqual(result.outcome, 'RETAKE')
        self.assertEqual(result.detail, 'BLURRY')

    def test_informational_warning_does_not_block(self):
        # A warning whose own decision is "accept" does not count.
        result = provider.normalize_document_response(
            scan_response(warnings=[_warning('GLARE_DETECTED', 'accept')]), expected_type='I',
        )
        self.assertEqual(result.outcome, 'PASSED')
        self.assertEqual(result.warning_codes, ['GLARE_DETECTED'])

    def test_accept_without_readable_data_goes_to_review(self):
        result = provider.normalize_document_response(
            scan_response(name='', number='', dob=''), expected_type='I',
        )
        self.assertEqual(result.outcome, 'REVIEW')

    def test_name_assembled_from_parts_and_personal_number_fallback(self):
        raw = scan_response(name='', number='')
        raw['data']['firstName'] = [{'value': 'MARIA CLARA', 'confidence': 0.9}]
        raw['data']['lastName'] = [{'value': 'SANTOS', 'confidence': 0.9}]
        raw['data']['personalNumber'] = [{'value': 'PSN-0001', 'confidence': 0.9}]
        result = provider.normalize_document_response(raw, expected_type='I')
        self.assertEqual(result.full_name, 'MARIA CLARA SANTOS')
        self.assertEqual(result.document_number, 'PSN-0001')

    def test_repr_never_contains_personal_data(self):
        result = provider.normalize_document_response(scan_response(), expected_type='I')
        text = repr(result)
        self.assertNotIn('DELA CRUZ', text)
        self.assertNotIn('1234-5678', text)
        self.assertNotIn('1980', text)


class FaceNormalizationTests(SimpleTestCase):

    def test_match_and_liveness_pass(self):
        result = provider.normalize_face_response(face_response())
        self.assertEqual(result.outcome, 'PASSED')
        self.assertTrue(result.face_match_passed)
        self.assertTrue(result.liveness_passed)
        self.assertEqual(result.face_match_score, 0.91)

    def test_face_mismatch(self):
        result = provider.normalize_face_response(face_response(decision='reject', warnings=['FACE_MISMATCH'],
                                                                score=0.2))
        self.assertEqual(result.outcome, 'FACE_MISMATCH')
        self.assertFalse(result.face_match_passed)
        self.assertTrue(result.liveness_passed)

    def test_liveness_failure_even_if_weighted_as_accept(self):
        result = provider.normalize_face_response(
            face_response(decision='accept', warnings=[_warning('FACE_LIVENESS_ERR', 'accept')]),
        )
        self.assertEqual(result.outcome, 'LIVENESS_FAILED')
        self.assertFalse(result.liveness_passed)

    def test_selfie_identical_to_id_photo_fails_liveness(self):
        result = provider.normalize_face_response(face_response(decision='review', warnings=['FACE_IDENTICAL']))
        self.assertEqual(result.outcome, 'LIVENESS_FAILED')

    def test_no_face_in_selfie_asks_for_retake(self):
        result = provider.normalize_face_response(face_response(decision='reject',
                                                                warnings=['SELFIE_MULTIPLE_FACES'], score=None))
        self.assertEqual(result.outcome, 'RETAKE_SELFIE')
        self.assertEqual(result.detail, 'MULTIPLE_FACES')
        self.assertIsNone(result.face_match_passed)

    def test_unreadable_face_on_id_asks_for_new_id_photo(self):
        result = provider.normalize_face_response(face_response(decision='reject',
                                                                warnings=['DOCUMENT_FACE_NOT_FOUND']))
        self.assertEqual(result.outcome, 'RETAKE_DOCUMENT')

    def test_provider_internal_error_is_unavailable(self):
        with self.assertRaises(provider.IDAnalyzerUnavailable):
            provider.normalize_face_response(face_response(warnings=['INTERNAL_FACE_VERIFICATION_ERR']))


@override_settings(DEBUG=False)
class ClientTests(SimpleTestCase):

    def _client(self, session):
        return provider.IDAnalyzerClient(FAKE_KEY, 'https://api2.idanalyzer.com/', 'profile-1', timeout=5,
                                         session=session)

    def test_document_request_shape(self):
        session = mock.Mock()
        session.post.return_value = _http(200, scan_response())
        result = self._client(session).verify_document(b'front', b'back', restrict_type='I', custom_data='ref-1')

        url = session.post.call_args.args[0]
        kwargs = session.post.call_args.kwargs
        self.assertEqual(url, 'https://api2.idanalyzer.com/scan')
        self.assertEqual(kwargs['headers']['X-API-KEY'], FAKE_KEY)
        self.assertEqual(kwargs['json']['profile'], 'profile-1')
        self.assertEqual(kwargs['json']['restrictCountry'], 'PH')
        self.assertEqual(kwargs['json']['restrictType'], 'I')
        self.assertEqual(kwargs['json']['document'], 'ZnJvbnQ=')
        self.assertEqual(kwargs['json']['documentBack'], 'YmFjaw==')
        self.assertTrue(kwargs['timeout'])
        self.assertEqual(result.outcome, 'PASSED')

    def test_face_request_sends_reference_and_frames(self):
        session = mock.Mock()
        session.post.return_value = _http(200, face_response())
        self._client(session).verify_face(b'id', [b'one', b'two'])
        self.assertTrue(session.post.call_args.args[0].endswith('/face'))
        payload = session.post.call_args.kwargs['json']
        self.assertEqual(payload['reference'], 'aWQ=')
        self.assertEqual(payload['face'], 'b25l,dHdv')

    def test_timeout(self):
        session = mock.Mock()
        session.post.side_effect = requests.Timeout()
        with self.assertRaises(provider.IDAnalyzerTimeout):
            self._client(session).verify_document(b'front')

    def test_connection_error_is_unavailable(self):
        session = mock.Mock()
        session.post.side_effect = requests.ConnectionError()
        with self.assertRaises(provider.IDAnalyzerUnavailable):
            self._client(session).verify_document(b'front')

    def test_bad_key_is_a_credentials_problem(self):
        session = mock.Mock()
        session.post.return_value = _http(401, {'success': False, 'error': {
            'status': 401, 'code': 'ERROR_UNAUTHORIZED', 'message': 'Failed to authenticate user'}})
        with self.assertRaises(provider.IDAnalyzerRequestRejected) as ctx:
            self._client(session).verify_document(b'front')
        self.assertTrue(ctx.exception.is_credentials_problem)

    def test_server_error_and_rate_limit_are_unavailable(self):
        for code in (429, 500, 503):
            session = mock.Mock()
            session.post.return_value = _http(code, None)
            with self.assertRaises(provider.IDAnalyzerUnavailable):
                self._client(session).verify_document(b'front')

    def test_error_object_with_200_is_not_treated_as_success(self):
        session = mock.Mock()
        session.post.return_value = _http(200, {'success': False, 'error': {'code': 'X', 'message': 'y'}})
        with self.assertRaises(provider.IDAnalyzerError):
            self._client(session).verify_document(b'front')

    def test_key_and_personal_data_never_logged_or_printed(self):
        session = mock.Mock()
        session.post.return_value = _http(200, scan_response())
        client = self._client(session)
        self.assertNotIn(FAKE_KEY, repr(client))
        with self.assertLogs('seller_verification', level='DEBUG') as logs:
            client.verify_document(b'front')
            session.post.return_value = _http(401, {'error': {'code': 'ERROR_UNAUTHORIZED', 'message': FAKE_KEY}})
            with self.assertRaises(provider.IDAnalyzerRequestRejected):
                client.verify_document(b'front')
        output = '\n'.join(logs.output)
        for secret in (FAKE_KEY, 'DELA CRUZ', '1234-5678', '1980', 'ZnJvbnQ='):
            self.assertNotIn(secret, output)
        self.assertIn('txn-doc-1', output)


class ConfigurationTests(SimpleTestCase):

    @override_settings(ID_ANALYZER_API_KEY='', ID_ANALYZER_PROFILE_ID='p', ID_ANALYZER_BASE_URL='https://x')
    def test_missing_key_reported_by_name_only(self):
        self.assertEqual(provider.configuration_problems(), ['ID_ANALYZER_API_KEY is not set'])
        with self.assertRaises(provider.IDAnalyzerNotConfigured):
            provider.IDAnalyzerClient.from_settings()

    @override_settings(DEBUG=False, ID_ANALYZER_API_KEY='k', ID_ANALYZER_PROFILE_ID='p',
                       ID_ANALYZER_BASE_URL='http://api2.idanalyzer.com')
    def test_plain_http_refused_in_production(self):
        self.assertEqual(provider.configuration_problems(), ['ID_ANALYZER_BASE_URL must use https://'])

    @override_settings(ID_ANALYZER_API_KEY='k', ID_ANALYZER_PROFILE_ID='p',
                       ID_ANALYZER_BASE_URL='https://api2.idanalyzer.com')
    def test_configured(self):
        self.assertTrue(provider.is_configured())


class OtpHelperTests(SimpleTestCase):

    def test_ph_mobile_spellings(self):
        for raw in ('09171234567', '0917 123 4567', '+639171234567', '639171234567', '9171234567'):
            self.assertEqual(otp.normalize_ph_mobile(raw), '+639171234567')
        for raw in ('', '12345', '+15551234567', '0817123456', '0917123456789'):
            self.assertIsNone(otp.normalize_ph_mobile(raw))

    def test_code_hash_is_bound_to_verification_and_number(self):
        stored = otp.hash_code(1, '+639171234567', '123456')
        self.assertNotIn('123456', stored)
        self.assertTrue(otp.code_matches(stored, 1, '+639171234567', '123456'))
        self.assertFalse(otp.code_matches(stored, 2, '+639171234567', '123456'))
        self.assertFalse(otp.code_matches(stored, 1, '+639179999999', '123456'))
        self.assertFalse(otp.code_matches(stored, 1, '+639171234567', '654321'))
        self.assertFalse(otp.code_matches(stored, 1, '+639171234567', 'abcdef'))


class SmsBackendTests(SimpleTestCase):

    @override_settings(DEBUG=False, SMS_BACKEND='console')
    def test_console_backend_refused_in_production(self):
        self.assertFalse(sms.is_available())
        with self.assertRaises(sms.SMSNotConfigured):
            sms.send_verification_code('+639171234567', '123456', 5)

    @override_settings(SMS_BACKEND='disabled')
    def test_disabled(self):
        self.assertFalse(sms.is_available())

    @override_settings(SMS_BACKEND='semaphore', SEMAPHORE_API_KEY='sem-key', SEMAPHORE_SENDER_NAME='BAGSAKANI')
    def test_semaphore_request(self):
        with mock.patch('seller_verification.services.sms.requests.post') as post:
            post.return_value = _http(200, [{'message_id': 1, 'status': 'Pending', 'code': '123456'}])
            sms.send_verification_code('+639171234567', '123456', 5)
        self.assertEqual(post.call_args.args[0], sms.SEMAPHORE_OTP_URL)
        data = post.call_args.kwargs['data']
        self.assertEqual(data['number'], '639171234567')
        self.assertEqual(data['code'], '123456')
        self.assertIn('{otp}', data['message'])
        self.assertEqual(data['sendername'], 'BAGSAKANI')

    @override_settings(SMS_BACKEND='semaphore', SEMAPHORE_API_KEY='sem-key')
    def test_semaphore_failures(self):
        for response in (_http(500, None), _http(200, []), _http(200, [{'status': 'Failed'}])):
            with mock.patch('seller_verification.services.sms.requests.post', return_value=response):
                with self.assertRaises(sms.SMSError):
                    sms.send_verification_code('+639171234567', '123456', 5)
        with mock.patch('seller_verification.services.sms.requests.post', side_effect=requests.Timeout()):
            with self.assertRaises(sms.SMSError):
                sms.send_verification_code('+639171234567', '123456', 5)
