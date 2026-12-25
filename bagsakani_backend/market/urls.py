from django.urls import path

from . import views, views_women

urlpatterns = [
    path('rules/', views.MarketRulesView.as_view(), name='market_rules'),
    path('women/', views_women.WomenLinkView.as_view(), name='market_women_link'),
    path('delivery-options/', views_women.DeliveryOptionsView.as_view(), name='market_delivery_options'),
    path('delivery-seat/', views_women.DeliverySeatView.as_view(), name='market_delivery_seat'),
    path('farmer-deliveries/', views_women.FarmerDeliveryListView.as_view(), name='market_farmer_deliveries'),
    path('commission-preview/', views.CommissionPreviewView.as_view(), name='market_commission_preview'),
    path('suki/', views.SukiStatusView.as_view(), name='market_suki_status'),
    path('buyer-profile/', views.BuyerProfileView.as_view(), name='market_buyer_profile'),
    path('recommended/', views.RecommendedProductsView.as_view(), name='market_recommended'),
    path('starter-list/', views.StarterListView.as_view(), name='market_starter_list'),
    path('starter-list/use/', views.StarterUseView.as_view(), name='market_starter_use'),
    path('balance/', views.SellerBalanceView.as_view(), name='market_balance'),
    path('trust/', views.TrustView.as_view(), name='market_trust'),
    path('orders/<int:id>/no-show/', views.SellerOrderNoShowView.as_view(), name='market_order_no_show'),
    path('tax-profile/', views.SellerTaxProfileView.as_view(), name='market_tax_profile'),
    path('withholding/quarterly/', views.QuarterlyWithholdingView.as_view(), name='market_withholding_quarterly'),
    path('pickup-points/', views.PickupPointsListView.as_view(), name='market_pickup_points'),
    path('featured-stores/', views.FeaturedStoresView.as_view(), name='market_featured_stores'),
]
