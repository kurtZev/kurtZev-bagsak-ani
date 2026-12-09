from unittest import mock

from django.test import TestCase, override_settings


@override_settings(CRON_SECRET='s3cret')
class CronEndpointTests(TestCase):
    url = '/internal/cron/escalate-verifications/'

    def test_refuses_without_the_secret(self):
        self.assertEqual(self.client.post(self.url).status_code, 403)
        self.assertEqual(self.client.post(self.url, HTTP_X_CRON_SECRET='nope').status_code, 403)

    @override_settings(CRON_SECRET='')
    def test_refuses_when_no_secret_is_configured(self):
        self.assertEqual(self.client.post(self.url, HTTP_X_CRON_SECRET='').status_code, 403)

    def test_get_is_not_allowed(self):
        self.assertEqual(self.client.get(self.url, HTTP_X_CRON_SECRET='s3cret').status_code, 405)

    def test_unknown_job(self):
        r = self.client.post('/internal/cron/drop-tables/', HTTP_X_CRON_SECRET='s3cret')
        self.assertEqual(r.status_code, 404)

    def test_runs_the_listed_command(self):
        with mock.patch('config.cron.call_command') as call:
            r = self.client.post(self.url, HTTP_X_CRON_SECRET='s3cret')
        self.assertEqual(r.status_code, 200)
        call.assert_called_once()
        self.assertEqual(call.call_args.args[0], 'escalate_producer_verifications')
