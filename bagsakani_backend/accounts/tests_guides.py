from django.test import TestCase
from rest_framework.test import APIClient

from market.testing import user


class GuidesTests(TestCase):
    def test_done_and_later_are_kept_on_the_user(self):
        u = user('g@guides.test')
        c = APIClient()
        c.force_authenticate(u)
        r = c.get('/api/users/me/guides/')
        self.assertEqual((r.data['done'], r.data['later']), ({}, {}))
        self.assertIn({'id': 'farmer_walk_in', 'role': 'farmer'}, r.data['guides'])
        self.assertEqual(c.post('/api/users/me/guides/', {'done': 'buyer_order'}, format='json').status_code, 200)
        c.post('/api/users/me/guides/', {'later': 'farmer'}, format='json')
        self.assertEqual(c.post('/api/users/me/guides/', {'done': 'hack'}, format='json').status_code, 400)
        r = c.get('/api/users/me/guides/')
        self.assertEqual(set(r.data['done']), {'buyer_order'})
        self.assertEqual(set(r.data['later']), {'farmer'})
        c.post('/api/users/me/guides/', {'undone': 'buyer_order'}, format='json')
        self.assertEqual(c.get('/api/users/me/guides/').data['done'], {})
        self.assertEqual(APIClient().get('/api/users/me/guides/').status_code, 401)
