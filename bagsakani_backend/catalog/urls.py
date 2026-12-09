from django.urls import path

from .views import CommodityListView, UnitListView

urlpatterns = [
    path('commodities/', CommodityListView.as_view(), name='catalog-commodities'),
    path('units/', UnitListView.as_view(), name='catalog-units'),
]
