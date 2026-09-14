from django.urls import path
from .views import (
    AdminSubscriptionRequestListView,
    AdminApproveSubscriptionRequestView,
    AdminRejectSubscriptionRequestView,
)

urlpatterns = [
    path('', AdminSubscriptionRequestListView.as_view(), name='admin_subscription_requests'),
    path('pending/', AdminSubscriptionRequestListView.as_view(pending_only=True), name='admin_subscription_pending'),
    path('<int:id>/approve/', AdminApproveSubscriptionRequestView.as_view(), name='admin_subscription_approve'),
    path('<int:id>/reject/', AdminRejectSubscriptionRequestView.as_view(), name='admin_subscription_reject'),
]
