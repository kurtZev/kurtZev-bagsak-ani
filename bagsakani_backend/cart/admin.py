from django.contrib import admin
from .models import Cart, CartItem


class CartItemInline(admin.TabularInline):
    model = CartItem
    extra = 0
    raw_id_fields = ('product',)
    readonly_fields = ('unit_price', 'subtotal', 'created_at', 'updated_at')


@admin.register(Cart)
class CartAdmin(admin.ModelAdmin):
    list_display = ('id', 'user', 'total_items', 'total_unique_items', 'subtotal', 'created_at', 'updated_at')
    search_fields = ('user__email', 'user__name')
    readonly_fields = ('created_at', 'updated_at', 'total_items', 'total_unique_items', 'subtotal')
    inlines = [CartItemInline]


@admin.register(CartItem)
class CartItemAdmin(admin.ModelAdmin):
    list_display = ('id', 'cart', 'product', 'quantity', 'unit_price', 'subtotal', 'created_at')
    search_fields = ('cart__user__email', 'product__name')
    raw_id_fields = ('cart', 'product')
    readonly_fields = ('created_at', 'updated_at', 'unit_price', 'subtotal')
