from rest_framework.permissions import BasePermission, SAFE_METHODS
from accounts.models import User
from sellers.models import SellerProfile


class IsAdminOrReadOnly(BasePermission):
    """
    Custom permission: Read-only for everyone, full write permissions for Admin.
    """
    def has_permission(self, request, view):
        if request.method in SAFE_METHODS:
            return True
        return bool(
            request.user and
            request.user.is_authenticated and
            (request.user.role == User.Role.ADMIN or request.user.is_staff or request.user.is_superuser)
        )


class IsAdminOrApprovedSellerCreateOrReadOnly(BasePermission):
    """
    Custom permission for Categories:
    - Safe methods (GET) are public.
    - POST (create) is allowed for Admin OR an authenticated, APPROVED seller
      (so sellers can add their own category while creating a product).
    - Update/Delete of an existing category remain Admin-only (enforced by
      IsAdminOrReadOnly on the detail view).
    """
    def has_permission(self, request, view):
        if request.method in SAFE_METHODS:
            return True

        if not request.user or not request.user.is_authenticated:
            return False

        if request.user.role == User.Role.ADMIN or request.user.is_staff or request.user.is_superuser:
            return True

        return SellerProfile.objects.filter(
            user=request.user,
            status=SellerProfile.Status.APPROVED
        ).exists()


class IsProductSellerOrAdminOrReadOnly(BasePermission):
    """
    Custom permission for Products:
    - Safe methods (GET) are public.
    - POST (create) requires an authenticated approved SELLER or ADMIN.
    - PUT, PATCH, DELETE (edit/delete) requires the product owner (SELLER) or ADMIN.
    - A seller must NEVER be able to modify another seller's product.
    """
    def has_permission(self, request, view):
        if request.method in SAFE_METHODS:
            return True

        if not request.user or not request.user.is_authenticated:
            return False

        if request.user.role == User.Role.ADMIN or request.user.is_staff or request.user.is_superuser:
            return True

        # Any authenticated user with an APPROVED SellerProfile can create products
        return SellerProfile.objects.filter(
            user=request.user,
            status=SellerProfile.Status.APPROVED
        ).exists()

    def has_object_permission(self, request, view, obj):
        if request.method in SAFE_METHODS:
            return True

        if not request.user or not request.user.is_authenticated:
            return False

        # Admin has full access
        if request.user.role == User.Role.ADMIN or request.user.is_staff or request.user.is_superuser:
            return True

        # Seller can only modify their own product
        return obj.seller.user == request.user
