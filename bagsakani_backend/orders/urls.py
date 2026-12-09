from django.urls import path
from .views import (
    OrderListCreateView,
    OrderDetailView,
    OrderCancelView,
    OrderReceiveView,
    OrderMeetupView,
    OrderDeliveryLocationView,
    OrderMeetupLocationView,
    OrderMeetupConfirmView,
    OrderMeetupSharingView,
    OrderMeetupLiveLocationView,
    SellerOrdersListView,
    SellerOrderStatusUpdateView,
    SellerOrderItemWeighView,
    BuyerOrderItemWeightResponseView,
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

    # Meet-up location: the buyer writes; the buyer and the order's seller read.
    path('<int:id>/meetup-location/', OrderMeetupLocationView.as_view(), name='order_meetup_location'),
    path('<int:id>/meetup-location/confirm/', OrderMeetupConfirmView.as_view(), name='order_meetup_location_confirm'),
    path('<int:id>/meetup-location/sharing/', OrderMeetupSharingView.as_view(), name='order_meetup_location_sharing'),
    path('<int:id>/meetup-location/live/', OrderMeetupLiveLocationView.as_view(), name='order_meetup_location_live'),

    # Seller fulfillment routes
    path('seller/', SellerOrdersListView.as_view(), name='seller_orders'),
    path('seller/<int:id>/status/', SellerOrderStatusUpdateView.as_view(), name='seller_order_status_update'),
    path('seller/<int:id>/items/<int:item_id>/weigh/', SellerOrderItemWeighView.as_view(), name='seller_order_item_weigh'),
    path('<int:id>/items/<int:item_id>/weight-response/', BuyerOrderItemWeightResponseView.as_view(), name='buyer_order_item_weight_response'),
]
