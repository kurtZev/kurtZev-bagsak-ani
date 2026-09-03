from rest_framework import permissions


class IsPaymentMethodOwner(permissions.BasePermission):
    """
    Custom permission to only allow buyers to view or edit their own payment methods.
    """
    def has_object_permission(self, request, view, obj):
        return obj.user == request.user
