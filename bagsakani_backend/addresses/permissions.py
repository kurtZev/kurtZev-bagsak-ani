from rest_framework.permissions import BasePermission
from accounts.models import User


class IsAddressOwner(BasePermission):
    """
    Object-level permission allowing users to access only their own addresses.
    Admin users can access all addresses.
    """
    def has_object_permission(self, request, view, obj):
        if not request.user or not request.user.is_authenticated:
            return False

        if request.user.role == User.Role.ADMIN or request.user.is_staff or request.user.is_superuser:
            return True

        return obj.user == request.user
