"""
Pro-subscription permissions.

Frontend gating is a convenience; these classes are what actually stops a free
account from reaching a Pro-only endpoint by calling the API directly.
"""

from rest_framework.permissions import BasePermission

from .services import (
    PREMIUM_REQUIRED_MESSAGE,
    PRO_REQUIRED_MESSAGE,
    user_has_active_premium_subscription,
    user_has_active_pro_subscription,
)


class IsActivePremiumSubscriber(BasePermission):
    """Allows only authenticated users holding an approved, active Premium plan."""
    message = PREMIUM_REQUIRED_MESSAGE

    def has_permission(self, request, view):
        return user_has_active_premium_subscription(getattr(request, 'user', None))


class IsActiveProSubscriber(BasePermission):
    """
    Allows only authenticated users holding an active Pro (or Premium) plan.

    Used by the Nearby Stores map and by every store-location write path.
    """
    message = PRO_REQUIRED_MESSAGE

    def has_permission(self, request, view):
        return user_has_active_pro_subscription(getattr(request, 'user', None))


class IsActiveProSubscriberOrReadOnly(BasePermission):
    """
    Reading stays open; writing requires an active Pro plan.

    This is what keeps a lapsed seller's store *visible on their own shop page*
    and readable by the app, while blocking them from editing its location
    until they renew — existing data is never lost, only frozen.
    """
    message = PRO_REQUIRED_MESSAGE

    def has_permission(self, request, view):
        if request.method in ('GET', 'HEAD', 'OPTIONS'):
            return True
        return user_has_active_pro_subscription(getattr(request, 'user', None))
