"""/ops/producers/ : BagsakAni super admin backup for producer verification."""
from django.urls import path

from .portal import views

app_name = 'producers_ops'

urlpatterns = [
    path('', views.ops_queue, name='queue'),
    path('case/<int:pk>/', views.ops_detail, name='detail'),
    path('case/<int:pk>/act/', views.ops_act, name='act'),
    path('case/<int:pk>/file/<str:kind>/', views.ops_file, name='file'),
    path('official-list/', views.ops_registry, name='registry'),
    path('producers/', views.ops_producers, name='producers'),
    path('prices/', views.ops_prices, name='prices'),
    path('summary/', views.ops_dashboard, name='dashboard'),
    path('ranking/', views.ops_ranking, name='ranking'),
    path('assisted/', views.ops_assisted, name='assisted'),
    path('towns/', views.ops_municipalities, name='municipalities'),
    path('staff/', views.ops_staff, name='staff'),
    path('settings/', views.ops_settings, name='settings'),
]
