from django.contrib import admin, messages
from django.core.management import call_command

from .models import FetchRun, PriceCeiling, PriceObservation


@admin.register(PriceObservation)
class PriceObservationAdmin(admin.ModelAdmin):
    list_display = ('date', 'feed', 'level', 'market', 'commodity', 'raw_name', 'price_low', 'price_high', 'prevailing',
                    'unit')
    list_filter = ('source', 'feed', 'level', 'price_type', 'commodity__sector')
    search_fields = ('raw_name', 'market', 'commodity__name_en', 'commodity__code', 'region_code', 'province_code',
                     'municipality_code')
    date_hierarchy = 'date'


@admin.register(PriceCeiling)
class PriceCeilingAdmin(admin.ModelAdmin):
    list_display = ('commodity', 'kind', 'max_price', 'unit', 'area_name', 'area_code', 'valid_from', 'valid_to')
    list_filter = ('kind',)
    autocomplete_fields = ('commodity',)
    readonly_fields = ('created_by', 'created_at')

    def save_model(self, request, obj, form, change):
        if not obj.created_by_id:
            obj.created_by = request.user
        super().save_model(request, obj, form, change)


@admin.register(FetchRun)
class FetchRunAdmin(admin.ModelAdmin):
    list_display = ('started_at', 'feed', 'ok', 'report_date', 'rows', 'matched', 'message')
    list_filter = ('feed', 'ok')
    readonly_fields = [f.name for f in FetchRun._meta.fields]
    actions = ['fetch_prices_now']

    @admin.action(description='Fetch DA / PSA prices now')
    def fetch_prices_now(self, request, queryset):
        try:
            call_command('fetch_prices')
            self.message_user(request, 'Fetched latest DA / PSA prices.', messages.SUCCESS)
        except Exception as exc:
            self.message_user(request, f'Fetch failed: {exc}', messages.ERROR)
