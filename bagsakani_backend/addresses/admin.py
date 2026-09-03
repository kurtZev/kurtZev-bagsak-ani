from django.contrib import admin
from .models import Address


@admin.register(Address)
class AddressAdmin(admin.ModelAdmin):
    list_display = ('id', 'user', 'full_name', 'phone', 'city', 'province', 'is_default', 'created_at')
    list_filter = ('is_default', 'province', 'city', 'created_at')
    search_fields = ('user__email', 'user__name', 'full_name', 'phone', 'street', 'barangay', 'city', 'province')
    readonly_fields = ('created_at', 'updated_at')
