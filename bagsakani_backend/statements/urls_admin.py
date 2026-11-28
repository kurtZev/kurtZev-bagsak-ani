from django.urls import path

from . import views

urlpatterns = [
    path('', views.AdminStatementListView.as_view(), name='admin_statement_list'),
    path('summary/', views.AdminStatementSummaryView.as_view(), name='admin_statement_summary'),
    path('export/', views.AdminStatementExportView.as_view(), name='admin_statement_export'),
    path('generate/', views.AdminGenerateView.as_view(), name='admin_statement_generate'),
    path('runs/', views.AdminGenerationRunListView.as_view(), name='admin_statement_runs'),
    path('adjustments/', views.AdminAdjustmentListCreateView.as_view(), name='admin_statement_adjustments'),
    path('audit-log/', views.AdminAuditLogView.as_view(), name='admin_statement_audit_log'),
    path('<int:id>/', views.AdminStatementDetailView.as_view(), name='admin_statement_detail'),
    path('<int:id>/pdf/', views.AdminStatementPdfView.as_view(), name='admin_statement_pdf'),
    path('<int:id>/mark-paid/', views.AdminMarkPaidView.as_view(), name='admin_statement_mark_paid'),
    path('<int:id>/revert-payment/', views.AdminRevertPaymentView.as_view(), name='admin_statement_revert_payment'),
]
