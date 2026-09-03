from rest_framework import generics, status
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response

from .models import Address
from .serializers import AddressSerializer
from .permissions import IsAddressOwner


class AddressListCreateView(generics.ListCreateAPIView):
    """
    GET /api/addresses/ - List all addresses of the authenticated user.
    POST /api/addresses/ - Create a new address for the authenticated user.
    """
    serializer_class = AddressSerializer
    permission_classes = [IsAuthenticated]

    def get_queryset(self):
        user = self.request.user
        if user.is_authenticated and (user.is_staff or user.is_superuser or getattr(user, 'is_admin_user', False)):
            return Address.objects.select_related('user').all()
        return Address.objects.filter(user=user).select_related('user')

    def perform_create(self, serializer):
        serializer.save(user=self.request.user)


class AddressDetailView(generics.RetrieveUpdateDestroyAPIView):
    """
    GET /api/addresses/{id}/ - Retrieve a specific address.
    PUT /api/addresses/{id}/ - Update all fields of an address.
    PATCH /api/addresses/{id}/ - Partial update of an address.
    DELETE /api/addresses/{id}/ - Delete an address.
    """
    serializer_class = AddressSerializer
    permission_classes = [IsAuthenticated, IsAddressOwner]
    lookup_field = 'id'

    def get_queryset(self):
        user = self.request.user
        if user.is_authenticated and (user.is_staff or user.is_superuser or getattr(user, 'is_admin_user', False)):
            return Address.objects.select_related('user').all()
        return Address.objects.filter(user=user).select_related('user')

    def perform_destroy(self, instance):
        user = instance.user
        was_default = instance.is_default
        instance.delete()

        # If the deleted address was default, promote the newest remaining address to default
        if was_default:
            latest_remaining = Address.objects.filter(user=user).order_by('-created_at').first()
            if latest_remaining:
                latest_remaining.is_default = True
                latest_remaining.save(update_fields=['is_default', 'updated_at'])
