from django.urls import path

from . import views

urlpatterns = [
    path('methods/', views.PaymentMethodsView.as_view(), name='payment-methods-now'),
    path('webhook/', views.paymongo_webhook, name='paymongo-webhook'),
    path('orders/<int:id>/', views.OrderMoneyView.as_view(), name='order-money'),
    path('orders/<int:id>/checkout/', views.OrderCheckoutView.as_view(), name='order-checkout'),
    path('orders/<int:id>/dispute/', views.OrderDisputeView.as_view(), name='order-dispute'),
    path('holds/<int:id>/checkout/', views.HoldCheckoutView.as_view(), name='hold-checkout'),
    path('preorders/<int:id>/checkout/', views.PreOrderCheckoutView.as_view(), name='preorder-checkout'),
    path('seat/', views.SeatPaymentView.as_view(), name='seat-payment'),
    path('remit/', views.RemitView.as_view(), name='remit-payment'),
    path('<int:id>/proof/', views.PaymentProofView.as_view(), name='payment-proof'),
    path('<int:id>/', views.PaymentStatusView.as_view(), name='payment-status'),
]
