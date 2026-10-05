from django.urls import path
from .views import AccountDeleteView, UserProfileView, BuyerLocationUpdateView

urlpatterns = [
    path('me/', UserProfileView.as_view(), name='user_me'),
    path('me/delete/', AccountDeleteView.as_view(), name='user_me_delete'),
    path('location/', BuyerLocationUpdateView.as_view(), name='buyer_location_update'),
]
