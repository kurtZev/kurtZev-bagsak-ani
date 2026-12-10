from django.urls import path

from . import views_staff

urlpatterns = [
    path('stuck/', views_staff.StuckOrdersView.as_view(), name='admin_orders_stuck'),
    path('<int:order_id>/history/', views_staff.OrderHistoryView.as_view(), name='admin_order_history'),
    path('<int:order_id>/override/', views_staff.OrderOverrideView.as_view(), name='admin_order_override'),
]
