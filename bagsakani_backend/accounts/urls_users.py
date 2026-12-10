from django.urls import path

from .guides import GuidesView
from .views import (
    AccountDeleteView,
    BuyerLocationUpdateView,
    FollowersListView,
    FollowingListView,
    FollowStatusView,
    FollowView,
    UserProfileView,
)

urlpatterns = [
    path('me/', UserProfileView.as_view(), name='user_me'),
    path('me/delete/', AccountDeleteView.as_view(), name='user_me_delete'),
    path('me/guides/', GuidesView.as_view(), name='user_me_guides'),
    path('location/', BuyerLocationUpdateView.as_view(), name='buyer_location_update'),

    # Followers & following (any account; a shop is followed via its owner)
    path('<int:user_id>/follow/', FollowView.as_view(), name='user_follow'),
    path('<int:user_id>/follow-status/', FollowStatusView.as_view(), name='user_follow_status'),
    path('<int:user_id>/followers/', FollowersListView.as_view(), name='user_followers'),
    path('<int:user_id>/following/', FollowingListView.as_view(), name='user_following'),
]
