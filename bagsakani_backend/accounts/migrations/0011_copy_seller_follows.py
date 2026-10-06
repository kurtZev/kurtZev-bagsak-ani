"""
Moves shop follows (sellers.SellerFollow: account -> shop) onto the
account-to-account Follow rows. Following a shop is following the account that
owns it, so each row becomes follower -> shop owner, keeping when it happened.

sellers.0012 drops SellerFollow only after this has run. Reversing copies the
follows of shop owners back before that table is recreated.
"""
from django.db import migrations


def _keep_given_created_at(Follow):
    # The historical model is private to this migration, so turning off
    # auto_now_add here keeps each original follow date.
    Follow._meta.get_field('created_at').auto_now_add = False


def copy_forward(apps, schema_editor):
    SellerFollow = apps.get_model('sellers', 'SellerFollow')
    Follow = apps.get_model('accounts', 'Follow')
    _keep_given_created_at(Follow)

    rows = [
        Follow(follower_id=follower_id, following_id=owner_id, created_at=created_at)
        for follower_id, owner_id, created_at in SellerFollow.objects.values_list(
            'follower_id', 'seller__user_id', 'created_at'
        ).iterator()
        if follower_id != owner_id
    ]
    Follow.objects.bulk_create(rows, batch_size=500, ignore_conflicts=True)


def copy_backward(apps, schema_editor):
    SellerFollow = apps.get_model('sellers', 'SellerFollow')
    SellerProfile = apps.get_model('sellers', 'SellerProfile')
    Follow = apps.get_model('accounts', 'Follow')

    shop_by_owner = dict(SellerProfile.objects.values_list('user_id', 'id'))
    rows = [
        SellerFollow(follower_id=follower_id, seller_id=shop_by_owner[owner_id], created_at=created_at)
        for follower_id, owner_id, created_at in Follow.objects.values_list(
            'follower_id', 'following_id', 'created_at'
        ).iterator()
        if owner_id in shop_by_owner
    ]
    SellerFollow._meta.get_field('created_at').auto_now_add = False
    SellerFollow.objects.bulk_create(rows, batch_size=500, ignore_conflicts=True)


class Migration(migrations.Migration):

    dependencies = [
        ('accounts', '0010_follow'),
        ('sellers', '0011_account_deletion'),
    ]

    operations = [
        migrations.RunPython(copy_forward, copy_backward),
    ]
