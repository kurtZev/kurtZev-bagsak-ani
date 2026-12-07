from django.urls import path

from . import views

urlpatterns = [
    path('', views.SellerStatementListView.as_view(), name='statement_list'),
    path('current/', views.SellerCurrentWeekView.as_view(), name='statement_current_week'),
    path('summary/', views.SellerSummaryView.as_view(), name='statement_summary'),
    path('pdf/', views.StatementPdfDownloadView.as_view(), name='statement_pdf_download'),
    path('<int:id>/', views.SellerStatementDetailView.as_view(), name='statement_detail'),
    path('<int:id>/pdf/', views.SellerStatementPdfView.as_view(), name='statement_pdf'),
    path('<int:id>/pdf-link/', views.StatementPdfLinkView.as_view(), name='statement_pdf_link'),
]
