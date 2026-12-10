from django.test import SimpleTestCase


class HealthzTests(SimpleTestCase):
    # SimpleTestCase fails the test on any database query.

    def test_returns_ok_without_auth(self):
        response = self.client.get('/healthz')
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'status': 'ok'})

    def test_head_is_allowed(self):
        self.assertEqual(self.client.head('/healthz').status_code, 200)

    def test_post_is_rejected(self):
        self.assertEqual(self.client.post('/healthz').status_code, 405)


class ServerTimingTests(SimpleTestCase):
    def test_header_reports_app_and_db_time(self):
        response = self.client.get('/healthz')
        header = response['Server-Timing']
        self.assertRegex(header, r'^app;dur=\d+, db;dur=\d+;desc="0 queries"$')


from django.test import TestCase as _DbTestCase  # noqa: E402


class ServerTimingCountsQueriesTests(_DbTestCase):
    def test_counts_the_queries_of_the_request(self):
        response = self.client.get('/api/market/rules/')
        self.assertEqual(response.status_code, 200)
        self.assertRegex(response['Server-Timing'], r'db;dur=\d+;desc="[1-9]\d* queries"$')
