from django.contrib import admin
from django.utils.translation import gettext_lazy as _
from .models import SellerSubscription


@admin.register(SellerSubscription)
class SellerSubscriptionAdmin(admin.ModelAdmin):
    list_display = (
        'get_user_email',
        'plan_name',
        'price',
        'status',
        'seller_badge',
        'promotions_used',
        'featured_products_used',
        'start_date',
        'end_date',
    )
    list_filter = ('plan_id', 'status', 'start_date')
    search_fields = ('user__email', 'user__name', 'plan_name')
    ordering = ('-created_at',)

    fieldsets = (
        (_('User & Plan'), {
            'fields': ('user', 'plan_id', 'plan_name', 'price', 'status')
        }),
        (_('Billing & Cycle Dates'), {
            'fields': ('start_date', 'end_date', 'usage_period_start')
        }),
        (_('Monthly Credit Usage'), {
            'fields': ('promotions_used', 'featured_products_used')
        }),
        (_('Timestamps'), {
            'fields': ('created_at', 'updated_at')
        }),
    )
    readonly_fields = ('created_at', 'updated_at')

    @admin.display(description='User Email', ordering='user__email')
    def get_user_email(self, obj):
        return obj.user.email
