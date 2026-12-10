from django.urls import path

from . import views

urlpatterns = [
    path('', views.StatusView.as_view(), name='managed_status'),
    path('start/', views.StartView.as_view(), name='managed_start'),
    path('pay/', views.PayView.as_view(), name='managed_pay'),
    path('pause/', views.PauseView.as_view(), name='managed_pause'),
    path('resume/', views.ResumeView.as_view(), name='managed_resume'),
    path('stop/', views.StopView.as_view(), name='managed_stop'),
    path('activity/', views.ActivityView.as_view(), name='managed_activity'),
    path('access/', views.AccessView.as_view(), name='managed_access'),
    path('approvals/', views.ApprovalsView.as_view(), name='managed_approvals'),
    path('approvals/<int:id>/approve/', views.DecideView.as_view(approve=True), name='managed_approve'),
    path('approvals/<int:id>/decline/', views.DecideView.as_view(approve=False), name='managed_decline'),
    path('send/', views.SendView.as_view(), name='managed_send'),
    path('staff/stores/', views.StaffStoresView.as_view(), name='managed_staff_stores'),
    path('staff/stores/<int:seller_id>/', views.StaffStoreView.as_view(), name='managed_staff_store'),
    path('staff/stores/<int:seller_id>/act/', views.StaffActView.as_view(), name='managed_staff_act'),
    path('staff/submissions/<int:id>/done/', views.StaffSubmissionDoneView.as_view(),
         name='managed_staff_submission_done'),
]
