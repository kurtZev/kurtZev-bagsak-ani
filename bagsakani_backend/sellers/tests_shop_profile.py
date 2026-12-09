"""
The redesigned shop profile: banner round trip, plan badge and follow counts.

Drives the real HTTP API the app uses: the seller writes through
PATCH /api/sellers/me/ and buyers read GET /api/sellers/{id}/. Paid plans are
granted through the real admin approval path (see subscriptions tests).
"""

from django.test import override_settings
from django.core.files.uploadedfile import SimpleUploadedFile

from products.tests_freshness import image_bytes
from accounts.models import Follow
from sellers.models import SellerProfile
from subscriptions.tests_enforcement import EnforcementTestCase


@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class ShopBannerRoundTripTests(EnforcementTestCase):

    def upload(self, user, name='banner.jpg'):
        banner = SimpleUploadedFile(name, image_bytes(), content_type='image/jpeg')
        return self.api(user).patch('/api/sellers/me/', {'banner_image': banner}, format='multipart')

    def public(self, user):
        profile = SellerProfile.objects.get(user=user)
        return self.api(self.buyer).get(f'/api/sellers/{profile.id}/').data

    def test_upload_replace_remove_reaches_buyers(self):
        pro = self.make_seller('banner-pro@shop.test', plan='pro')

        first = self.upload(pro, 'first.jpg')
        self.assertEqual(first.status_code, 200, first.data)
        self.assertTrue(first.data['banner_image'])
        # The buyer sees exactly the file the seller stored.
        stored = SellerProfile.objects.get(user=pro).banner_image.name
        self.assertIn(stored.split('/')[-1], self.public(pro)['banner_image'])

        second = self.upload(pro, 'second.jpg')
        self.assertEqual(second.status_code, 200, second.data)
        replaced = SellerProfile.objects.get(user=pro).banner_image.name
        self.assertNotEqual(replaced, stored)
        self.assertIn(replaced.split('/')[-1], self.public(pro)['banner_image'])

        removed = self.api(pro).patch('/api/sellers/me/', {'banner_image': None}, format='json')
        self.assertEqual(removed.status_code, 200, removed.data)
        self.assertIsNone(removed.data['banner_image'])
        self.assertFalse(SellerProfile.objects.get(user=pro).banner_image)
        self.assertIsNone(self.public(pro)['banner_image'])

    def test_free_seller_cannot_write_banner_and_has_none_publicly(self):
        trial = self.make_seller('banner-trial@shop.test')
        response = self.upload(trial)
        self.assert_denied(response, 'SUBSCRIPTION_REQUIRED')
        self.assertIsNone(self.public(trial)['banner_image'])

    def test_rejects_a_file_that_is_not_an_image(self):
        pro = self.make_seller('banner-bad@shop.test', plan='pro')
        fake = SimpleUploadedFile('banner.jpg', b'not an image', content_type='image/jpeg')
        response = self.api(pro).patch('/api/sellers/me/', {'banner_image': fake}, format='multipart')
        self.assertEqual(response.status_code, 400)
        self.assertIn('banner_image', response.data)

    def test_other_users_cannot_change_a_shop_banner(self):
        pro = self.make_seller('banner-owner@shop.test', plan='pro')
        self.upload(pro)
        before = SellerProfile.objects.get(user=pro).banner_image.name

        # /me/ is always the caller's own profile; a buyer has none to edit.
        response = self.api(self.buyer).patch('/api/sellers/me/', {'banner_image': None}, format='json')
        self.assertIn(response.status_code, (403, 404))
        self.assertEqual(SellerProfile.objects.get(user=pro).banner_image.name, before)


class ShopPlanBadgeTests(EnforcementTestCase):

    def plan_of(self, user):
        profile = SellerProfile.objects.get(user=user)
        return self.api(self.buyer).get(f'/api/sellers/{profile.id}/').data['paid_plan']

    def test_badge_follows_the_real_active_plan(self):
        trial = self.make_seller('plan-trial@shop.test')
        pro = self.make_seller('plan-pro@shop.test', plan='pro')
        premium = self.make_seller('plan-premium@shop.test', plan='premium')

        self.assertIsNone(self.plan_of(trial))
        self.assertEqual(self.plan_of(pro), 'pro')
        self.assertEqual(self.plan_of(premium), 'premium')
        # The owner's own payload carries the same value.
        self.assertEqual(self.api(premium).get('/api/sellers/me/').data['paid_plan'], 'premium')

        self.expire_paid(premium)
        self.assertIsNone(self.plan_of(premium))

    def test_paid_plan_cannot_be_written_by_the_seller(self):
        trial = self.make_seller('plan-forge@shop.test')
        self.api(trial).patch('/api/sellers/me/', {'paid_plan': 'premium'}, format='json')
        self.assertIsNone(self.plan_of(trial))


class ShopFollowCountTests(EnforcementTestCase):

    def test_followers_and_following_are_real_counts(self):
        shop_a = self.make_seller('follow-a@shop.test')
        shop_b = self.make_seller('follow-b@shop.test')
        shop_c = self.make_seller('follow-c@shop.test')
        profile_a = SellerProfile.objects.get(user=shop_a)

        # Shop A's owner follows two other shops; the buyer follows shop A.
        for target in (shop_b, shop_c):
            Follow.objects.create(follower=shop_a, following=target)
        Follow.objects.create(follower=self.buyer, following=profile_a.user)

        data = self.api(self.buyer).get(f'/api/sellers/{profile_a.id}/').data
        self.assertEqual(data['followers_count'], 1)
        self.assertEqual(data['following_count'], 2)
        self.assertTrue(data['is_following'])

        own = self.api(shop_a).get('/api/sellers/me/').data
        self.assertEqual(own['followers_count'], 1)
        self.assertEqual(own['following_count'], 2)

    def test_public_payload_never_lists_who_follows(self):
        shop = self.make_seller('follow-private@shop.test')
        profile = SellerProfile.objects.get(user=shop)
        Follow.objects.create(follower=self.buyer, following=profile.user)

        data = self.api(None).get(f'/api/sellers/{profile.id}/').data
        self.assertNotIn('followers', data)
        self.assertNotIn('following', data)
        self.assertEqual(data['following_count'], 0)
        self.assertFalse(data['is_following'])
