from django.contrib import admin
from django.utils.translation import gettext_lazy as _
from django.utils.html import mark_safe
from .models import SellerProfile


@admin.register(SellerProfile)
class SellerProfileAdmin(admin.ModelAdmin):
    """
    Admin configuration for SellerProfile model with 2-tier verification display,
    document image preview, and 1-click bulk approval & rejection actions.
    """
    list_display = (
        'shop_name',
        'seller_type',
        'owner_name',
        'verification_doc_type',
        'id_or_permit_number',
        'get_user_email',
        'phone',
        'document_thumbnail',
        'status',
        'created_at',
    )
    list_filter = ('status', 'seller_type', 'verification_doc_type', 'created_at')
    search_fields = (
        'shop_name',
        'owner_name',
        'id_or_permit_number',
        'user__email',
        'user__name',
        'phone',
        'address'
    )
    ordering = ('-created_at',)
    readonly_fields = ('created_at', 'updated_at', 'document_preview')

    fieldsets = (
        (_('Application & User Info'), {
            'fields': ('user', 'seller_type', 'shop_name', 'owner_name', 'produce_type', 'status')
        }),
        (_('Contact & Location Details'), {
            'fields': ('phone', 'address', 'description', 'shop_image')
        }),
        (_('2-Tier Verification Details'), {
            'fields': (
                'verification_doc_type',
                'id_or_permit_number',
                'verification_document',
                'document_preview',
            )
        }),
        (_('Admin Moderation Review'), {
            'fields': ('rejection_reason',)
        }),
        (_('Timestamps'), {
            'fields': ('created_at', 'updated_at')
        }),
    )

    actions = ['approve_selected_sellers', 'reject_selected_sellers']

    @admin.display(description='User Email', ordering='user__email')
    def get_user_email(self, obj):
        return obj.user.email

    @admin.display(description='Document Preview')
    def document_preview(self, obj):
        if obj.verification_document:
            return mark_safe(
                f'<a href="{obj.verification_document.url}" target="_blank">'
                f'<img src="{obj.verification_document.url}" style="max-height: 250px; max-width: 400px; border-radius: 8px; border: 1px solid #ccc;" />'
                f'</a><br/><small style="color: #666;">Click image to open in full size</small>'
            )
        return mark_safe('<span style="color: #999;">No document uploaded</span>')

    @admin.display(description='Doc Photo')
    def document_thumbnail(self, obj):
        if obj.verification_document:
            return mark_safe(
                f'<a href="{obj.verification_document.url}" target="_blank">'
                f'<img src="{obj.verification_document.url}" style="height: 36px; width: 36px; object-fit: cover; border-radius: 4px;" />'
                f'</a>'
            )
        return '-'

    @admin.action(description=_('✅ Approve selected seller applications (Promote to SELLER)'))
    def approve_selected_sellers(self, request, queryset):
        count = 0
        for profile in queryset:
            profile.approve()
            count += 1
        self.message_user(
            request,
            f"Successfully approved {count} seller application(s). User roles have been updated to SELLER."
        )

    @admin.action(description=_('❌ Reject selected seller applications'))
    def reject_selected_sellers(self, request, queryset):
        count = 0
        for profile in queryset:
            profile.reject(reason="Application could not be verified. Please ensure your ID/permit is clearly legible.")
            count += 1
        self.message_user(request, f"{count} seller application(s) marked as rejected.")
