from django.urls import path

from .views import (
    AcceptSellerAgreementView,
    CurrentSellerAgreementView,
    SellerAgreementHistoryView,
    SellerAgreementStatusView,
)

urlpatterns = [
    path('current/', CurrentSellerAgreementView.as_view(), name='seller_agreement_current'),
    path('status/', SellerAgreementStatusView.as_view(), name='seller_agreement_status'),
    path('accept/', AcceptSellerAgreementView.as_view(), name='seller_agreement_accept'),
    path('history/', SellerAgreementHistoryView.as_view(), name='seller_agreement_history'),
]
