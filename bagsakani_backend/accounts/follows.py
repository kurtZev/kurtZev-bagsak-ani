"""
Following between BagsakAni accounts.

Every follow action and every follower / following figure in the app goes
through here, so the shop endpoints (``/api/sellers/{id}/follow/``) and the
account endpoints (``/api/users/{id}/follow/``) can never disagree: both read
and write the same ``Follow`` rows.

Counts only include accounts that are still active on the other side, which is
also what the follower / following lists show, so a count always matches the
list it opens.
"""
import logging
from datetime import timedelta

from django.db import IntegrityError, transaction
from django.db.models import BooleanField, Exists, OuterRef, Q, Subquery, Value
from django.utils import timezone

from .models import Follow, User

logger = logging.getLogger(__name__)

# A follow -> unfollow -> follow loop inside this window does not notify the
# same person again; a later re-follow is a new follow event and does.
FOLLOW_NOTIFICATION_COOLDOWN = timedelta(hours=1)


class FollowError(Exception):
    """A follow the rules forbid. ``code`` is sent to the app as error_code."""

    def __init__(self, message, code):
        super().__init__(message)
        self.message = message
        self.code = code


def public_accounts():
    """
    Accounts that can be followed and appear in follower lists: active,
    not deleted, and not staff / admin accounts (those are not marketplace
    profiles).
    """
    return User.objects.filter(
        is_active=True,
        deleted_at__isnull=True,
        is_staff=False,
        is_superuser=False,
    ).exclude(role=User.Role.ADMIN)


def _user_id(user_or_id):
    return getattr(user_or_id, 'pk', user_or_id)


def _is_signed_in(user):
    return bool(user) and getattr(user, 'is_authenticated', False)


def followers_count(user) -> int:
    """Active accounts following this one."""
    return Follow.objects.filter(
        following_id=_user_id(user),
        follower__is_active=True,
        follower__deleted_at__isnull=True,
    ).count()


def following_count(user) -> int:
    """Active accounts this one follows."""
    return Follow.objects.filter(
        follower_id=_user_id(user),
        following__is_active=True,
        following__deleted_at__isnull=True,
    ).count()


def followers_counts(user_ids) -> dict:
    """``{user_id: followers_count(user_id)}`` for many accounts in one query.
    Accounts nobody follows are absent from the result."""
    from django.db.models import Count

    rows = (
        Follow.objects.filter(
            following_id__in=list(user_ids),
            follower__is_active=True,
            follower__deleted_at__isnull=True,
        )
        .values('following_id')
        .annotate(n=Count('id'))
    )
    return {row['following_id']: row['n'] for row in rows}


def following_counts(user_ids) -> dict:
    """``{user_id: following_count(user_id)}`` for many accounts in one query.
    Accounts that follow nobody are absent from the result."""
    from django.db.models import Count

    rows = (
        Follow.objects.filter(
            follower_id__in=list(user_ids),
            following__is_active=True,
            following__deleted_at__isnull=True,
        )
        .values('follower_id')
        .annotate(n=Count('id'))
    )
    return {row['follower_id']: row['n'] for row in rows}


def is_following(viewer, target) -> bool:
    if not _is_signed_in(viewer):
        return False
    return Follow.objects.filter(follower=viewer, following_id=_user_id(target)).exists()


def follow_state(viewer, target) -> dict:
    """The figures every account follow endpoint answers with."""
    return {
        'user_id': target.pk,
        'is_following': is_following(viewer, target),
        'followers_count': followers_count(target),
        'following_count': following_count(target),
    }


def follow(follower, target):
    """
    ``follower`` follows ``target``. Idempotent: a second call changes
    nothing and notifies nobody. Returns ``(follow_row, created)``.
    """
    if follower.pk == target.pk:
        raise FollowError('You cannot follow yourself.', 'CANNOT_FOLLOW_SELF')

    try:
        with transaction.atomic():
            row, created = Follow.objects.get_or_create(follower=follower, following=target)
    except IntegrityError:
        # Two taps raced; the unique constraint kept it to one row.
        return Follow.objects.get(follower=follower, following=target), False

    if created:
        _notify_new_follower(row)
    return row, created


def unfollow(follower, target) -> bool:
    """Removes the follow if there is one. Never notifies anyone."""
    deleted, _ = Follow.objects.filter(follower=follower, following=target).delete()
    return deleted > 0


def approved_shop(user):
    """The account's shop when it is approved (public), else None."""
    # RelatedObjectDoesNotExist is an AttributeError, so getattr's default
    # covers an account without a shop.
    profile = getattr(user, 'seller_profile', None)
    return profile if profile is not None and profile.is_approved else None


def display_name(user) -> str:
    """The name other people know this account by: the shop name for an
    approved seller, otherwise the account name."""
    shop = approved_shop(user)
    if shop is not None and shop.shop_name:
        return shop.shop_name
    return user.name or 'BagsakAni user'


def _notify_new_follower(row):
    """In-app + push notification for a new follow, through the existing
    NotificationService. A failure here never undoes the follow."""
    from notifications.models import Notification
    from notifications.services import NotificationService

    follower, target = row.follower, row.following
    try:
        notified_recently = Notification.objects.filter(
            recipient=target,
            notification_type=Notification.NotificationType.NEW_FOLLOWER,
            data__follower_id=follower.pk,
            created_at__gte=timezone.now() - FOLLOW_NOTIFICATION_COOLDOWN,
        ).exists()
        if notified_recently:
            return

        data = {
            'screen': 'followers',
            'follower_id': follower.pk,
            'user_id': target.pk,
        }
        shop = approved_shop(follower)
        if shop is not None:
            data['follower_seller_id'] = shop.pk

        NotificationService.send_notification(
            recipient=target,
            title='New follower',
            message=f'{display_name(follower)} started following you.',
            notification_type=Notification.NotificationType.NEW_FOLLOWER,
            data=data,
            event_id=f'follow_{row.pk}',
        )
    except Exception:
        logger.exception('Could not send the new-follower notification for follow %s', row.pk)


def annotate_viewer_follows(queryset, viewer):
    """Adds ``viewer_follows`` (does the viewer follow this account?) to a
    User queryset as one EXISTS subquery, so a list never asks per row."""
    if not _is_signed_in(viewer):
        return queryset.annotate(viewer_follows=Value(False, output_field=BooleanField()))
    return queryset.annotate(
        viewer_follows=Exists(Follow.objects.filter(follower=viewer, following=OuterRef('pk')))
    )


def followers_of(user):
    """Accounts following ``user``, newest follow first."""
    return _accounts_on(Follow.objects.filter(following=user), 'follower')


def followed_by(user):
    """Accounts ``user`` follows, newest follow first."""
    return _accounts_on(Follow.objects.filter(follower=user), 'following')


def _accounts_on(links, side):
    """
    The accounts on ``side`` of ``links``, ordered by when the follow
    happened. Subqueries rather than joins, so a search filter added later can
    never duplicate a row.
    """
    return (
        public_accounts()
        .filter(pk__in=links.values(f'{side}_id'))
        .annotate(followed_at=Subquery(
            links.filter(**{side: OuterRef('pk')}).values('created_at')[:1]
        ))
        .select_related('seller_profile')
        .order_by('-followed_at', '-pk')
    )


def search_accounts(queryset, term):
    """Narrows a follower / following list by name or public shop name."""
    from sellers.models import SellerProfile

    term = (term or '').strip()
    if not term:
        return queryset
    return queryset.filter(
        Q(name__icontains=term)
        | Q(
            seller_profile__shop_name__icontains=term,
            seller_profile__status=SellerProfile.Status.APPROVED,
        )
    )
