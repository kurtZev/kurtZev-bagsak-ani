"""/mao/ : agriculture office portal (MAO: one town, PAO: one province, DA: one region)."""
from django.contrib.auth import views as auth_views
from django.urls import include, path

from .portal import views

portal_patterns = ([
    path('login/', views.PortalLoginView.as_view(), name='login'),
    path('logout/', auth_views.LogoutView.as_view(next_page='producers_portal:login'), name='logout'),
    path('set-password/<uidb64>/<token>/', views.PortalSetPasswordView.as_view(), name='set_password'),
    path('official-list-template.csv', views.registry_template, name='registry_template'),
    path('local-prices-template.csv', views.prices_template, name='prices_template'),
], 'producers_portal')

mao_patterns = ([
    path('', views.mao_queue, name='queue'),
    path('case/<int:pk>/', views.mao_detail, name='detail'),
    path('case/<int:pk>/act/', views.mao_act, name='act'),
    path('case/<int:pk>/file/<str:kind>/', views.mao_file, name='file'),
    path('official-list/', views.mao_registry, name='registry'),
    path('producers/', views.mao_producers, name='producers'),
    path('prices/', views.mao_prices, name='prices'),
    path('summary/', views.mao_dashboard, name='dashboard'),
    path('ranking/', views.mao_ranking, name='ranking'),
    path('assisted/', views.mao_assisted, name='assisted'),
], 'producers_mao')

urlpatterns = [
    path('', include(portal_patterns)),
    path('', include(mao_patterns)),
]
