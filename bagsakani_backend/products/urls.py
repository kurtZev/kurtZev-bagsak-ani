from django.urls import path
from .views import (
    ProductListCreateView,
    ProductDetailView,
    SellerMyProductsView,
)

urlpatterns = [
    path('', ProductListCreateView.as_view(), name='product_list_create'),
    path('mine/', SellerMyProductsView.as_view(), name='products_mine'),
    path('<int:id>/', ProductDetailView.as_view(), name='product_detail'),
]
