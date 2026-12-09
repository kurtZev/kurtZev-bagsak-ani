from django.contrib import admin

from .models import BuyerProfile, MarketSettings, ReliabilityEvent, SellerBalanceEntry, StarterItem


@admin.register(MarketSettings)
class MarketSettingsAdmin(admin.ModelAdmin):
    fieldsets = (
        ('Money', {'fields': ('seller_commission_percent', 'rider_commission_percent')}),
        ('Reservations', {'fields': ('hold_default_minutes', 'hold_max_hours', 'no_show_limit',
                                     'preorder_deposit_percent', 'buyer_cancel_forfeit_hours')}),
        ('Matching', {'fields': ('offer_response_minutes', 'max_sellers_per_need', 'seller_reach_km',
                                 'open_rider_reach_km', 'demand_radius_km')}),
        ('Matching score weights', {'fields': ('weight_distance', 'weight_fills_all', 'weight_reliability',
                                               'weight_freshness', 'weight_price', 'weight_fair_share')}),
    )

    def has_add_permission(self, request):
        return not MarketSettings.objects.exists()

    def has_delete_permission(self, request, obj=None):
        return False


@admin.register(BuyerProfile)
class BuyerProfileAdmin(admin.ModelAdmin):
    list_display = ('user', 'buyer_type', 'business_name', 'municipality', 'no_show_count')
    list_filter = ('buyer_type', 'municipality')
    search_fields = ('user__email', 'user__name', 'business_name')
    raw_id_fields = ('user',)


@admin.register(StarterItem)
class StarterItemAdmin(admin.ModelAdmin):
    list_display = ('buyer_type', 'commodity', 'quantity', 'unit', 'frequency', 'sort_order')
    list_filter = ('buyer_type',)
    list_editable = ('quantity', 'unit', 'frequency', 'sort_order')


@admin.register(ReliabilityEvent)
class ReliabilityEventAdmin(admin.ModelAdmin):
    list_display = ('seller', 'kind', 'note', 'created_at')
    list_filter = ('kind',)
    raw_id_fields = ('seller',)


@admin.register(SellerBalanceEntry)
class SellerBalanceEntryAdmin(admin.ModelAdmin):
    list_display = ('seller', 'kind', 'amount', 'order', 'note', 'created_at')
    list_filter = ('kind',)
    search_fields = ('seller__shop_name', 'idempotency_key')
    raw_id_fields = ('seller', 'order', 'created_by')

    def save_model(self, request, obj, form, change):
        if not obj.created_by_id:
            obj.created_by = request.user
        if not obj.idempotency_key:
            import uuid

            obj.idempotency_key = f'staff:{uuid.uuid4().hex}'
        super().save_model(request, obj, form, change)
