"""
Buyer subscription API.

    GET  /api/subscriptions/buyer/                  state, plans, payment account
    GET  /api/subscriptions/buyer/plans/            the plans buyers can choose
    POST /api/subscriptions/buyer/subscribe/        multipart: plan_id, receipt, payment_reference
    POST /api/subscriptions/buyer/cancel-request/   withdraw the pending request
    GET  /api/subscriptions/buyer/requests/         the buyer's own request history
    GET  /api/subscriptions/payment-account/        the GCash account to pay into

    GET  /api/admin/subscriptions/buyer/?status=PENDING
    POST /api/admin/subscriptions/buyer/{id}/approve/
    POST /api/admin/subscriptions/buyer/{id}/reject/   {"reason": "..."}

Nothing here lets a client write a subscription's status: the request always
starts PENDING and only an administrator's approval activates a plan.
"""

from django.shortcuts import get_object_or_404
from rest_framework import generics, permissions, status
from rest_framework.parsers import FormParser, JSONParser, MultiPartParser
from rest_framework.permissions import IsAdminUser
from rest_framework.response import Response
from rest_framework.views import APIView

from .buyer_serializers import (
    AdminBuyerSubscriptionRequestSerializer,
    BuyerSubscribeSerializer,
    BuyerSubscriptionRequestSerializer,
)
from .buyer_services import (
    BuyerSubscriptionError,
    approve_buyer_request,
    buyer_subscription_state,
    cancel_buyer_request,
    offered_plans,
    payment_account_payload,
    plan_payload,
    reject_buyer_request,
    request_payload,
    submit_buyer_request,
)
from .models import BuyerSubscriptionRequest
from .serializers import SubscriptionRejectionSerializer


def _error(exc: BuyerSubscriptionError):
    return Response(exc.payload(), status=exc.status_code)


class BuyerSubscriptionView(APIView):
    """GET /api/subscriptions/buyer/ — the authenticated user's buyer subscription."""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        return Response(buyer_subscription_state(request.user))


class BuyerPlanListView(APIView):
    """GET /api/subscriptions/buyer/plans/ — plans offered to buyers."""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        return Response({'plans': [plan_payload(p) for p in offered_plans()]})


class BuyerSubscribeView(APIView):
    """
    POST /api/subscriptions/buyer/subscribe/ (multipart)

    Records a PENDING request with the uploaded GCash receipt. No plan is
    activated here.
    """
    permission_classes = [permissions.IsAuthenticated]
    parser_classes = [MultiPartParser, FormParser]
    throttle_scope = 'subscription_change'

    def post(self, request):
        serializer = BuyerSubscribeSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        try:
            req = submit_buyer_request(
                request.user,
                data['plan_id'],
                receipt=data['receipt'],
                payment_reference=data.get('payment_reference', ''),
            )
        except BuyerSubscriptionError as exc:
            return _error(exc)
        return Response(
            {
                'message': f'Your {req.plan_name} subscription is pending admin approval.',
                'request': request_payload(req),
                **buyer_subscription_state(request.user),
            },
            status=status.HTTP_201_CREATED,
        )


class BuyerCancelRequestView(APIView):
    """POST /api/subscriptions/buyer/cancel-request/ — withdraws the pending request."""
    permission_classes = [permissions.IsAuthenticated]
    parser_classes = [JSONParser, FormParser, MultiPartParser]
    throttle_scope = 'subscription_change'

    def post(self, request):
        if not cancel_buyer_request(request.user):
            exc = BuyerSubscriptionError('NOT_PENDING', 'You have no pending subscription request.', 404)
            return _error(exc)
        return Response({
            'message': 'Subscription request cancelled.',
            **buyer_subscription_state(request.user),
        })


class MyBuyerSubscriptionRequestsView(generics.ListAPIView):
    """GET /api/subscriptions/buyer/requests/ — the user's own requests only."""
    serializer_class = BuyerSubscriptionRequestSerializer
    permission_classes = [permissions.IsAuthenticated]
    pagination_class = None

    def get_queryset(self):
        return BuyerSubscriptionRequest.objects.filter(user=self.request.user)


class PaymentAccountView(APIView):
    """GET /api/subscriptions/payment-account/ — where to send subscription payments."""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        return Response({'payment_account': payment_account_payload(request=request)})


# ==========================================
# ADMIN REVIEW
# ==========================================

class AdminBuyerSubscriptionRequestListView(generics.ListAPIView):
    serializer_class = AdminBuyerSubscriptionRequestSerializer
    permission_classes = [IsAdminUser]

    def get_queryset(self):
        queryset = BuyerSubscriptionRequest.objects.select_related('user', 'plan', 'reviewed_by')
        status_param = self.request.query_params.get('status')
        if status_param:
            queryset = queryset.filter(status=status_param.upper())
        return queryset


class AdminApproveBuyerSubscriptionRequestView(APIView):
    permission_classes = [IsAdminUser]

    def post(self, request, id):
        req = get_object_or_404(BuyerSubscriptionRequest, id=id)
        try:
            req = approve_buyer_request(req, request.user)
        except BuyerSubscriptionError as exc:
            return _error(exc)
        return Response({
            'message': f'{req.plan_name} subscription approved.',
            'request': AdminBuyerSubscriptionRequestSerializer(req, context={'request': request}).data,
        })


class AdminRejectBuyerSubscriptionRequestView(APIView):
    permission_classes = [IsAdminUser]

    def post(self, request, id):
        req = get_object_or_404(BuyerSubscriptionRequest, id=id)
        serializer = SubscriptionRejectionSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        try:
            req = reject_buyer_request(req, request.user, serializer.validated_data.get('reason', ''))
        except BuyerSubscriptionError as exc:
            return _error(exc)
        return Response({
            'message': 'Subscription request rejected.',
            'request': AdminBuyerSubscriptionRequestSerializer(req, context={'request': request}).data,
        })
