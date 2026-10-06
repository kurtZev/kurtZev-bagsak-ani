"""
Followers & following between accounts (/api/users/{id}/...), the shop
follow endpoint sharing the same rows, the new-follower notification, and the
migration that moved shop follows onto accounts.Follow.
"""
from unittest import mock

from django.db import IntegrityError, connection, transaction
from django.db.migrations.executor import MigrationExecutor
from django.test import TransactionTestCase
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.models import Follow, User
from notifications.models import Notification
from sellers.models import SellerProfile


def make_user(email, name, role=User.Role.BUYER, **extra):
    return User.objects.create_user(
        email=email, name=name, password='StrongPassword123!', role=role, is_verified=True, **extra,
    )


def make_shop(user, name, status_=SellerProfile.Status.APPROVED):
    return SellerProfile.objects.create(user=user, shop_name=name, address='Passi', status=status_)


class FollowAPITestBase(APITestCase):
    def setUp(self):
        self.juan = make_user('juan@example.com', 'Juan Dela Cruz')
        self.maria = make_user('maria@example.com', 'Maria Santos', role=User.Role.SELLER)
        self.maria_shop = make_shop(self.maria, 'Maria Farm')
        self.pedro = make_user('pedro@example.com', 'Pedro Reyes')

    def as_user(self, user):
        self.client.force_authenticate(user)

    def follow_url(self, user):
        return f'/api/users/{user.pk}/follow/'


class FollowActionTests(FollowAPITestBase):
    def test_follow_creates_one_row_and_returns_server_counts(self):
        self.as_user(self.juan)
        response = self.client.post(self.follow_url(self.maria))

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data, {
            'user_id': self.maria.pk, 'is_following': True,
            'followers_count': 1, 'following_count': 0,
        })
        self.assertEqual(Follow.objects.filter(follower=self.juan, following=self.maria).count(), 1)

    def test_following_twice_keeps_one_row_and_one_notification(self):
        self.as_user(self.juan)
        self.client.post(self.follow_url(self.maria))
        response = self.client.post(self.follow_url(self.maria))

        self.assertEqual(response.data['followers_count'], 1)
        self.assertEqual(Follow.objects.count(), 1)
        self.assertEqual(
            Notification.objects.filter(
                recipient=self.maria, notification_type=Notification.NotificationType.NEW_FOLLOWER,
            ).count(),
            1,
        )

    def test_unfollow_removes_the_row_and_lowers_the_count(self):
        Follow.objects.create(follower=self.juan, following=self.maria)
        Follow.objects.create(follower=self.pedro, following=self.maria)
        self.as_user(self.juan)

        response = self.client.delete(self.follow_url(self.maria))

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertFalse(response.data['is_following'])
        self.assertEqual(response.data['followers_count'], 1)

    def test_unfollowing_someone_not_followed_is_a_no_op(self):
        self.as_user(self.juan)
        response = self.client.delete(self.follow_url(self.maria))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['followers_count'], 0)

    def test_cannot_follow_yourself(self):
        self.as_user(self.juan)
        response = self.client.post(self.follow_url(self.juan))

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data['error_code'], 'CANNOT_FOLLOW_SELF')
        self.assertFalse(Follow.objects.exists())

    def test_database_rejects_self_follow_and_duplicates(self):
        with self.assertRaises(IntegrityError), transaction.atomic():
            Follow.objects.create(follower=self.juan, following=self.juan)
        Follow.objects.create(follower=self.juan, following=self.maria)
        with self.assertRaises(IntegrityError), transaction.atomic():
            Follow.objects.create(follower=self.juan, following=self.maria)

    def test_anonymous_cannot_follow(self):
        response = self.client.post(self.follow_url(self.maria))
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)

    def test_buyer_can_follow_a_buyer(self):
        self.as_user(self.juan)
        response = self.client.post(self.follow_url(self.pedro))
        self.assertTrue(response.data['is_following'])

    def test_missing_deleted_inactive_and_admin_accounts_are_404(self):
        gone = make_user('gone@example.com', 'Gone')
        gone.deleted_at = timezone.now()
        gone.save()
        off = make_user('off@example.com', 'Off', is_active=False)
        admin = User.objects.create_superuser(email='admin@example.com', name='Admin', password='x')
        self.as_user(self.juan)

        for target_id in (999999, gone.pk, off.pk, admin.pk):
            response = self.client.post(f'/api/users/{target_id}/follow/')
            self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND, target_id)

    def test_follow_of_a_since_deactivated_account_can_be_removed(self):
        Follow.objects.create(follower=self.juan, following=self.pedro)
        User.objects.filter(pk=self.pedro.pk).update(is_active=False)
        self.as_user(self.juan)

        response = self.client.delete(self.follow_url(self.pedro))

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertFalse(Follow.objects.exists())

    def test_follow_status(self):
        Follow.objects.create(follower=self.juan, following=self.maria)
        Follow.objects.create(follower=self.maria, following=self.pedro)

        anonymous = self.client.get(f'/api/users/{self.maria.pk}/follow-status/')
        self.assertEqual(anonymous.data, {
            'user_id': self.maria.pk, 'is_following': False,
            'followers_count': 1, 'following_count': 1,
        })

        self.as_user(self.juan)
        signed_in = self.client.get(f'/api/users/{self.maria.pk}/follow-status/')
        self.assertTrue(signed_in.data['is_following'])

    def test_counts_leave_out_deactivated_accounts(self):
        Follow.objects.create(follower=self.juan, following=self.maria)
        Follow.objects.create(follower=self.pedro, following=self.maria)
        User.objects.filter(pk=self.pedro.pk).update(is_active=False)

        response = self.client.get(f'/api/users/{self.maria.pk}/follow-status/')
        self.assertEqual(response.data['followers_count'], 1)


class FollowNotificationTests(FollowAPITestBase):
    def notifications(self, recipient):
        return Notification.objects.filter(
            recipient=recipient, notification_type=Notification.NotificationType.NEW_FOLLOWER,
        )

    def test_new_follow_notifies_with_the_followers_public_name(self):
        self.as_user(self.juan)
        self.client.post(self.follow_url(self.maria))

        note = self.notifications(self.maria).get()
        self.assertEqual(note.message, 'Juan Dela Cruz started following you.')
        self.assertEqual(note.data['follower_id'], self.juan.pk)
        self.assertNotIn('follower_seller_id', note.data)

    def test_a_shop_following_is_named_by_its_shop(self):
        self.as_user(self.maria)
        self.client.post(self.follow_url(self.juan))

        note = self.notifications(self.juan).get()
        self.assertEqual(note.message, 'Maria Farm started following you.')
        self.assertEqual(note.data['follower_seller_id'], self.maria_shop.pk)

    def test_unfollow_never_notifies(self):
        Follow.objects.create(follower=self.juan, following=self.maria)
        self.as_user(self.juan)
        self.client.delete(self.follow_url(self.maria))
        self.assertFalse(self.notifications(self.maria).exists())

    def test_quick_refollow_does_not_notify_again(self):
        self.as_user(self.juan)
        self.client.post(self.follow_url(self.maria))
        self.client.delete(self.follow_url(self.maria))
        self.client.post(self.follow_url(self.maria))
        self.assertEqual(self.notifications(self.maria).count(), 1)

    def test_a_later_refollow_is_a_new_follow_event(self):
        self.as_user(self.juan)
        self.client.post(self.follow_url(self.maria))
        self.client.delete(self.follow_url(self.maria))
        self.notifications(self.maria).update(created_at=timezone.now() - timezone.timedelta(hours=2))

        self.client.post(self.follow_url(self.maria))

        self.assertEqual(self.notifications(self.maria).count(), 2)

    def test_notification_failure_does_not_undo_the_follow(self):
        self.as_user(self.juan)
        with mock.patch(
            'notifications.services.NotificationService.send_notification', side_effect=RuntimeError('fcm down'),
        ), self.assertLogs('accounts.follows', level='ERROR'):
            response = self.client.post(self.follow_url(self.maria))

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertTrue(Follow.objects.filter(follower=self.juan, following=self.maria).exists())


class FollowListTests(FollowAPITestBase):
    def test_followers_list_rows_and_viewer_state(self):
        Follow.objects.create(follower=self.juan, following=self.pedro)
        Follow.objects.create(follower=self.maria, following=self.pedro)
        # The viewer (juan) follows maria, so her row says Following.
        Follow.objects.create(follower=self.juan, following=self.maria)
        self.as_user(self.juan)

        response = self.client.get(f'/api/users/{self.pedro.pk}/followers/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['count'], 2)
        rows = {row['id']: row for row in response.data['results']}
        self.assertEqual(rows[self.maria.pk]['name'], 'Maria Farm')
        self.assertEqual(rows[self.maria.pk]['seller_id'], self.maria_shop.pk)
        self.assertTrue(rows[self.maria.pk]['is_following'])
        self.assertTrue(rows[self.juan.pk]['is_self'])
        self.assertIsNone(rows[self.juan.pk]['seller_id'])
        # Newest follow first.
        self.assertEqual(response.data['results'][0]['id'], self.maria.pk)

    def test_rows_expose_nothing_private(self):
        Follow.objects.create(follower=self.juan, following=self.maria)
        self.as_user(self.pedro)

        response = self.client.get(f'/api/users/{self.maria.pk}/followers/')

        row = response.data['results'][0]
        self.assertEqual(
            set(row), {'id', 'name', 'profile_image', 'seller_id', 'is_verified_seller', 'is_following', 'is_self'},
        )
        self.assertNotIn('juan@example.com', str(response.data))

    def test_following_list(self):
        Follow.objects.create(follower=self.juan, following=self.maria)
        Follow.objects.create(follower=self.juan, following=self.pedro)
        self.as_user(self.juan)

        response = self.client.get(f'/api/users/{self.juan.pk}/following/')

        self.assertEqual({row['id'] for row in response.data['results']}, {self.maria.pk, self.pedro.pk})
        self.assertTrue(all(row['is_following'] for row in response.data['results']))

    def test_search_matches_name_and_shop_name(self):
        Follow.objects.create(follower=self.maria, following=self.juan)
        Follow.objects.create(follower=self.pedro, following=self.juan)
        self.as_user(self.juan)
        url = f'/api/users/{self.juan.pk}/followers/'

        self.assertEqual([r['id'] for r in self.client.get(url, {'search': 'farm'}).data['results']], [self.maria.pk])
        self.assertEqual([r['id'] for r in self.client.get(url, {'search': 'pedro'}).data['results']], [self.pedro.pk])
        self.assertEqual(self.client.get(url, {'search': 'nobody'}).data['count'], 0)

    def test_lists_are_paginated(self):
        for index in range(25):
            follower = make_user(f'f{index}@example.com', f'Follower {index}')
            Follow.objects.create(follower=follower, following=self.maria)
        self.as_user(self.juan)
        url = f'/api/users/{self.maria.pk}/followers/'

        first = self.client.get(url)
        second = self.client.get(url, {'page': 2})

        self.assertEqual(first.data['count'], 25)
        self.assertEqual(len(first.data['results']), 20)
        self.assertIsNotNone(first.data['next'])
        self.assertEqual(len(second.data['results']), 5)
        self.assertIsNone(second.data['next'])
        ids = [r['id'] for r in first.data['results'] + second.data['results']]
        self.assertEqual(len(ids), len(set(ids)))

    def test_list_query_count_does_not_grow_with_the_page(self):
        for index in range(15):
            follower = make_user(f'q{index}@example.com', f'Q {index}', role=User.Role.SELLER)
            make_shop(follower, f'Shop {index}')
            Follow.objects.create(follower=follower, following=self.maria)
        self.as_user(self.juan)

        # The account, the count and the page — never one query per row.
        with self.assertNumQueries(3):
            self.client.get(f'/api/users/{self.maria.pk}/followers/')

    def test_lists_leave_out_deactivated_accounts(self):
        Follow.objects.create(follower=self.juan, following=self.maria)
        Follow.objects.create(follower=self.pedro, following=self.maria)
        User.objects.filter(pk=self.pedro.pk).update(is_active=False)
        self.as_user(self.juan)

        response = self.client.get(f'/api/users/{self.maria.pk}/followers/')
        self.assertEqual([r['id'] for r in response.data['results']], [self.juan.pk])

    def test_lists_need_sign_in(self):
        response = self.client.get(f'/api/users/{self.maria.pk}/followers/')
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)


class ShopAndAccountFollowShareRowsTests(FollowAPITestBase):
    def test_shop_follow_is_an_account_follow(self):
        self.as_user(self.juan)
        response = self.client.post(f'/api/sellers/{self.maria_shop.pk}/follow/')

        self.assertEqual(response.data['user_id'], self.maria.pk)
        self.assertTrue(Follow.objects.filter(follower=self.juan, following=self.maria).exists())
        status_response = self.client.get(f'/api/users/{self.maria.pk}/follow-status/')
        self.assertTrue(status_response.data['is_following'])
        shop = self.client.get(f'/api/sellers/{self.maria_shop.pk}/')
        self.assertEqual(shop.data['followers_count'], 1)
        self.assertTrue(shop.data['is_following'])
        # One notification, whichever endpoint was used.
        self.assertEqual(Notification.objects.filter(recipient=self.maria).count(), 1)

    def test_account_unfollow_unfollows_the_shop(self):
        Follow.objects.create(follower=self.juan, following=self.maria)
        self.as_user(self.juan)
        self.client.delete(self.follow_url(self.maria))

        shop = self.client.get(f'/api/sellers/{self.maria_shop.pk}/')
        self.assertEqual(shop.data['followers_count'], 0)
        self.assertFalse(shop.data['is_following'])


class CopySellerFollowsMigrationTests(TransactionTestCase):
    """accounts.0011 moves every SellerFollow onto Follow, and back."""

    before = [('accounts', '0010_follow'), ('sellers', '0011_account_deletion')]
    after = [('accounts', '0011_copy_seller_follows'), ('sellers', '0012_delete_sellerfollow')]

    def migrate(self, targets):
        executor = MigrationExecutor(connection)
        executor.loader.build_graph()
        executor.migrate(targets)
        return executor.loader.project_state(targets).apps

    def tearDown(self):
        self.migrate(executor_leaf_nodes())

    def test_round_trip_keeps_every_follow_and_its_date(self):
        apps = self.migrate(self.before)
        HistUser = apps.get_model('accounts', 'User')
        Shop = apps.get_model('sellers', 'SellerProfile')
        SellerFollow = apps.get_model('sellers', 'SellerFollow')

        buyer = HistUser.objects.create(email='b@example.com', name='B')
        owner = HistUser.objects.create(email='o@example.com', name='O', role='SELLER')
        shop = Shop.objects.create(user=owner, shop_name='Shop', status='APPROVED')
        row = SellerFollow.objects.create(follower=buyer, seller=shop)
        followed_at = timezone.now() - timezone.timedelta(days=30)
        SellerFollow.objects.filter(pk=row.pk).update(created_at=followed_at)
        # A seller following their own shop cannot become a self-follow.
        SellerFollow.objects.create(follower=owner, seller=shop)

        apps = self.migrate(self.after)
        HistFollow = apps.get_model('accounts', 'Follow')
        self.assertEqual(
            list(HistFollow.objects.values_list('follower_id', 'following_id', 'created_at')),
            [(buyer.pk, owner.pk, followed_at)],
        )

        apps = self.migrate(self.before)
        SellerFollow = apps.get_model('sellers', 'SellerFollow')
        self.assertEqual(
            list(SellerFollow.objects.values_list('follower_id', 'seller_id', 'created_at')),
            [(buyer.pk, shop.pk, followed_at)],
        )


def executor_leaf_nodes():
    executor = MigrationExecutor(connection)
    return executor.loader.graph.leaf_nodes()
