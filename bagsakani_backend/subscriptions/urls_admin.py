from django.urls import path
from .views import (
    AdminSubscriptionRequestListView,
    AdminApproveSubscriptionRequestView,
    AdminApproveWithoutReceiptView,
    AdminRejectSubscriptionRequestView,
)
from .buyer_views import (
    AdminApproveBuyerSubscriptionRequestView,
    AdminBuyerSubscriptionRequestListView,
    AdminRejectBuyerSubscriptionRequestView,
)

urlpatterns = [
    path('', AdminSubscriptionRequestListView.as_view(), name='admin_subscription_requests'),
    path('pending/', AdminSubscriptionRequestListView.as_view(pending_only=True), name='admin_subscription_pending'),
    path('<int:id>/approve/', AdminApproveSubscriptionRequestView.as_view(), name='admin_subscription_approve'),
    path(
        '<int:id>/approve-without-receipt/',
        AdminApproveWithoutReceiptView.as_view(),
        name='admin_subscription_approve_without_receipt',
    ),
    path('<int:id>/reject/', AdminRejectSubscriptionRequestView.as_view(), name='admin_subscription_reject'),

    path('buyer/', AdminBuyerSubscriptionRequestListView.as_view(), name='admin_buyer_subscription_requests'),
    path('buyer/<int:id>/approve/', AdminApproveBuyerSubscriptionRequestView.as_view(), name='admin_buyer_subscription_approve'),
    path('buyer/<int:id>/reject/', AdminRejectBuyerSubscriptionRequestView.as_view(), name='admin_buyer_subscription_reject'),
]
