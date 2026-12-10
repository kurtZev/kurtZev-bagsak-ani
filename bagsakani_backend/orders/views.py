from datetime import timedelta
from rest_framework import generics, status, permissions
from rest_framework.views import APIView
from rest_framework.response import Response
from django.db import transaction
from django.shortcuts import get_object_or_404
from django.utils import timezone
from .models import MeetupLocation, Order, OrderItem
from .serializers import (
    MeetupConfirmInputSerializer,
    MeetupCoordinatesInputSerializer,
    MeetupSharingInputSerializer,
    meetup_location_payload,
    OrderSerializer,
    OrderItemSerializer,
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
        queryset = Order.objects.filter(user=user).select_related(
            'user__seller_profile', 'escrow'
        ).prefetch_related(
            'items__seller', 'items__product', 'reviews__seller', 'delivery_bookings'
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

        # Online orders: the farmer hears about it once PayMongo confirms the payment.
        payment = None
        if order.status == Order.Status.TO_PAY and order.awaiting_delivery:
            # Confirm first: she pays once every delivery is accepted (or became pick up).
            payment = {'status': 'WAITING_DELIVERY', 'checkout_url': '',
                       'detail': 'Waiting for the delivery to be confirmed. We tell you when you can pay.',
                       'retry_url': f'/api/payments/orders/{order.pk}/checkout/'}
        elif order.status == Order.Status.TO_PAY:
            payment = self._start_payment(order)
        else:
            # Trigger push notifications to sellers
            try:
                from notifications.services import NotificationService
                NotificationService.notify_order_placed(order)
            except Exception as e:
                import logging
                logging.getLogger(__name__).error(f"Error triggering new order notification: {e}")

        body = {
            "message": ("Order placed successfully!" if payment is None
                        else "Order placed. You pay once the delivery is accepted."
                        if payment.get('status') == 'WAITING_DELIVERY' else "Pay now to confirm your order."),
            "order": OrderSerializer(order, context={'request': request}).data,
            # Lines that got cheaper since the buyer saw them (shown as savings).
            "price_savings": getattr(order, 'price_savings', []),
        }
        if payment is not None:
            body["payment"] = payment
        return Response(body, status=status.HTTP_201_CREATED)

    @staticmethod
    def _start_payment(order):
        """Opens the PayMongo page. If it cannot open now the order waits; the app retries checkout."""
        from escrow import client
        from escrow.services import EscrowError, ensure_order_checkout, payment_json

        try:
            p = ensure_order_checkout(order)
        except (client.PaymentUnavailable, client.PaymentError, EscrowError) as e:
            return {'status': 'NOT_STARTED', 'checkout_url': '',
                    'detail': getattr(e, 'message', 'Could not open the payment page. Try again.'),
                    'retry_url': f'/api/payments/orders/{order.pk}/checkout/'}
        return payment_json(p) if p is not None else {'status': 'PAID', 'checkout_url': ''}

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

            from escrow.services import refund_cancelled_order
            from market.models import MarketSettings
            from .stock import cancel

            # Fresh goods are picked for the order: a paid order can be called
            # off only shortly after it was placed (owner 2026-12-09).
            minutes = MarketSettings.get().buyer_cancel_minutes
            if (order.status == Order.Status.TO_SHIP and order.payment_method == Order.PaymentMethod.ONLINE
                    and minutes and timezone.now() > order.created_at + timedelta(minutes=minutes)):
                return Response({
                    'error': (f'Paid orders can be cancelled within {minutes} minutes of ordering. '
                              'The farmer is already preparing your fresh goods. Message the farmer if '
                              'something must change.'),
                    'code': 'CANCEL_WINDOW_OVER',
                    'order': OrderSerializer(order, context={'request': request}).data,
                }, status=status.HTTP_400_BAD_REQUEST)
            cancel(order, Order.CancelledBy.BUYER)
            refund_cancelled_order(order, 'Cancelled by the buyer before it was sent.')

        try:
            from market.abuse import check_many_cancels
            check_many_cancels(request.user)
        except Exception:  # a staff signal never affects the buyer
            pass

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
# MEET-UP LOCATION
# ==========================================
#
# Location is sensitive, so every endpoint resolves the caller's role from the
# database, never from the request:
#   * buyer  -- request.user placed the order. Only the buyer can write.
#   * seller -- request.user's shop has items in the order. Read-only, and the
#               live location only while the buyer is sharing it.
# Anyone else gets 404, exactly as if the order did not exist, so order ids
# cannot be probed. Staff get no special access to live locations.

FINAL_ORDER_STATUSES = (Order.Status.COMPLETED, Order.Status.CANCELLED)


def _meetup_order_and_role(user, order_id):
    """(order, role, seller_profile) for a party to a meet-up order, else Nones."""
    order = Order.objects.filter(
        id=order_id, transaction_method=Order.TransactionMethod.MEET_UP
    ).first()
    if order is None:
        return None, None, None
    if order.user_id == user.id:
        return order, 'buyer', None
    seller = getattr(user, 'seller_profile', None)
    if seller is not None and order.items.filter(seller=seller).exists():
        return order, 'seller', seller
    return None, None, None


def _meetup_not_found():
    return Response(
        {"detail": "Meet-up location not found."}, status=status.HTTP_404_NOT_FOUND
    )


def _locked_buyer_meetup_order(request, id):
    """The caller's own meet-up order, row-locked for a location write."""
    return (
        Order.objects.select_for_update()
        .filter(
            id=id,
            user=request.user,
            transaction_method=Order.TransactionMethod.MEET_UP,
        )
        .first()
    )


def _meetup_order_ended(order, location):
    return Response(
        {
            "error": (
                f"This order is already {order.get_status_display().lower()}, "
                f"so your location is no longer shared."
            ),
            "meetup_location": meetup_location_payload(order, location, 'buyer'),
        },
        status=status.HTTP_409_CONFLICT,
    )


class OrderMeetupLocationView(APIView):
    """
    GET /api/orders/{id}/meetup-location/

    The buyer sees their own confirmed pin and live location. A seller of the
    order sees the confirmed pin while the order is active, and the live
    location only while the buyer is sharing it.
    """
    permission_classes = [permissions.IsAuthenticated]
    read_throttle_scope = 'meetup_location_read'

    def get(self, request, id):
        order, role, seller = _meetup_order_and_role(request.user, id)
        if order is None:
            return _meetup_not_found()
        location = MeetupLocation.objects.filter(order=order).first()
        if location is not None:
            location.expire_if_due()
        return Response(meetup_location_payload(order, location, role, seller=seller))


class OrderMeetupConfirmView(APIView):
    """
    POST /api/orders/{id}/meetup-location/confirm/
    {latitude, longitude, accuracy?, share_live_location?}

    The buyer is ready for meet-up and confirms where. Buyer only.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'meetup_location'

    def post(self, request, id):
        serializer = MeetupConfirmInputSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data

        with transaction.atomic():
            order = _locked_buyer_meetup_order(request, id)
            if order is None:
                return _meetup_not_found()
            location = MeetupLocation.objects.filter(order=order).first()
            if order.status in FINAL_ORDER_STATUSES:
                return _meetup_order_ended(order, location)
            if location is None:
                location = MeetupLocation(order=order, buyer=order.user)

            now = timezone.now()
            location.meetup_location_confirmed = True
            location.meetup_latitude = data['latitude']
            location.meetup_longitude = data['longitude']
            location.meetup_accuracy = data.get('accuracy')
            location.meetup_confirmed_at = now
            location.expire_if_due(save=False)
            if data.get('share_live_location') and not location.location_sharing_enabled:
                location.location_sharing_enabled = True
                location.sharing_started_at = now
            location.save()

        return Response(
            {
                "message": "Meet-up location confirmed.",
                "meetup_location": meetup_location_payload(order, location, 'buyer'),
            },
            status=status.HTTP_200_OK,
        )


class OrderMeetupSharingView(APIView):
    """
    POST /api/orders/{id}/meetup-location/sharing/  {enabled: bool}

    Starts or stops live location sharing. Stopping wipes the live fix
    immediately; the confirmed meet-up point is kept. Buyer only.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'meetup_location'

    def post(self, request, id):
        serializer = MeetupSharingInputSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        enabled = serializer.validated_data['enabled']

        with transaction.atomic():
            order = _locked_buyer_meetup_order(request, id)
            if order is None:
                return _meetup_not_found()
            location = MeetupLocation.objects.filter(order=order).first()

            if not enabled:
                # Stopping is always allowed, even on an order that has ended.
                if location is not None:
                    location.stop_sharing()
                message = "Location sharing stopped."
            else:
                if order.status in FINAL_ORDER_STATUSES:
                    return _meetup_order_ended(order, location)
                if location is None:
                    location = MeetupLocation(order=order, buyer=order.user)
                location.expire_if_due(save=False)
                if not location.location_sharing_enabled:
                    location.location_sharing_enabled = True
                    location.sharing_started_at = timezone.now()
                location.save()
                message = "Location sharing started."

        return Response(
            {
                "message": message,
                "meetup_location": meetup_location_payload(order, location, 'buyer'),
            },
            status=status.HTTP_200_OK,
        )


class OrderMeetupLiveLocationView(APIView):
    """
    POST /api/orders/{id}/meetup-location/live/  {latitude, longitude, accuracy?}

    The buyer's latest GPS fix while sharing. Only the latest fix is kept.
    Refused with 409 once sharing is off, has expired, or the order has
    ended -- the app stops sending when it sees that.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'meetup_location_live'

    def post(self, request, id):
        serializer = MeetupCoordinatesInputSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data

        with transaction.atomic():
            order = _locked_buyer_meetup_order(request, id)
            if order is None:
                return _meetup_not_found()
            location = MeetupLocation.objects.filter(order=order).first()
            if order.status in FINAL_ORDER_STATUSES:
                if location is not None:
                    location.stop_sharing()
                return _meetup_order_ended(order, location)
            if location is not None:
                location.expire_if_due()
            if location is None or not location.location_sharing_enabled:
                return Response(
                    {
                        "error": "Location sharing is off. Turn it on to share your location.",
                        "meetup_location": meetup_location_payload(order, location, 'buyer'),
                    },
                    status=status.HTTP_409_CONFLICT,
                )

            location.latitude = data['latitude']
            location.longitude = data['longitude']
            location.accuracy = data.get('accuracy')
            location.location_updated_at = timezone.now()
            location.save(update_fields=[
                'latitude', 'longitude', 'accuracy', 'location_updated_at', 'updated_at',
            ])

        return Response(
            {"meetup_location": meetup_location_payload(order, location, 'buyer')},
            status=status.HTTP_200_OK,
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
        queryset = Order.objects.filter(items__seller=seller).select_related(
            'user__seller_profile', 'escrow'
        ).prefetch_related(
            'items__seller', 'items__product', 'reviews__seller', 'delivery_bookings'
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

        from agreements.services import require_seller_agreement
        require_seller_agreement(user)

        seller = user.seller_profile
        # distinct(): the items join repeats the order once per matching item,
        # which would make get() fail for a seller with two lines in one order.
        order = get_object_or_404(Order.objects.filter(items__seller=seller).distinct(), id=id)

        serializer = OrderStatusUpdateSerializer(order, data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)
        was = order.status
        with transaction.atomic():
            updated_order = serializer.save()
            if updated_order.status == Order.Status.CANCELLED and was != Order.Status.CANCELLED:
                # The farmer cancelled: the buyer gets every peso back and it counts against the farmer.
                from escrow.services import refund_cancelled_order
                from market.models import ReliabilityEvent

                updated_order.cancelled_by = Order.CancelledBy.SELLER
                updated_order.save(update_fields=['cancelled_by', 'updated_at'])
                refund_cancelled_order(updated_order, 'Cancelled by the farmer.')
                ReliabilityEvent.objects.create(seller=seller, kind=ReliabilityEvent.Kind.ORDER_CANCELLED,
                                                note=f'order {updated_order.order_number}')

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
                "order": OrderSerializer(updated_order, context={'request': request}).data
            },
            status=status.HTTP_200_OK
        )


class SellerOrderItemWeighView(APIView):
    """
    POST /api/orders/seller/{id}/items/{item_id}/weigh/
    Multipart: actual_weight, scale_photo.
    Farmer enters actual scale weight + scale photo before pickup.
    """
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, id, item_id):
        user = request.user
        if not hasattr(user, 'seller_profile'):
            return Response({"error": "Only registered sellers can weigh order items."}, status=status.HTTP_403_FORBIDDEN)

        from .models import OrderItem
        from .weighing import WeighingError, record_scale_weight

        seller = user.seller_profile
        order = get_object_or_404(Order.objects.filter(items__seller=seller).distinct(), id=id)
        item = get_object_or_404(OrderItem, id=item_id, order=order)

        actual_weight = request.data.get('actual_weight')
        scale_photo = request.FILES.get('scale_photo')
        try:
            item, refunds = record_scale_weight(order, item, seller, actual_weight, scale_photo)
        except WeighingError as exc:
            return Response({"error": exc.message, "error_code": exc.code}, status=exc.status)

        order.refresh_from_db()
        return Response(
            {
                "item": OrderItemSerializer(item, context={'request': request}).data,
                "order": OrderSerializer(order, context={'request': request}).data,
                "refund_count": len(refunds),
            },
            status=status.HTTP_200_OK,
        )


class BuyerOrderItemWeightResponseView(APIView):
    """
    POST /api/orders/{id}/items/{item_id}/weight-response/
    JSON: {"approve": true | false}
    Buyer approves or declines a higher actual scale weight.
    """
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, id, item_id):
        from .models import OrderItem
        from .weighing import WeighingError, buyer_respond_weight

        order = get_object_or_404(Order, id=id, user=request.user)
        item = get_object_or_404(OrderItem, id=item_id, order=order)

        if 'approve' not in request.data or not isinstance(request.data.get('approve'), bool):
            return Response({"error": "Send approve as true or false."}, status=status.HTTP_400_BAD_REQUEST)

        try:
            item = buyer_respond_weight(order, item, request.user, request.data['approve'])
        except WeighingError as exc:
            return Response({"error": exc.message, "error_code": exc.code}, status=exc.status)

        order.refresh_from_db()
        return Response(
            {
                "item": OrderItemSerializer(item, context={'request': request}).data,
                "order": OrderSerializer(order, context={'request': request}).data,
            },
            status=status.HTTP_200_OK,
        )
