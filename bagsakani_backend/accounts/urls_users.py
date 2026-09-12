from django.urls import path
from .views import UserProfileView, BuyerLocationUpdateView

urlpatterns = [
    path('me/', UserProfileView.as_view(), name='user_me'),
    path('location/', BuyerLocationUpdateView.as_view(), name='buyer_location_update'),
]
