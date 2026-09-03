from django.urls import path
from .views import (
    AdminSellerApplicationsListView,
    AdminApproveSellerView,
    AdminRejectSellerView,
)

urlpatterns = [
    path('applications/', AdminSellerApplicationsListView.as_view(), name='admin_seller_applications'),
    path('applications/<int:id>/approve/', AdminApproveSellerView.as_view(), name='admin_seller_approve_legacy'),
    path('applications/<int:id>/reject/', AdminRejectSellerView.as_view(), name='admin_seller_reject_legacy'),
    path('<int:id>/approve/', AdminApproveSellerView.as_view(), name='admin_seller_approve'),
    path('<int:id>/reject/', AdminRejectSellerView.as_view(), name='admin_seller_reject'),
]
