from rest_framework import generics, status, permissions
from rest_framework.views import APIView
from rest_framework.response import Response
from django.db import transaction
from django.shortcuts import get_object_or_404
from .models import Order, OrderItem
from .serializers import (
    OrderSerializer,
    OrderCreateSerializer,
    OrderStatusUpdateSerializer,
    OrderDeliveryLocationSerializer,
    OrderMeetupSerializer,
)


class OrderListCreateView(generics.ListCreateAPIView):
    """
    GET /api/orders/ - List logged-in buyer's orders (or filtered by status: ?status=TO_SHIP)
    POST /api/orders/ - Place a new order with items
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'order_create'

    def get_serializer_class(self):
        if self.request.method == 'POST':
            return OrderCreateSerializer
        return OrderSerializer

    def get_queryset(self):
        user = self.request.user
        queryset = Order.objects.filter(user=user).prefetch_related(
            'items__seller', 'items__product', 'reviews__seller'
        ).order_by('-created_at')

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

        # Remove exactly the purchased lines from this buyer's cart; anything
        # they did not check out stays untouched.
        try:
            self._clear_purchased_cart_items(request.user, order)
        except Exception as e:
            import logging
            logging.getLogger(__name__).warning(f"Could not clear purchased cart items: {e}")

        # Trigger push notifications to sellers
        try:
            from notifications.services import NotificationService
            NotificationService.notify_order_placed(order)
        except Exception as e:
            import logging
            logging.getLogger(__name__).error(f"Error triggering new order notification: {e}")

        return Response(
            {
                "message": "Order placed successfully!",
                "order": OrderSerializer(order, context={'request': request}).data
            },
            status=status.HTTP_201_CREATED
        )

    @staticmethod
    def _clear_purchased_cart_items(user, order):
        from cart.models import CartItem

        for item in order.items.all():
            if item.product_id is None:
                continue
            CartItem.objects.filter(
                cart__user=user,
                product_id=item.product_id,
                variant_id=item.variant_id,
            ).delete()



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


class OrderDeliveryLocationView(APIView):
    """
    GET   /api/orders/{id}/delivery-location/
    PATCH /api/orders/{id}/delivery-location/

    The exact drop-off point belongs to the buyer. It is readable only by the
    buyer, by the sellers who have items to fulfil in that order, and by staff
    — never by anyone else, and never from a public product page.

    Only the buyer may change it, and only while the order can still be
    re-routed (not completed or cancelled). Sellers are read-only here, which
    matches the existing order workflow where they may only advance status.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'order_modify'

    def _get_order_for_read(self, request, id):
        user = request.user
        if user.is_staff or user.is_superuser:
            return get_object_or_404(Order, id=id)
        return get_object_or_404(
            Order.objects.filter(models_q_order_access(user)).distinct(), id=id
        )

    def get(self, request, id):
        order = self._get_order_for_read(request, id)
        return Response(
            OrderDeliveryLocationSerializer(order, context={'request': request}).data,
            status=status.HTTP_200_OK,
        )

    def patch(self, request, id):
        # Buyers only: a seller who can read this order still may not move the
        # buyer's pin.
        order = get_object_or_404(Order, id=id, user=request.user)

        if order.status in [Order.Status.COMPLETED, Order.Status.CANCELLED]:
            return Response(
                {
                    "detail": (
                        f"The delivery location of an order that is already "
                        f"{order.get_status_display().lower()} can no longer be changed."
                    )
                },
                status=status.HTTP_400_BAD_REQUEST,
            )

        serializer = OrderDeliveryLocationSerializer(
            order,
            data=request.data,
            partial=True,
            context={'request': request},
        )
        serializer.is_valid(raise_exception=True)
        serializer.save()

        return Response(
            {
                "message": "Delivery location updated.",
                "delivery_location": serializer.data,
            },
            status=status.HTTP_200_OK,
        )


class OrderCancelView(APIView):
    """
    POST /api/orders/{id}/cancel/ - Cancel an order that has not shipped yet
    (PREORDER, TO_PAY or TO_SHIP).
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'order_modify'

    CANCELLABLE = (Order.Status.PREORDER, Order.Status.TO_PAY, Order.Status.TO_SHIP)

    def post(self, request, id):
        # Re-read under a row lock: if the seller ships while the buyer is
        # confirming, the buyer gets a message instead of a cancelled order.
        with transaction.atomic():
            order = get_object_or_404(
                Order.objects.select_for_update(), id=id, user=request.user
            )
            if order.status not in self.CANCELLABLE:
                return Response(
                    {
                        "error": (
                            f"This order can no longer be cancelled because it is "
                            f"already {order.get_status_display().lower()}."
                        ),
                        "order": OrderSerializer(order, context={'request': request}).data,
                    },
                    status=status.HTTP_400_BAD_REQUEST
                )

            order.status = Order.Status.CANCELLED
            order.save(update_fields=['status', 'updated_at'])

        # Trigger notification
        try:
            from notifications.services import NotificationService
            NotificationService.notify_order_status_updated(order, Order.Status.CANCELLED)
        except Exception as e:
            import logging
            logging.getLogger(__name__).error(f"Error triggering order cancelled notification: {e}")

        return Response(

            {
                "message": "Order cancelled successfully.",
                "order": OrderSerializer(order, context={'request': request}).data
            },
            status=status.HTTP_200_OK
        )


class OrderReceiveView(APIView):
    """
    POST /api/orders/{id}/receive/ - The buyer confirms a shipped order
    (TO_RECEIVE) arrived, which completes it and opens it for review.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'order_modify'

    def post(self, request, id):
        with transaction.atomic():
            order = get_object_or_404(
                Order.objects.select_for_update(), id=id, user=request.user
            )
            if order.status != Order.Status.TO_RECEIVE:
                return Response(
                    {
                        "error": (
                            f"Only an order that is on its way can be marked as received. "
                            f"This order is {order.get_status_display().lower()}."
                        ),
                        "order": OrderSerializer(order, context={'request': request}).data,
                    },
                    status=status.HTTP_400_BAD_REQUEST
                )

            order.status = Order.Status.COMPLETED
            order.save(update_fields=['status', 'updated_at'])

        return Response(
            {
                "message": "Order received.",
                "order": OrderSerializer(order, context={'request': request}).data
            },
            status=status.HTTP_200_OK
        )


class OrderMeetupView(APIView):
    """
    PATCH /api/orders/{id}/meetup/ - Set the agreed meeting place of a meet-up
    order. Both the buyer and the sellers fulfilling the order may change it
    while the order is still active; both see the same stored text.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'order_modify'

    def patch(self, request, id):
        order = get_object_or_404(
            Order.objects.filter(models_q_order_access(request.user)).distinct(), id=id
        )

        if order.transaction_method != Order.TransactionMethod.MEET_UP:
            return Response(
                {"error": "A meeting place can only be set on a meet-up order."},
                status=status.HTTP_400_BAD_REQUEST
            )
        if order.status in [Order.Status.COMPLETED, Order.Status.CANCELLED]:
            return Response(
                {
                    "error": (
                        f"The meeting place of an order that is already "
                        f"{order.get_status_display().lower()} can no longer be changed."
                    )
                },
                status=status.HTTP_400_BAD_REQUEST
            )

        serializer = OrderMeetupSerializer(order, data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)
        serializer.save()

        return Response(
            {
                "message": "Meeting place updated.",
                "order": OrderSerializer(order, context={'request': request}).data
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
        queryset = Order.objects.filter(items__seller=seller).prefetch_related(
            'items__seller', 'items__product', 'reviews__seller'
        ).distinct().order_by('-created_at')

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
    throttle_scope = 'order_status'

    def patch(self, request, id):
        user = request.user
        if not hasattr(user, 'seller_profile'):
            return Response({"error": "Only registered sellers can update order fulfillment."}, status=status.HTTP_403_FORBIDDEN)

        seller = user.seller_profile
        order = get_object_or_404(Order, id=id, items__seller=seller)

        serializer = OrderStatusUpdateSerializer(order, data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)
        updated_order = serializer.save()

        # Trigger notification to buyer
        try:
            from notifications.services import NotificationService
            NotificationService.notify_order_status_updated(updated_order, updated_order.status)
        except Exception as e:
            import logging
            logging.getLogger(__name__).error(f"Error triggering order status notification: {e}")

        return Response(

            {
                "message": f"Order #{updated_order.order_number} status updated to {updated_order.get_status_display()}.",
                "order": OrderSerializer(updated_order).data
            },
            status=status.HTTP_200_OK
        )
