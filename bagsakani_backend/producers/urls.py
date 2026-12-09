from django.urls import path

from . import views

urlpatterns = [
    path('municipalities/', views.MunicipalityListView.as_view(), name='producers_municipalities'),
    path('verification/', views.MyVerificationView.as_view(), name='producers_my_verification'),
    path('status/', views.VerificationStatusView.as_view(), name='producers_status'),
    path('how-to-register/', views.HowToRegisterView.as_view(), name='producers_how_to_register'),
]
