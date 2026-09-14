from django.urls import path
from .views import (
    ProductListCreateView,
    ProductDetailView,
    SellerMyProductsView,
    ProductSearchLogView,
    ProductFavoriteView,
    ProductFavoriteListView,
    ServiceAreaListView,
    ActivateBagsakPresyoView,
    EndBagsakPresyoView,
    BagsakPresyoListView,
    ProductFreshnessCheckView,
    ProductFreshnessScanView,
)

urlpatterns = [
    path('', ProductListCreateView.as_view(), name='product_list_create'),
    path('service-area/', ServiceAreaListView.as_view(), name='product_service_area'),
    path('mine/', SellerMyProductsView.as_view(), name='products_mine'),
    path('search-log/', ProductSearchLogView.as_view(), name='product_search_log'),
    path('favorites/', ProductFavoriteListView.as_view(), name='product_favorites'),
    path('bagsak-presyo/', BagsakPresyoListView.as_view(), name='bagsak_presyo_list'),
    path('freshness-scan/', ProductFreshnessScanView.as_view(), name='product_freshness_scan'),
    path('<int:id>/', ProductDetailView.as_view(), name='product_detail'),
    path('<int:id>/favorite/', ProductFavoriteView.as_view(), name='product_favorite'),
    path('<int:id>/activate-bagsak-presyo/', ActivateBagsakPresyoView.as_view(), name='activate_bagsak_presyo'),
    path('<int:id>/end-bagsak-presyo/', EndBagsakPresyoView.as_view(), name='end_bagsak_presyo'),
    path('<int:id>/freshness-check/', ProductFreshnessCheckView.as_view(), name='product_freshness_check'),
]
