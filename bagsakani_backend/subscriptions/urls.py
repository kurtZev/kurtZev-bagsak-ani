from django.urls import path
from .views import (
    CurrentSubscriptionView,
    SubscribePlanView,
    CancelSubscriptionView,
    MySubscriptionRequestsView,
    UsePromotionView,
    UseFeaturedView,
    AdminSubscriptionRequestListView,
    AdminApproveSubscriptionRequestView,
    AdminRejectSubscriptionRequestView,
)

urlpatterns = [
    path('current/', CurrentSubscriptionView.as_view(), name='subscription_current'),
    path('subscribe/', SubscribePlanView.as_view(), name='subscription_subscribe'),
    path('cancel/', CancelSubscriptionView.as_view(), name='subscription_cancel'),
    path('requests/', MySubscriptionRequestsView.as_view(), name='subscription_my_requests'),
    path('use-promotion/', UsePromotionView.as_view(), name='subscription_use_promotion'),
    path('use-featured/', UseFeaturedView.as_view(), name='subscription_use_featured'),

    # Admin review (same views as /api/admin/subscriptions/)
    path('admin/pending/', AdminSubscriptionRequestListView.as_view(pending_only=True), name='subscription_admin_pending'),
    path('<int:id>/approve/', AdminApproveSubscriptionRequestView.as_view(), name='subscription_approve'),
    path('<int:id>/reject/', AdminRejectSubscriptionRequestView.as_view(), name='subscription_reject'),
]
