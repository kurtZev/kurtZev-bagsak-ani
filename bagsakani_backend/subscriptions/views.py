from django.shortcuts import get_object_or_404
from rest_framework import generics, status, permissions
from rest_framework.permissions import IsAdminUser
from rest_framework.views import APIView
from rest_framework.response import Response

from .models import SellerSubscription, SubscriptionRequest
from .serializers import (
    AdminSubscriptionRequestSerializer,
    SellerSubscriptionSerializer,
    SubscribeRequestSerializer,
    SubscriptionRejectionSerializer,
    SubscriptionRequestSerializer,
)
from .services import (
    SubscriptionRequestError,
    approve_subscription_request,
    cancel_pending_requests,
    get_or_create_subscription,
    reject_subscription_request,
    submit_subscription_request,
    subscription_state,
)

ADMIN_ONLY_MESSAGE = 'Subscription status can only be changed by an administrator.'


def _subscription_payload(user, sub=None):
    """The current-subscription response: entitlement, plan table and display state."""
    from . import plans

    sub = sub or get_or_create_subscription(user)
    return {
        "subscription": SellerSubscriptionSerializer(sub).data,
        "plans": plans.public_matrix(),
        **subscription_state(user),
    }


class CurrentSubscriptionView(APIView):
    """
    GET /api/subscriptions/current/
    Returns the seller's active plan, limits, usage, and the server-computed
    display state (FREE / PENDING / ACTIVE / REJECTED / EXPIRED / CANCELLED).

    The subscription cannot be written through this endpoint: only an
    administrator's approval changes it.
    """
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        return Response(_subscription_payload(request.user), status=status.HTTP_200_OK)

    def _forbidden(self, request, *args, **kwargs):
        return Response({"detail": ADMIN_ONLY_MESSAGE}, status=status.HTTP_403_FORBIDDEN)

    put = patch = delete = _forbidden


class SubscribePlanView(APIView):
    """
    POST /api/subscriptions/subscribe/

    - Pro / Premium: records a PENDING subscription request for admin review.
      No paid benefit is granted here.
    - Free: switches to the Free plan immediately (it removes benefits only).
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'subscription_change'

    def post(self, request):
        serializer = SubscribeRequestSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        plan_id = data['plan_id']

        if plan_id == SellerSubscription.PlanId.FREE:
            cancel_pending_requests(request.user)
            sub = get_or_create_subscription(request.user)
            sub.upgrade_to(SellerSubscription.PlanId.FREE)
            return Response(
                {
                    "message": "Your store is now on the Free plan.",
                    **_subscription_payload(request.user, sub),
                },
                status=status.HTTP_200_OK,
            )

        sub_request, created = submit_subscription_request(
            request.user,
            plan_id,
            payment_method=data.get('payment_method', ''),
            payment_reference=data.get('payment_reference', ''),
        )
        plan_name = sub_request.plan_name
        message = (
            f"Your {plan_name} subscription is pending admin approval."
            if created else
            f"Your {plan_name} subscription request is already pending admin approval."
        )
        return Response(
            {
                "message": message,
                "request": SubscriptionRequestSerializer(sub_request).data,
                **_subscription_payload(request.user),
            },
            status=status.HTTP_201_CREATED if created else status.HTTP_200_OK,
        )


class CancelSubscriptionView(APIView):
    """
    POST /api/subscriptions/cancel/
    Withdraws any pending request and reverts the subscription to Free.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'subscription_change'

    def post(self, request):
        cancel_pending_requests(request.user)
        sub = get_or_create_subscription(request.user)
        had_paid_plan = sub.plan_id != SellerSubscription.PlanId.FREE
        sub.upgrade_to(SellerSubscription.PlanId.FREE)
        if had_paid_plan:
            sub.status = SellerSubscription.Status.CANCELLED
            sub.save(update_fields=['status', 'updated_at'])
        return Response(
            {
                "message": "Subscription cancelled. Store is now on the Free plan.",
                **_subscription_payload(request.user, sub),
            },
            status=status.HTTP_200_OK
        )


class MySubscriptionRequestsView(generics.ListAPIView):
    """
    GET /api/subscriptions/requests/
    The authenticated user's own subscription request history.
    """
    serializer_class = SubscriptionRequestSerializer
    permission_classes = [permissions.IsAuthenticated]
    pagination_class = None

    def get_queryset(self):
        return SubscriptionRequest.objects.filter(user=self.request.user)


class _LegacyPlacementView(APIView):
    """
    Older app builds spent a credit without naming a product, which changed
    nothing buyers saw. These URLs now start a real placement for
    ``product_id`` — through the same server-side checks as
    ``/api/products/{id}/promote|feature/``.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'subscription_credit'
    kind = None
    feature = None

    def post(self, request):
        from rest_framework.exceptions import ValidationError
        from products.models import Product
        from products.services.promotions import start_placement
        from .entitlements import credit_usage, require_approved_seller, require_feature

        require_approved_seller(request.user)
        require_feature(request.user, self.feature)
        product_id = request.data.get('product_id')
        if not product_id:
            raise ValidationError({'product_id': 'Choose the product to place.'})
        product = get_object_or_404(Product, id=product_id, seller__user=request.user)
        placement, created = start_placement(request.user, product, self.kind)
        credits = credit_usage(request.user, self.kind)
        return Response({
            "success": True,
            "started": created,
            "product_id": product.id,
            "ends_at": placement.ends_at,
            "used": credits['used'],
            "limit": credits['limit'],
            "promotions_used" if self.kind == 'PROMOTED' else "featured_products_used": credits['used'],
        }, status=status.HTTP_200_OK)


class UsePromotionView(_LegacyPlacementView):
    """POST /api/subscriptions/use-promotion/ {"product_id": 1}"""
    kind = 'PROMOTED'
    feature = 'promote'


class UseFeaturedView(_LegacyPlacementView):
    """POST /api/subscriptions/use-featured/ {"product_id": 1}"""
    kind = 'FEATURED'
    feature = 'featured'


# ==========================================
# ADMIN SUBSCRIPTION REVIEW ENDPOINTS
# ==========================================

class AdminSubscriptionRequestListView(generics.ListAPIView):
    """
    GET /api/admin/subscriptions/?status=PENDING
    GET /api/admin/subscriptions/pending/
    Lets administrators review subscription requests.
    """
    serializer_class = AdminSubscriptionRequestSerializer
    permission_classes = [IsAdminUser]
    pending_only = False

    def get_queryset(self):
        queryset = SubscriptionRequest.objects.select_related(
            'user', 'user__subscription', 'reviewed_by',
        )
        status_param = 'PENDING' if self.pending_only else self.request.query_params.get('status')
        if status_param:
            queryset = queryset.filter(status=status_param.upper())
        return queryset


class AdminApproveSubscriptionRequestView(APIView):
    """
    POST /api/admin/subscriptions/{id}/approve/
    Activates the requested plan. Administrators only.
    """
    permission_classes = [IsAdminUser]

    def post(self, request, id):
        sub_request = get_object_or_404(SubscriptionRequest, id=id)
        try:
            sub_request = approve_subscription_request(sub_request, request.user)
        except SubscriptionRequestError as exc:
            return Response({"detail": str(exc)}, status=status.HTTP_409_CONFLICT)
        return Response(
            {
                "message": f"{sub_request.plan_name} subscription approved.",
                "request": AdminSubscriptionRequestSerializer(sub_request).data,
            },
            status=status.HTTP_200_OK,
        )


class AdminRejectSubscriptionRequestView(APIView):
    """
    POST /api/admin/subscriptions/{id}/reject/   {"reason": "..."}
    Rejects a pending request. Administrators only.
    """
    permission_classes = [IsAdminUser]

    def post(self, request, id):
        sub_request = get_object_or_404(SubscriptionRequest, id=id)
        serializer = SubscriptionRejectionSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        try:
            sub_request = reject_subscription_request(
                sub_request, request.user, serializer.validated_data.get('reason', ''),
            )
        except SubscriptionRequestError as exc:
            return Response({"detail": str(exc)}, status=status.HTTP_409_CONFLICT)
        return Response(
            {
                "message": "Subscription request rejected.",
                "request": AdminSubscriptionRequestSerializer(sub_request).data,
            },
            status=status.HTTP_200_OK,
        )
