from rest_framework import status, permissions
from rest_framework.views import APIView
from rest_framework.response import Response
from .models import SellerSubscription
from .serializers import (
    SellerSubscriptionSerializer,
    SubscribeRequestSerializer,
)


def get_or_create_subscription(user):
    sub, created = SellerSubscription.objects.get_or_create(
        user=user,
        defaults={'plan_id': SellerSubscription.PlanId.FREE, 'plan_name': 'Free', 'price': 0.00}
    )
    sub.check_and_update_lifecycle()
    return sub


class CurrentSubscriptionView(APIView):
    """
    GET /api/subscriptions/current/
    Returns the seller's active plan, limits, and usage.
    """
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        sub = get_or_create_subscription(request.user)
        return Response(
            {
                "subscription": SellerSubscriptionSerializer(sub).data,
                "plans": SellerSubscription.PLAN_CONFIGS,
            },
            status=status.HTTP_200_OK
        )


class SubscribePlanView(APIView):
    """
    POST /api/subscriptions/subscribe/
    Subscribes or upgrades to Free, Pro, or Premium plan.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'subscription_change'

    def post(self, request):
        serializer = SubscribeRequestSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        plan_id = serializer.validated_data['plan_id']
        sub = get_or_create_subscription(request.user)
        sub.upgrade_to(plan_id)

        return Response(
            {
                "message": f"Successfully activated BagSakAni {sub.plan_name} plan!",
                "subscription": SellerSubscriptionSerializer(sub).data,
            },
            status=status.HTTP_200_OK
        )


class CancelSubscriptionView(APIView):
    """
    POST /api/subscriptions/cancel/
    Reverts subscription to Free plan.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'subscription_change'

    def post(self, request):
        sub = get_or_create_subscription(request.user)
        sub.upgrade_to(SellerSubscription.PlanId.FREE)
        return Response(
            {
                "message": "Subscription cancelled. Store is now on the Free plan.",
                "subscription": SellerSubscriptionSerializer(sub).data,
            },
            status=status.HTTP_200_OK
        )


class UsePromotionView(APIView):
    """
    POST /api/subscriptions/use-promotion/
    Consumes 1 promotion credit for the active monthly cycle.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'subscription_credit'

    def post(self, request):
        sub = get_or_create_subscription(request.user)
        if sub.use_promotion():
            return Response(
                {
                    "success": True,
                    "message": "Promotion used successfully.",
                    "promotions_used": sub.promotions_used,
                    "promo_limit": sub.promo_limit,
                },
                status=status.HTTP_200_OK
            )
        return Response(
            {
                "success": False,
                "error": "Monthly promotion limit reached. Please upgrade your plan for more promotions.",
                "promotions_used": sub.promotions_used,
                "promo_limit": sub.promo_limit,
            },
            status=status.HTTP_400_BAD_REQUEST
        )


class UseFeaturedView(APIView):
    """
    POST /api/subscriptions/use-featured/
    Consumes 1 featured product credit for the active monthly cycle.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'subscription_credit'

    def post(self, request):
        sub = get_or_create_subscription(request.user)
        if sub.use_featured():
            return Response(
                {
                    "success": True,
                    "message": "Featured product credit used successfully.",
                    "featured_products_used": sub.featured_products_used,
                    "featured_limit": sub.featured_limit,
                },
                status=status.HTTP_200_OK
            )
        return Response(
            {
                "success": False,
                "error": "Monthly featured product limit reached. Please upgrade your plan.",
                "featured_products_used": sub.featured_products_used,
                "featured_limit": sub.featured_limit,
            },
            status=status.HTTP_400_BAD_REQUEST
        )
