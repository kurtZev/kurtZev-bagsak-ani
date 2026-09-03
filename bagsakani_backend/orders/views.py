from rest_framework import generics, status, permissions
from rest_framework.views import APIView
from rest_framework.response import Response
from django.shortcuts import get_object_or_404
from .models import Order, OrderItem
from .serializers import (
    OrderSerializer,
    OrderCreateSerializer,
    OrderStatusUpdateSerializer,
)


class OrderListCreateView(generics.ListCreateAPIView):
    """
    GET /api/orders/ - List logged-in buyer's orders (or filtered by status: ?status=TO_SHIP)
    POST /api/orders/ - Place a new order with items
    """
    permission_classes = [permissions.IsAuthenticated]

    def get_serializer_class(self):
        if self.request.method == 'POST':
            return OrderCreateSerializer
        return OrderSerializer

    def get_queryset(self):
        user = self.request.user
        queryset = Order.objects.filter(user=user).prefetch_related('items__seller', 'items__product').order_by('-created_at')

        status_param = self.request.query_params.get('status')
        if status_param:
            # Map friendly UI names
            status_map = {
                'to pay': Order.Status.TO_PAY,
                'to ship': Order.Status.TO_SHIP,
                'to receive': Order.Status.TO_RECEIVE,
                'completed': Order.Status.COMPLETED,
                'cancelled': Order.Status.CANCELLED,
            }
            normalized = status_map.get(status_param.lower(), status_param.upper())
            queryset = queryset.filter(status=normalized)

        return queryset

    def create(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data, context={'request': request})
        serializer.is_valid(raise_exception=True)
        order = serializer.save()
        return Response(
            {
                "message": "Order placed successfully!",
                "order": OrderSerializer(order, context={'request': request}).data
            },
            status=status.HTTP_201_CREATED
        )


class OrderDetailView(generics.RetrieveAPIView):
    """
    GET /api/orders/{id}/ - Retrieve a specific order
    """
    permission_classes = [permissions.IsAuthenticated]
    serializer_class = OrderSerializer
    lookup_field = 'id'

    def get_queryset(self):
        user = self.request.user
        if user.is_staff or user.is_superuser:
            return Order.objects.all()
        # Allow buyer or seller who has items in this order
        return Order.objects.filter(
            models_q_order_access(user)
        ).distinct()


def models_q_order_access(user):
    from django.db.models import Q
    if hasattr(user, 'seller_profile'):
        return Q(user=user) | Q(items__seller=user.seller_profile)
    return Q(user=user)


class OrderCancelView(APIView):
    """
    POST /api/orders/{id}/cancel/ - Cancel an order (if still in TO_PAY or TO_SHIP)
    """
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, id):
        order = get_object_or_404(Order, id=id, user=request.user)
        if order.status in [Order.Status.COMPLETED, Order.Status.CANCELLED]:
            return Response(
                {"error": f"Cannot cancel an order that is already {order.get_status_display()}."},
                status=status.HTTP_400_BAD_REQUEST
            )

        order.status = Order.Status.CANCELLED
        order.save(update_fields=['status', 'updated_at'])
        return Response(
            {
                "message": "Order cancelled successfully.",
                "order": OrderSerializer(order).data
            },
            status=status.HTTP_200_OK
        )


# ==========================================
# SELLER FULFILLMENT ENDPOINTS
# ==========================================

class SellerOrdersListView(generics.ListAPIView):
    """
    GET /api/orders/seller/ or /api/sellers/orders/
    Returns all orders containing items from the authenticated seller's shop.
    """
    serializer_class = OrderSerializer
    permission_classes = [permissions.IsAuthenticated]

    def get_queryset(self):
        user = self.request.user
        if not hasattr(user, 'seller_profile'):
            return Order.objects.none()

        seller = user.seller_profile
        queryset = Order.objects.filter(items__seller=seller).distinct().order_by('-created_at')

        status_param = self.request.query_params.get('status')
        if status_param:
            queryset = queryset.filter(status=status_param.upper())

        return queryset


class SellerOrderStatusUpdateView(APIView):
    """
    PATCH /api/orders/seller/{id}/status/ or /api/sellers/orders/{id}/status/
    Allows a seller to advance order status: TO_SHIP -> TO_RECEIVE -> COMPLETED.
    """
    permission_classes = [permissions.IsAuthenticated]

    def patch(self, request, id):
        user = request.user
        if not hasattr(user, 'seller_profile'):
            return Response({"error": "Only registered sellers can update order fulfillment."}, status=status.HTTP_403_FORBIDDEN)

        seller = user.seller_profile
        order = get_object_or_404(Order, id=id, items__seller=seller)

        serializer = OrderStatusUpdateSerializer(order, data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)
        updated_order = serializer.save()

        return Response(
            {
                "message": f"Order #{updated_order.order_number} status updated to {updated_order.get_status_display()}.",
                "order": OrderSerializer(updated_order).data
            },
            status=status.HTTP_200_OK
        )
