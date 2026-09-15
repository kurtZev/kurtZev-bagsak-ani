from django.urls import path
from .views import (
    OrderListCreateView,
    OrderDetailView,
    OrderCancelView,
    OrderReceiveView,
    OrderMeetupView,
    OrderDeliveryLocationView,
    SellerOrdersListView,
    SellerOrderStatusUpdateView,
)

urlpatterns = [
    # Buyer order routes
    path('', OrderListCreateView.as_view(), name='order_list_create'),
    path('<int:id>/', OrderDetailView.as_view(), name='order_detail'),
    path('<int:id>/cancel/', OrderCancelView.as_view(), name='order_cancel'),
    path('<int:id>/receive/', OrderReceiveView.as_view(), name='order_receive'),
    path('<int:id>/meetup/', OrderMeetupView.as_view(), name='order_meetup'),
    path(
        '<int:id>/delivery-location/',
        OrderDeliveryLocationView.as_view(),
        name='order_delivery_location',
    ),

    # Seller fulfillment routes
    path('seller/', SellerOrdersListView.as_view(), name='seller_orders'),
    path('seller/<int:id>/status/', SellerOrderStatusUpdateView.as_view(), name='seller_order_status_update'),
]
