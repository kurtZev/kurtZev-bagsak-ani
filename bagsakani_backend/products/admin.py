from django.conf import settings
from django.contrib import admin
from django.utils.translation import gettext_lazy as _
from .models import Category, Product, ProductImage, ProductPriceChange, ProductVariant


class ProductVariantInline(admin.TabularInline):
    model = ProductVariant
    extra = 0
    fields = ('color', 'size', 'stock', 'price', 'is_active')


class ProductImageInline(admin.TabularInline):
    model = ProductImage
    extra = 0
    fields = ('image', 'is_primary', 'display_order', 'created_at')
    readonly_fields = ('created_at',)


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
        'is_bagsak_presyo',
        'bagsak_is_active',
        'bagsak_price',
        'bagsak_discount_percentage',
        'quantity',
        'unit',
        'is_available',
        'created_at',
    )
    list_filter = (
        'is_bagsak_presyo',
        'bagsak_is_active',
        'is_available',
        'category',
        'municipality',
        'created_at',
    )
    search_fields = ('name', 'description', 'seller__shop_name', 'category__name', 'municipality')
    ordering = ('-created_at',)
    readonly_fields = (
        'created_at', 'updated_at', 'bagsak_discount_percentage', 'bagsak_started_at',
        # AI freshness verification is only ever set by the freshness-check flow.
        'freshness_status', 'ai_verified', 'freshness_score', 'ai_confidence', 'ai_verified_at',
        'ai_verification_expires_at', 'ai_model_version', 'ai_image_reference', 'freshness_scanned_at',
    )
    inlines = [ProductImageInline, ProductVariantInline]

    def get_fieldsets(self, request, obj=None):
        # The AI freshness check is off (owner 2026-12-09): hide its section.
        sets = super().get_fieldsets(request, obj)
        if settings.AI_FRESHNESS_ENABLED:
            return sets
        return [(name, opts) for name, opts in sets if 'freshness_score' not in opts.get('fields', ())]

    fieldsets = (
        (None, {
            'fields': (
                'seller',
                'category',
                'commodity',
                'name',
                'description',
                'condition_note',
                'price',
                'quantity',
                'unit',
                'image',
                'is_available',
                'available_for_delivery',
                'harvest_date',
            )
        }),
        (_('Geographic Location (4th District)'), {
            'fields': (
                'municipality',
                'district',
                'barangay',
                'city',
                'province',
                'location_name',
                'latitude',
                'longitude',
            )
        }),
        (_('🔥 Bagsak Presyo (Overflowing Supply Alert)'), {
            'classes': ('collapse',),
            'fields': (
                'is_bagsak_presyo',
                'bagsak_is_active',
                'original_price',
                'bagsak_price',
                'bagsak_discount_percentage',
                'bagsak_quantity',
                'bagsak_reason',
                'bagsak_started_at',
                'bagsak_expires_at',
            )
        }),
        (_('AI Visual Freshness Assessment'), {
            'classes': ('collapse',),
            'fields': (
                'freshness_status',
                'ai_verified',
                'freshness_score',
                'ai_confidence',
                'ai_verified_at',
                'ai_verification_expires_at',
                'ai_model_version',
                'ai_image_reference',
                'freshness_scanned_at',
            )
        }),
        (_('Timestamps'), {
            'classes': ('collapse',),
            'fields': ('created_at', 'updated_at'),
        }),
    )

    @admin.display(description='Seller Shop', ordering='seller__shop_name')
    def get_shop_name(self, obj):
        return obj.seller.shop_name


from .models import ProductPromotion, ScheduledSale  # noqa: E402


@admin.register(ProductPromotion)
class ProductPromotionAdmin(admin.ModelAdmin):
    """Promote / Feature placements (the Pro credit ledger)."""
    list_display = ('product', 'seller', 'kind', 'starts_at', 'ends_at', 'cancelled_at', 'created_at')
    list_filter = ('kind',)
    search_fields = ('product__name', 'seller__shop_name')
    raw_id_fields = ('product', 'seller')


@admin.register(ScheduledSale)
class ScheduledSaleAdmin(admin.ModelAdmin):
    list_display = ('product', 'seller', 'sale_price', 'starts_at', 'ends_at', 'status', 'buyers_notified_at')
    list_filter = ('status',)
    search_fields = ('product__name', 'seller__shop_name')
    raw_id_fields = ('product', 'seller')


@admin.register(ProductPriceChange)
class ProductPriceChangeAdmin(admin.ModelAdmin):
    """Price history; 'Flagged' = a rise of more than 30% in 24 h or more than 5 changes in a day (never blocked)."""
    list_display = ('product', 'kind', 'label', 'old_price', 'new_price', 'changed_by', 'changed_at', 'flagged',
                    'flag_reason')
    list_filter = ('flagged', 'kind')
    search_fields = ('product__name', 'product__seller__shop_name')
    raw_id_fields = ('product', 'changed_by')

    def has_add_permission(self, request):
        return False

    def has_change_permission(self, request, obj=None):
        return False
