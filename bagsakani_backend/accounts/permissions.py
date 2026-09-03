from rest_framework.permissions import BasePermission
from .models import User


class IsBuyer(BasePermission):
    """
    Allows access to authenticated users with buyer capabilities (all authenticated users).
    """
    message = "Access restricted to authenticated buyers."

    def has_permission(self, request, view):
        return bool(
            request.user and
            request.user.is_authenticated and
            getattr(request.user, 'is_buyer', True)
        )


class IsSeller(BasePermission):
    """
    Allows access only to authenticated users with active seller capabilities or administrators.
    """
    message = "Access restricted to sellers only. You must have an active seller profile."

    def has_permission(self, request, view):
        if not request.user or not request.user.is_authenticated:
            return False
        if request.user.role == User.Role.ADMIN or request.user.is_staff or request.user.is_superuser:
            return True
        if request.user.role == User.Role.SELLER:
            return True
        if getattr(request.user, 'is_seller', False):
            return True
        if hasattr(request.user, 'seller_profile') and request.user.seller_profile.is_approved:
            return True
        return False


class IsAdminRole(BasePermission):
    """
    Allows access only to authenticated users with the ADMIN role or staff privileges.
    """
    message = "Access restricted to administrators only."

    def has_permission(self, request, view):
        return bool(
            request.user and
            request.user.is_authenticated and
            (request.user.role == User.Role.ADMIN or request.user.is_staff or request.user.is_superuser)
        )


class IsBuyerOrSeller(BasePermission):
    """
    Allows access to authenticated buyers or sellers.
    """
    message = "Access restricted to authenticated buyers and sellers."

    def has_permission(self, request, view):
        return bool(
            request.user and
            request.user.is_authenticated
        )


class IsSelfOrAdmin(BasePermission):
    """
    Object-level permission allowing users to access/edit only their own data unless admin.
    """
    def has_object_permission(self, request, view, obj):
        if not request.user or not request.user.is_authenticated:
            return False
        if request.user.role == User.Role.ADMIN or request.user.is_staff or request.user.is_superuser:
            return True
        return obj == request.user
