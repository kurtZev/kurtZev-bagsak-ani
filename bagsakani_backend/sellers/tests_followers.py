"""
Follower count and shop bio behaviour on the seller shop endpoints.

Everything asserted here is what the Seller Shop screen renders: the exact
count for one specific shop, the viewer's own follow state, and a bio that is
only ever the text the seller actually saved.
"""
from django.contrib.auth import get_user_model
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.models import User
from accounts.models import Follow
from .models import MAX_SHOP_DESCRIPTION_LENGTH, SellerProfile

UserModel = get_user_model()


class SellerFollowerAPITests(APITestCase):
    def setUp(self):
        self.seller_user = UserModel.objects.create_user(
            is_verified=True,
            email="shop_owner@example.com",
            name="Shop Owner",
            password="StrongPassword123!",
            role=User.Role.SELLER,
        )
        self.seller = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name="renren",
            address="Banate",
            description="",
            status=SellerProfile.Status.APPROVED,
        )

        self.other_seller_user = UserModel.objects.create_user(
            is_verified=True,
            email="other_owner@example.com",
            name="Other Owner",
            password="StrongPassword123!",
            role=User.Role.SELLER,
        )
        self.other_seller = SellerProfile.objects.create(
            user=self.other_seller_user,
            shop_name="Banate Fresh",
            address="Banate",
            description="Sari-sari store sa Banate.",
            status=SellerProfile.Status.APPROVED,
        )

        self.buyer = UserModel.objects.create_user(
            is_verified=True,
            email="follower_buyer@example.com",
            name="Follower Buyer",
            password="StrongPassword123!",
            role=User.Role.BUYER,
        )

        self.detail_url = f'/api/sellers/{self.seller.id}/'
        self.follow_url = f'/api/sellers/{self.seller.id}/follow/'

    def _authenticate(self, email):
        response = self.client.post('/api/auth/login/', {
            "email": email,
            "password": "StrongPassword123!",
        }, format='json')
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {response.data["access"]}')

    # ----- follower count -------------------------------------------------

    def test_shop_with_no_followers_reports_zero(self):
        response = self.client.get(self.detail_url)

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['followers_count'], 0)
        self.assertFalse(response.data['is_following'])

    def test_follower_count_matches_the_database(self):
        for index in range(3):
            follower = UserModel.objects.create_user(
            is_verified=True,
                email=f"follower{index}@example.com",
                name=f"Follower {index}",
                password="StrongPassword123!",
            )
            Follow.objects.create(follower=follower, following=self.seller.user)

        response = self.client.get(self.detail_url)

        self.assertEqual(response.data['followers_count'], 3)
        self.assertEqual(
            response.data['followers_count'],
            Follow.objects.filter(following=self.seller.user).count(),
        )

    def test_each_shop_reports_its_own_count(self):
        Follow.objects.create(follower=self.buyer, following=self.seller.user)

        mine = self.client.get(self.detail_url)
        theirs = self.client.get(f'/api/sellers/{self.other_seller.id}/')

        self.assertEqual(mine.data['followers_count'], 1)
        self.assertEqual(theirs.data['followers_count'], 0)

    def test_seller_list_reports_per_shop_counts(self):
        Follow.objects.create(follower=self.buyer, following=self.other_seller.user)

        response = self.client.get('/api/sellers/')

        counts = {row['id']: row['followers_count'] for row in response.data}
        self.assertEqual(counts[self.seller.id], 0)
        self.assertEqual(counts[self.other_seller.id], 1)

    def test_follower_list_is_not_exposed(self):
        Follow.objects.create(follower=self.buyer, following=self.seller.user)

        response = self.client.get(self.detail_url)

        payload = str(response.data)
        self.assertNotIn('followers', response.data.keys())
        self.assertNotIn(self.buyer.email, payload)

    # ----- follow / unfollow ---------------------------------------------

    def test_buyer_can_follow_and_the_count_persists(self):
        self._authenticate(self.buyer.email)

        response = self.client.post(self.follow_url)

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['followers_count'], 1)
        self.assertTrue(response.data['is_following'])

        reopened = self.client.get(self.detail_url)
        self.assertEqual(reopened.data['followers_count'], 1)
        self.assertTrue(reopened.data['is_following'])

    def test_following_twice_does_not_inflate_the_count(self):
        self._authenticate(self.buyer.email)

        self.client.post(self.follow_url)
        response = self.client.post(self.follow_url)

        self.assertEqual(response.data['followers_count'], 1)
        self.assertEqual(Follow.objects.filter(following=self.seller.user).count(), 1)

    def test_unfollow_decreases_the_count_by_one(self):
        self._authenticate(self.buyer.email)
        self.client.post(self.follow_url)

        response = self.client.delete(self.follow_url)

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['followers_count'], 0)
        self.assertFalse(response.data['is_following'])

    def test_unfollowing_a_shop_never_followed_is_a_no_op(self):
        self._authenticate(self.buyer.email)

        response = self.client.delete(self.follow_url)

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['followers_count'], 0)

    def test_seller_cannot_follow_their_own_shop(self):
        self._authenticate(self.seller_user.email)

        response = self.client.post(self.follow_url)

        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(Follow.objects.filter(following=self.seller.user).count(), 0)

    def test_anonymous_viewer_cannot_follow(self):
        response = self.client.post(self.follow_url)

        self.assertIn(
            response.status_code,
            (status.HTTP_401_UNAUTHORIZED, status.HTTP_403_FORBIDDEN),
        )

    def test_is_following_is_per_viewer(self):
        Follow.objects.create(follower=self.buyer, following=self.seller.user)

        self._authenticate(self.buyer.email)
        follower_view = self.client.get(self.detail_url)

        self._authenticate(self.other_seller_user.email)
        stranger_view = self.client.get(self.detail_url)

        self.assertTrue(follower_view.data['is_following'])
        self.assertFalse(stranger_view.data['is_following'])
        self.assertEqual(stranger_view.data['followers_count'], 1)

    def test_pending_shop_cannot_be_followed(self):
        pending_user = UserModel.objects.create_user(
            is_verified=True,
            email="pending_shop@example.com",
            name="Pending Shop",
            password="StrongPassword123!",
        )
        pending = SellerProfile.objects.create(
            user=pending_user,
            shop_name="Not Approved Yet",
            status=SellerProfile.Status.PENDING,
        )
        self._authenticate(self.buyer.email)

        response = self.client.post(f'/api/sellers/{pending.id}/follow/')

        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)


class ShopBioAPITests(APITestCase):
    def setUp(self):
        self.seller_user = UserModel.objects.create_user(
            is_verified=True,
            email="bio_owner@example.com",
            name="Bio Owner",
            password="StrongPassword123!",
            role=User.Role.SELLER,
        )
        self.seller = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name="renren",
            address="Banate",
            description="",
            status=SellerProfile.Status.APPROVED,
        )
        self.me_url = '/api/sellers/me/'

    def _authenticate(self):
        response = self.client.post('/api/auth/login/', {
            "email": self.seller_user.email,
            "password": "StrongPassword123!",
        }, format='json')
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {response.data["access"]}')

    def test_shop_without_a_bio_returns_an_empty_string(self):
        response = self.client.get(f'/api/sellers/{self.seller.id}/')

        self.assertEqual(response.data['description'], '')

    def test_bio_is_returned_exactly_as_written(self):
        self.seller.description = "Sari-sari store sa Banate."
        self.seller.save(update_fields=['description'])

        response = self.client.get(f'/api/sellers/{self.seller.id}/')

        self.assertEqual(response.data['description'], "Sari-sari store sa Banate.")

    def test_saving_trims_only_surrounding_whitespace(self):
        self._authenticate()

        response = self.client.patch(
            self.me_url,
            {"description": "  Sari-sari store sa Banate.  "},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.seller.refresh_from_db()
        self.assertEqual(self.seller.description, "Sari-sari store sa Banate.")

    def test_whitespace_only_bio_is_stored_empty(self):
        self.seller.description = "Old bio"
        self.seller.save(update_fields=['description'])
        self._authenticate()

        self.client.patch(self.me_url, {"description": "   "}, format='json')

        self.seller.refresh_from_db()
        self.assertEqual(self.seller.description, '')

    def test_seller_can_clear_the_bio(self):
        self.seller.description = "Old bio"
        self.seller.save(update_fields=['description'])
        self._authenticate()

        response = self.client.patch(self.me_url, {"description": ""}, format='json')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.seller.refresh_from_db()
        self.assertEqual(self.seller.description, '')

    def test_bio_longer_than_the_limit_is_rejected(self):
        self._authenticate()

        response = self.client.patch(
            self.me_url,
            {"description": "x" * (MAX_SHOP_DESCRIPTION_LENGTH + 1)},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('description', response.data)
