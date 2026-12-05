from django.urls import path

from .views import (
    SalesReportDownloadView,
    SalesReportLinkView,
    SalesReportView,
    SalesSummaryView,
    StoreAnalyticsView,
)

urlpatterns = [
    path('sales-summary/', SalesSummaryView.as_view(), name='analytics_sales_summary'),
    path('store/', StoreAnalyticsView.as_view(), name='analytics_store'),
    path('sales-report/', SalesReportView.as_view(), name='analytics_sales_report'),
    path('sales-report/link/', SalesReportLinkView.as_view(), name='analytics_sales_report_link'),
    path('sales-report/download/', SalesReportDownloadView.as_view(), name='analytics_sales_report_download'),
]
