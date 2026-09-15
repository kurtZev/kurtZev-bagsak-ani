from django.urls import path
from .views import (
    SellerRegisterView,
    SellerApplicationStatusView,
    SellerListView,
    SellerDetailView,
    SellerProductsView,
    SellerFollowView,
    MySellerProfileView,
    MySellerLocationsView,
    MySellerLocationDetailView,
    SellerLocationView,
    SellerPublicLocationsView,
    NearbyStoresView,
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
    path('me/locations/', MySellerLocationsView.as_view(), name='seller_my_locations'),
    path('me/locations/<int:id>/', MySellerLocationDetailView.as_view(), name='seller_my_location_detail'),

    # Buyer store discovery (Nearby Stores map)
    path('nearby/', NearbyStoresView.as_view(), name='seller_nearby_stores'),

    # Admin seller application management
    path('applications/', AdminSellerApplicationsListView.as_view(), name='seller_applications'),
    path('<int:id>/approve/', AdminApproveSellerView.as_view(), name='seller_approve'),
    path('<int:id>/reject/', AdminRejectSellerView.as_view(), name='seller_reject'),

    # Public seller shop browsing
    path('', SellerListView.as_view(), name='seller_list'),
    path('<int:id>/', SellerDetailView.as_view(), name='seller_detail'),
    path('<int:id>/products/', SellerProductsView.as_view(), name='seller_products'),
    path('<int:id>/follow/', SellerFollowView.as_view(), name='seller_follow'),
    path('<int:id>/location/', SellerLocationView.as_view(), name='seller_location'),
    path('<int:id>/locations/', SellerPublicLocationsView.as_view(), name='seller_public_locations'),
]
