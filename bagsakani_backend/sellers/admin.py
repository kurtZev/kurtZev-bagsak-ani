from django.contrib import admin
from django.utils.translation import gettext_lazy as _
from django.utils.html import mark_safe
from .models import SellerFollow, SellerProfile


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
        'identity_verified',
        'created_at',
    )
    list_filter = ('status', 'identity_verified', 'seller_type', 'verification_doc_type', 'created_at')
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
    # identity_verified changes only through the Seller Identity
    # Verification review (approve), which also records who and when.
    readonly_fields = ('created_at', 'updated_at', 'document_preview', 'identity_verified', 'identity_verified_at')

    fieldsets = (
        (_('Application & User Info'), {
            'fields': ('user', 'seller_type', 'shop_name', 'owner_name', 'produce_type', 'status')
        }),
        (_('Contact & Location Details'), {
            'fields': (
                'phone', 'address', 'latitude', 'longitude',
                'opening_time', 'closing_time', 'description', 'shop_image',
            )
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
        (_('Seller Identity Verification'), {
            'fields': ('identity_verified', 'identity_verified_at')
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
        if not obj.verification_document:
            return mark_safe('<span style="color: #999;">No document uploaded</span>')
        # Signed URL from the private bucket; expires after
        # SUPABASE_VERIFICATION_URL_EXPIRE_SECONDS, so it's only ever
        # rendered on this admin-only page and never persisted.
        url = obj.verification_document.url
        if obj.verification_document.name.lower().endswith('.pdf'):
            return mark_safe(f'<a href="{url}" target="_blank">Open PDF document</a>')
        return mark_safe(
            f'<a href="{url}" target="_blank">'
            f'<img src="{url}" style="max-height: 250px; max-width: 400px; border-radius: 8px; border: 1px solid #ccc;" />'
            f'</a><br/><small style="color: #666;">Click image to open in full size</small>'
        )

    @admin.display(description='Doc Photo')
    def document_thumbnail(self, obj):
        if not obj.verification_document:
            return '-'
        if obj.verification_document.name.lower().endswith('.pdf'):
            return mark_safe(f'<a href="{obj.verification_document.url}" target="_blank">PDF</a>')
        return mark_safe(
            f'<a href="{obj.verification_document.url}" target="_blank">'
            f'<img src="{obj.verification_document.url}" style="height: 36px; width: 36px; object-fit: cover; border-radius: 4px;" />'
            f'</a>'
        )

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


@admin.register(SellerFollow)
class SellerFollowAdmin(admin.ModelAdmin):
    """
    Read-only view of who follows which shop. The follower count shown to
    buyers is always COUNT of these rows, so there is nothing else to edit.
    """
    list_display = ('id', 'get_shop_name', 'get_follower_email', 'created_at')
    list_filter = ('created_at',)
    search_fields = ('seller__shop_name', 'follower__email')
    ordering = ('-created_at',)
    readonly_fields = ('created_at',)
    autocomplete_fields = ()

    def get_queryset(self, request):
        return super().get_queryset(request).select_related('seller', 'follower')

    @admin.display(description=_('Shop'), ordering='seller__shop_name')
    def get_shop_name(self, obj):
        return obj.seller.shop_name

    @admin.display(description=_('Follower'), ordering='follower__email')
    def get_follower_email(self, obj):
        return obj.follower.email


from .models import SellerLocation  # noqa: E402


@admin.register(SellerLocation)
class SellerLocationAdmin(admin.ModelAdmin):
    """Premium sellers' additional farms / pickup points (seller data only)."""
    list_display = ('name', 'seller', 'location_type', 'address', 'latitude', 'longitude', 'updated_at')
    list_filter = ('location_type',)
    search_fields = ('name', 'seller__shop_name', 'address')
    raw_id_fields = ('seller',)
