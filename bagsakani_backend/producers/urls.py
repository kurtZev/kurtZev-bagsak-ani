from django.urls import path

from . import views

urlpatterns = [
    path('regions/', views.RegionListView.as_view(), name='producers_regions'),
    path('provinces/', views.ProvinceListView.as_view(), name='producers_provinces'),
    path('municipalities/', views.MunicipalityListView.as_view(), name='producers_municipalities'),
    path('barangays/', views.BarangayListView.as_view(), name='producers_barangays'),
    path('verification/', views.MyVerificationView.as_view(), name='producers_my_verification'),
    path('status/', views.VerificationStatusView.as_view(), name='producers_status'),
    path('assisted/<str:code>/', views.AssistedStoreView.as_view(), name='producers_assisted'),
    path('assisted/<str:code>/confirm/', views.AssistedStoreView.as_view(), name='producers_assisted_confirm'),
    path('how-to-register/', views.HowToRegisterView.as_view(), name='producers_how_to_register'),
]
