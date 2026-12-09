from django.urls import path

from . import views

urlpatterns = [
    path('status/', views.DeliveryStatusView.as_view(), name='delivery_status'),
    path('orders/<int:order_id>/', views.OrderDeliveriesView.as_view(), name='delivery_order'),
    path('orders/<int:order_id>/quote/', views.DeliveryQuoteView.as_view(), name='delivery_quote'),
    path('orders/<int:order_id>/book/', views.DeliveryBookView.as_view(), name='delivery_book'),
    path('bookings/<int:id>/cancel/', views.DeliveryCancelView.as_view(), name='delivery_cancel'),
    path('webhook/', views.DeliveryWebhookView.as_view(), name='delivery_webhook'),
]
