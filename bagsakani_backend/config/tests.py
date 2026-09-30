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
