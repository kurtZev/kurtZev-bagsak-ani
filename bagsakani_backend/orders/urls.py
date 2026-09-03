from django.urls import path
from .views import (
    OrderListCreateView,
    OrderDetailView,
    OrderCancelView,
    SellerOrdersListView,
    SellerOrderStatusUpdateView,
)

urlpatterns = [
    # Buyer order routes
    path('', OrderListCreateView.as_view(), name='order_list_create'),
    path('<int:id>/', OrderDetailView.as_view(), name='order_detail'),
    path('<int:id>/cancel/', OrderCancelView.as_view(), name='order_cancel'),

    # Seller fulfillment routes
    path('seller/', SellerOrdersListView.as_view(), name='seller_orders'),
    path('seller/<int:id>/status/', SellerOrderStatusUpdateView.as_view(), name='seller_order_status_update'),
]
