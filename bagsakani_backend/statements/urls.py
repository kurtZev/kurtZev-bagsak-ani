from django.urls import path

from . import views

urlpatterns = [
    path('', views.SellerStatementListView.as_view(), name='statement_list'),
    path('current/', views.SellerCurrentWeekView.as_view(), name='statement_current_week'),
    path('pdf/', views.StatementPdfDownloadView.as_view(), name='statement_pdf_download'),
    path('sales-record/', views.SalesRecordView.as_view(), name='sales_record'),
    path('sales-record/pdf/', views.SalesRecordPdfView.as_view(), name='sales_record_pdf'),
    path('<int:id>/', views.SellerStatementDetailView.as_view(), name='statement_detail'),
    path('<int:id>/pdf/', views.SellerStatementPdfView.as_view(), name='statement_pdf'),
    path('<int:id>/pdf-link/', views.StatementPdfLinkView.as_view(), name='statement_pdf_link'),
]
