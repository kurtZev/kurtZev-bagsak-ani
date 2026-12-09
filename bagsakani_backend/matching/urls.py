from django.urls import path

from . import views

urlpatterns = [
    path('needs/', views.NeedListCreateView.as_view(), name='matching_needs'),
    path('needs/<int:pk>/', views.NeedDetailView.as_view(), name='matching_need_detail'),
    path('needs/<int:id>/decide/', views.NeedDecideView.as_view(), name='matching_need_decide'),
    path('needs/<int:id>/cancel/', views.NeedCancelView.as_view(), name='matching_need_cancel'),
    path('offers/', views.SellerOfferListView.as_view(), name='matching_offers'),
    path('offers/<int:id>/accept/', views.OfferAcceptView.as_view(), name='matching_offer_accept'),
    path('offers/<int:id>/decline/', views.OfferDeclineView.as_view(), name='matching_offer_decline'),
    path('demand/', views.DemandNearMeView.as_view(), name='matching_demand'),
    path('products/<int:id>/where-to-sell/', views.WhereToSellView.as_view(), name='matching_where_to_sell'),
]
