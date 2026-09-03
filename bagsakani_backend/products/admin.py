from django.contrib import admin
from django.utils.translation import gettext_lazy as _
from .models import Category, Product


@admin.register(Category)
class CategoryAdmin(admin.ModelAdmin):
    list_display = ('name', 'is_active', 'created_at', 'updated_at')
    list_filter = ('is_active', 'created_at')
    search_fields = ('name', 'description')
    ordering = ('name',)
    readonly_fields = ('created_at', 'updated_at')


@admin.register(Product)
class ProductAdmin(admin.ModelAdmin):
    list_display = (
        'name',
        'get_shop_name',
        'category',
        'price',
        'quantity',
        'unit',
        'is_available',
        'created_at',
    )
    list_filter = ('is_available', 'category', 'created_at')
    search_fields = ('name', 'description', 'seller__shop_name', 'category__name')
    ordering = ('-created_at',)
    readonly_fields = ('created_at', 'updated_at')

    @admin.display(description='Seller Shop', ordering='seller__shop_name')
    def get_shop_name(self, obj):
        return obj.seller.shop_name
