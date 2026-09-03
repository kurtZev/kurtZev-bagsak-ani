from django.contrib import admin
from .models import PaymentMethod


@admin.register(PaymentMethod)
class PaymentMethodAdmin(admin.ModelAdmin):
    list_display = ('id', 'user', 'provider', 'payment_type', 'display_name', 'last_four', 'is_default', 'created_at')
    list_filter = ('payment_type', 'provider', 'is_default', 'created_at')
    search_fields = ('user__email', 'user__name', 'provider', 'display_name', 'last_four')
    readonly_fields = ('created_at', 'updated_at')
    ordering = ('-is_default', '-created_at')
