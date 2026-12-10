from django.urls import path

from . import views

urlpatterns = [
    path('status/', views.DeliveryStatusView.as_view(), name='delivery_status'),
    path('orders/<int:order_id>/', views.OrderDeliveriesView.as_view(), name='delivery_order'),
    path('orders/<int:order_id>/quote/', views.DeliveryQuoteView.as_view(), name='delivery_quote'),
    path('orders/<int:order_id>/book/', views.DeliveryBookView.as_view(), name='delivery_book'),
    path('orders/<int:order_id>/goods-photos/', views.OrderGoodsPhotosView.as_view(), name='delivery_goods_photos'),
    path('orders/<int:order_id>/pickup-instead/', views.PickupInsteadView.as_view(), name='delivery_pickup_instead'),
    path('my-deliveries-link/', views.MyDeliveriesLinkView.as_view(), name='delivery_my_link'),
    path('rider-invite/', views.RiderInviteView.as_view(), name='delivery_rider_invite'),
    path('bookings/<int:id>/cancel/', views.DeliveryCancelView.as_view(), name='delivery_cancel'),
    path('webhook/', views.DeliveryWebhookView.as_view(), name='delivery_webhook'),
    path('settlement/', views.PartnerSettlementView.as_view(), name='delivery_settlement'),
    path('settlement/export/', views.PartnerSettlementExportView.as_view(), name='delivery_settlement_export'),
]
