from django.urls import path

from . import views

urlpatterns = [
    path('holds/', views.HoldListCreateView.as_view(), name='reservations_holds'),
    path('holds/<int:id>/cancel/', views.HoldCancelView.as_view(), name='reservations_hold_cancel'),
    path('holds/<int:id>/checkout/', views.HoldCheckoutView.as_view(), name='reservations_hold_checkout'),
    path('seller/holds/', views.SellerHoldListView.as_view(), name='reservations_seller_holds'),
    path('seller/holds/<int:id>/picked-up/', views.SellerHoldPickedUpView.as_view(), name='reservations_hold_picked_up'),
    path('seller/holds/<int:id>/no-show/', views.SellerHoldNoShowView.as_view(), name='reservations_hold_no_show'),
    path('preorders/', views.PreOrderListCreateView.as_view(), name='reservations_preorders'),
    path('preorders/<int:id>/pay/', views.PreOrderPayView.as_view(), name='reservations_preorder_pay'),
    path('preorders/<int:id>/cancel/', views.PreOrderCancelView.as_view(), name='reservations_preorder_cancel'),
    path('preorders/<int:id>/verify-deposit/', views.PreOrderVerifyDepositView.as_view(),
         name='reservations_preorder_verify'),
    path('seller/preorders/', views.SellerPreOrderListView.as_view(), name='reservations_seller_preorders'),
    path('harvest/<int:product_id>/confirm/', views.HarvestConfirmView.as_view(), name='reservations_harvest_confirm'),
    path('harvest/<int:product_id>/fail/', views.HarvestFailView.as_view(), name='reservations_harvest_fail'),
]
