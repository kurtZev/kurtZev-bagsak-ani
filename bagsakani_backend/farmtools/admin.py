"""Read-only in Admin: only the farmer changes his own records (in the app)."""
from django.contrib import admin

from .models import Expense, StockChange, WalkInLine, WalkInSale


class _ReadOnly(admin.ModelAdmin):
    def has_add_permission(self, request, obj=None):
        return False

    def has_change_permission(self, request, obj=None):
        return False

    def has_delete_permission(self, request, obj=None):
        return False


class WalkInLineInline(admin.TabularInline):
    model = WalkInLine
    extra = 0
    can_delete = False
    readonly_fields = ['product_name', 'variant_label', 'quantity', 'unit', 'unit_price', 'line_total']
    fields = readonly_fields

    def has_add_permission(self, request, obj=None):
        return False

    def has_change_permission(self, request, obj=None):
        return False


@admin.register(WalkInSale)
class WalkInSaleAdmin(_ReadOnly):
    list_display = ['number', 'seller', 'total', 'buyer_name', 'sold_at']
    search_fields = ['number', 'seller__shop_name', 'buyer_name']
    list_select_related = ['seller']
    inlines = [WalkInLineInline]


@admin.register(StockChange)
class StockChangeAdmin(_ReadOnly):
    list_display = ['at', 'seller', 'product_name', 'variant_label', 'change', 'after', 'reason', 'note']
    list_filter = ['reason']
    search_fields = ['product_name', 'seller__shop_name', 'note']
    list_select_related = ['seller']


@admin.register(Expense)
class ExpenseAdmin(_ReadOnly):
    list_display = ['spent_on', 'seller', 'category', 'amount', 'note']
    list_filter = ['category']
    search_fields = ['seller__shop_name', 'note']
    list_select_related = ['seller']
