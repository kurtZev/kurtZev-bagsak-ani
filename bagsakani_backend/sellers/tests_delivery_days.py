"""Delivery days: set by the farmer on any plan, shown to buyers as one line."""
from datetime import time
from types import SimpleNamespace

from django.test import SimpleTestCase, TestCase
from rest_framework.test import APIClient

from market.testing import commodity, product, seller, user

from .schedule import delivery_schedule_text


def farm(days=(), cutoff=None, day_before=True, note=''):
    return SimpleNamespace(delivery_days=list(days), delivery_cutoff_time=cutoff,
                           delivery_cutoff_day_before=day_before, delivery_days_note=note)


class ScheduleTextTests(SimpleTestCase):

    def test_empty_means_hidden(self):
        self.assertEqual(delivery_schedule_text(farm()), '')
        self.assertEqual(delivery_schedule_text(farm(cutoff=time(17), note='x')), '')

    def test_days_in_week_order(self):
        self.assertEqual(delivery_schedule_text(farm(['FRI', 'TUE'])), 'Delivers: Tue, Fri')

    def test_cutoff_and_note(self):
        self.assertEqual(delivery_schedule_text(farm(['TUE', 'FRI'], time(17))),
                         'Delivers: Tue, Fri · order by 5 PM the day before')
        self.assertEqual(delivery_schedule_text(farm(['SAT'], time(9, 30), day_before=False, note='Pototan only')),
                         'Delivers: Sat · order by 9:30 AM the same day · Pototan only')
        self.assertEqual(delivery_schedule_text(farm(['MON'], time(0))), 'Delivers: Mon · order by 12 AM the day before')
        self.assertEqual(delivery_schedule_text(farm(['MON'], time(12))), 'Delivers: Mon · order by 12 PM the day before')

    def test_ranges(self):
        every = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN']
        self.assertEqual(delivery_schedule_text(farm(every)), 'Delivers: Every day')
        self.assertEqual(delivery_schedule_text(farm(every[:6])), 'Delivers: Mon to Sat')
        self.assertEqual(delivery_schedule_text(farm(every[:5])), 'Delivers: Mon to Fri')


class DeliveryDaysApiTests(TestCase):

    def setUp(self):
        self.farm = seller('days@farm.test')
        self.farmer = APIClient()
        self.farmer.force_authenticate(self.farm.user)

    def test_farmer_on_free_plan_sets_days_and_buyers_see_the_line(self):
        r = self.farmer.patch('/api/sellers/me/', {
            'delivery_days': ['fri', 'TUE', 'tue'], 'delivery_cutoff_time': '17:00',
            'delivery_cutoff_day_before': True, 'delivery_days_note': '  Pototan and Dingle  ',
        }, format='json')
        self.assertEqual(r.status_code, 200, r.data)
        self.assertEqual(r.data['delivery_days'], ['TUE', 'FRI'])
        line = 'Delivers: Tue, Fri · order by 5 PM the day before · Pototan and Dingle'
        self.assertEqual(r.data['delivery_schedule'], line)

        buyer = APIClient()
        buyer.force_authenticate(user('b@days.test'))
        self.assertEqual(buyer.get(f'/api/sellers/{self.farm.pk}/').data['delivery_schedule'], line)
        p = product(self.farm, commodity())
        self.assertEqual(buyer.get(f'/api/products/{p.pk}/').data['seller_delivery_schedule'], line)

    def test_bad_day_is_refused_and_clearing_hides_the_line(self):
        r = self.farmer.patch('/api/sellers/me/', {'delivery_days': ['Funday']}, format='json')
        self.assertEqual(r.status_code, 400)
        self.farmer.patch('/api/sellers/me/', {'delivery_days': ['MON']}, format='json')
        r = self.farmer.patch('/api/sellers/me/', {'delivery_days': []}, format='json')
        self.assertEqual((r.data['delivery_days'], r.data['delivery_schedule']), ([], ''))

    def test_existing_store_has_no_line(self):
        buyer = APIClient()
        self.assertEqual(buyer.get(f'/api/sellers/{self.farm.pk}/').data['delivery_schedule'], '')
