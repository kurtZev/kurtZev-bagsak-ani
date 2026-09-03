from django.urls import path
from .views import PaymentMethodListCreateView, PaymentMethodDetailView

app_name = 'payments'

urlpatterns = [
    path('', PaymentMethodListCreateView.as_view(), name='payment-method-list-create'),
    path('<int:pk>/', PaymentMethodDetailView.as_view(), name='payment-method-detail'),
]
