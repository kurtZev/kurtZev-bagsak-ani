from rest_framework.permissions import BasePermission
from accounts.models import User


class IsBuyerUser(BasePermission):
    """
    Ensures that authenticated users with buyer capabilities (all authenticated users) can access cart operations.
    """
    message = "Access restricted to authenticated buyers."

    def has_permission(self, request, view):
        return bool(request.user and request.user.is_authenticated)


class IsCartOwner(BasePermission):
    """
    Object-level permission ensuring users can only access their own cart or cart items.
    """
    def has_object_permission(self, request, view, obj):
        if not request.user or not request.user.is_authenticated:
            return False

        if request.user.role == User.Role.ADMIN or request.user.is_staff or request.user.is_superuser:
            return True

        # If obj is Cart
        if hasattr(obj, 'user'):
            return obj.user == request.user

        # If obj is CartItem
        if hasattr(obj, 'cart'):
            return obj.cart.user == request.user

        return False
