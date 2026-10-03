from django.urls import path

from .views import DocumentView, MobileSendView, MobileVerifyView, SelfieView, StartView, StatusView

urlpatterns = [
    path('status/', StatusView.as_view(), name='seller_verification_status'),
    path('start/', StartView.as_view(), name='seller_verification_start'),
    path('document/', DocumentView.as_view(), name='seller_verification_document'),
    path('selfie/', SelfieView.as_view(), name='seller_verification_selfie'),
    path('mobile/send/', MobileSendView.as_view(), name='seller_verification_mobile_send'),
    path('mobile/verify/', MobileVerifyView.as_view(), name='seller_verification_mobile_verify'),
]
