"""
URL configuration for BagSakAni backend project (config).

The `urlpatterns` list routes URLs to views. For more information please see:
    https://docs.djangoproject.com/en/6.1/topics/http/urls/
"""

from django.contrib import admin
from django.urls import path, include
from django.conf import settings
from django.conf.urls.static import static

from config.cron import run_cron
from config.health import healthz
from config.throttling import rate_limit_admin_login
from statements import views as statements_views

# The admin login form is plain Django, outside DRF throttling.
admin.site.login = rate_limit_admin_login(admin.site.login)

urlpatterns = [
    path('healthz', healthz, name='healthz'),
    path('internal/cron/<slug:job>/', run_cron, name='internal-cron'),
    path('admin/', admin.site.urls),
    path('api/auth/', include('accounts.urls_auth')),
    path('api/users/', include('accounts.urls_users')),
    path('api/sellers/', include('sellers.urls')),
    path('api/seller/', include('sellers.urls')),
    path('api/admin/sellers/', include('sellers.urls_admin')),
    path('api/seller-verification/', include('seller_verification.urls')),
    path('api/categories/', include('products.urls_categories')),
    path('api/catalog/', include('catalog.urls')),
    path('api/prices/', include('prices.urls')),
    path('api/products/', include('products.urls')),
    path('api/cart/', include('cart.urls')),
    path('api/addresses/', include('addresses.urls')),
    path('api/payment-methods/', include('payments.urls')),
    path('api/orders/', include('orders.urls')),
    path('api/subscriptions/', include('subscriptions.urls')),
    path('api/admin/subscriptions/', include('subscriptions.urls_admin')),
    path('api/notifications/', include('notifications.urls')),
    path('api/chat/', include('chat.urls')),
    path('api/reviews/', include('reviews.urls')),
    path('api/analytics/', include('analytics.urls')),
    path('api/knowledge-base/', include('knowledge_base.urls')),
    path('api/ai/', include('assistant.urls')),
    path('api/seller-agreement/', include('agreements.urls')),
    path('api/statements/', include('statements.urls')),
    path('verify/', statements_views.sales_record_verify, name='sales_record_verify'),
    path('api/admin/statements/', include('statements.urls_admin')),
    path('api/producers/', include('producers.urls')),
    path('mao/', include('producers.urls_mao')),
    path('ops/producers/', include('producers.urls_ops')),
    path('api/market/', include('market.urls')),
    path('api/matching/', include('matching.urls')),
    path('api/reservations/', include('reservations.urls')),
    path('api/delivery/', include('delivery_link.urls')),
    path('api/admin/orders/', include('delivery_link.urls_admin')),
    path('api/payments/', include('escrow.urls')),
    path('api/farm/', include('farmtools.urls')),
    path('api/smartpath-income/', include('smartpath_income.urls')),
    path('api/managed/', include('managed.urls')),
]

# Serve media and static files during development
if settings.DEBUG:
    urlpatterns += static(settings.MEDIA_URL, document_root=settings.MEDIA_ROOT)
    urlpatterns += static(settings.STATIC_URL, document_root=settings.STATIC_ROOT)
