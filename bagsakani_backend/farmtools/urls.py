from django.urls import path

from . import views

urlpatterns = [
    path('stock/<int:product_id>/', views.StockView.as_view(), name='farm-stock'),
    path('walk-in/', views.WalkInListView.as_view(), name='farm-walk-in'),
    path('walk-in/<int:pk>/', views.WalkInDetailView.as_view(), name='farm-walk-in-detail'),
    path('expenses/', views.ExpenseListView.as_view(), name='farm-expenses'),
    path('expenses/<int:pk>/', views.ExpenseDetailView.as_view(), name='farm-expense-detail'),
    path('money-book/', views.MoneyBookView.as_view(), name='farm-money-book'),
]
