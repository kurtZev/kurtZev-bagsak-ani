from rest_framework import generics, permissions
from .models import PaymentMethod
from .serializers import PaymentMethodSerializer
from .permissions import IsPaymentMethodOwner


class PaymentMethodListCreateView(generics.ListCreateAPIView):
    """
    GET /api/payment-methods/
    Returns a list of all payment methods belonging to the authenticated user.
    
    POST /api/payment-methods/
    Creates a new payment method for the authenticated user.
    """
    serializer_class = PaymentMethodSerializer
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'payment_method'

    def get_queryset(self):
        return PaymentMethod.objects.filter(user=self.request.user)

    def perform_create(self, serializer):
        serializer.save()


class PaymentMethodDetailView(generics.RetrieveUpdateDestroyAPIView):
    """
    GET /api/payment-methods/{id}/
    Retrieves details of a specific payment method owned by the authenticated user.
    
    PATCH /api/payment-methods/{id}/
    Partially updates a payment method (e.g. set as default, update display name).
    
    PUT /api/payment-methods/{id}/
    Fully updates a payment method.
    
    DELETE /api/payment-methods/{id}/
    Removes a payment method. If default, automatically promotes the next available method.
    """
    serializer_class = PaymentMethodSerializer
    permission_classes = [permissions.IsAuthenticated, IsPaymentMethodOwner]
    throttle_scope = 'payment_method'
    http_method_names = ['get', 'put', 'patch', 'delete', 'head', 'options']

    def get_queryset(self):
        return PaymentMethod.objects.filter(user=self.request.user)
