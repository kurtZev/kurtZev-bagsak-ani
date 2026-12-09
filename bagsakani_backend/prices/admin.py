from django.contrib import admin

from .models import FetchRun, PriceCeiling, PriceObservation


@admin.register(PriceObservation)
class PriceObservationAdmin(admin.ModelAdmin):
    list_display = ('date', 'source', 'commodity', 'raw_name', 'market', 'price_low', 'price_high', 'prevailing', 'unit')
    list_filter = ('source', 'date', 'commodity__sector')
    search_fields = ('raw_name', 'market', 'commodity__name_en', 'commodity__code')
    date_hierarchy = 'date'


@admin.register(PriceCeiling)
class PriceCeilingAdmin(admin.ModelAdmin):
    list_display = ('commodity', 'kind', 'max_price', 'unit', 'area', 'valid_from', 'valid_to')
    list_filter = ('kind',)
    autocomplete_fields = ('commodity',)
    readonly_fields = ('created_by', 'created_at')

    def save_model(self, request, obj, form, change):
        if not obj.created_by_id:
            obj.created_by = request.user
        super().save_model(request, obj, form, change)


@admin.register(FetchRun)
class FetchRunAdmin(admin.ModelAdmin):
    list_display = ('started_at', 'source', 'ok', 'report_date', 'rows', 'matched', 'message')
    list_filter = ('source', 'ok')
    readonly_fields = [f.name for f in FetchRun._meta.fields]
