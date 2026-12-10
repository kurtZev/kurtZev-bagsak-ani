"""While the AI freshness check is off, Admin shows none of its fields."""
from django.contrib.admin.sites import site
from django.test import RequestFactory, TestCase, override_settings

from products.models import Product
from subscriptions.models import SellerSubscription

AI_NAMES = {'ai_scans_allowed', 'ai_scans_used', 'ai_scans_remaining', 'bonus_ai_scans',
            'ai_scan_usage', 'ai_scan_period'}


def _fields(fieldsets):
    return {f for _, opts in fieldsets for f in opts['fields']}


class AdminHidesAiFreshness(TestCase):
    def setUp(self):
        self.request = RequestFactory().get('/admin/')
        self.sub_admin = site._registry[SellerSubscription]
        self.product_admin = site._registry[Product]

    @override_settings(AI_FRESHNESS_ENABLED=False)
    def test_off_hides_ai_columns_and_fields(self):
        self.assertFalse(AI_NAMES & set(self.sub_admin.get_list_display(self.request)))
        self.assertFalse(AI_NAMES & _fields(self.sub_admin.get_fieldsets(self.request)))
        self.assertNotIn('freshness_score', _fields(self.product_admin.get_fieldsets(self.request)))
        # Everything else stays.
        self.assertIn('products_usage', self.sub_admin.get_list_display(self.request))
        self.assertIn('name', _fields(self.product_admin.get_fieldsets(self.request)))

    @override_settings(AI_FRESHNESS_ENABLED=True)
    def test_on_shows_them_again(self):
        self.assertTrue(AI_NAMES <= (set(self.sub_admin.get_list_display(self.request))
                                     | _fields(self.sub_admin.get_fieldsets(self.request))))
        self.assertIn('freshness_score', _fields(self.product_admin.get_fieldsets(self.request)))
