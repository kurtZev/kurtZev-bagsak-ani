from django.urls import path

from .views import CommodityPriceView

urlpatterns = [
    path('<slug:code>/', CommodityPriceView.as_view(), name='commodity-price'),
]
