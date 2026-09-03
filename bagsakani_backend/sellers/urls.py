from django.urls import path
from .views import (
    SellerRegisterView,
    SellerApplicationStatusView,
    SellerListView,
    SellerDetailView,
    SellerProductsView,
    MySellerProfileView,
    AdminSellerApplicationsListView,
    AdminApproveSellerView,
    AdminRejectSellerView,
)

urlpatterns = [
    # Seller registration & application status
    path('register/', SellerRegisterView.as_view(), name='seller_register'),
    path('apply/', SellerRegisterView.as_view(), name='seller_apply'),
    path('application-status/', SellerApplicationStatusView.as_view(), name='seller_application_status'),
    path('me/', MySellerProfileView.as_view(), name='seller_me'),

    # Admin seller application management
    path('applications/', AdminSellerApplicationsListView.as_view(), name='seller_applications'),
    path('<int:id>/approve/', AdminApproveSellerView.as_view(), name='seller_approve'),
    path('<int:id>/reject/', AdminRejectSellerView.as_view(), name='seller_reject'),

    # Public seller shop browsing
    path('', SellerListView.as_view(), name='seller_list'),
    path('<int:id>/', SellerDetailView.as_view(), name='seller_detail'),
    path('<int:id>/products/', SellerProductsView.as_view(), name='seller_products'),
]
