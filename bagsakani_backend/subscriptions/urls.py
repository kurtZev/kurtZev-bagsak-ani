from django.urls import path
from .views import (
    CurrentSubscriptionView,
    SubscribePlanView,
    CancelSubscriptionView,
    UsePromotionView,
    UseFeaturedView,
)

urlpatterns = [
    path('current/', CurrentSubscriptionView.as_view(), name='subscription_current'),
    path('subscribe/', SubscribePlanView.as_view(), name='subscription_subscribe'),
    path('cancel/', CancelSubscriptionView.as_view(), name='subscription_cancel'),
    path('use-promotion/', UsePromotionView.as_view(), name='subscription_use_promotion'),
    path('use-featured/', UseFeaturedView.as_view(), name='subscription_use_featured'),
]
