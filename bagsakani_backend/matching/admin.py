from django.contrib import admin

from .models import MatchOffer, Need


class MatchOfferInline(admin.TabularInline):
    model = MatchOffer
    extra = 0
    fields = ('seller', 'product', 'quantity', 'need_qty', 'unit_price', 'score', 'status', 'respond_by', 'order')
    readonly_fields = fields
    can_delete = False


@admin.register(Need)
class NeedAdmin(admin.ModelAdmin):
    list_display = ('id', 'buyer', 'commodity', 'quantity', 'unit', 'needed_by', 'frequency', 'status', 'filled_qty')
    list_filter = ('status', 'frequency', 'delivery', 'commodity__sector')
    search_fields = ('buyer__email', 'buyer__name', 'commodity__name_en')
    inlines = [MatchOfferInline]
    raw_id_fields = ('buyer', 'series_root')


@admin.register(MatchOffer)
class MatchOfferAdmin(admin.ModelAdmin):
    list_display = ('id', 'need', 'seller', 'product', 'quantity', 'score', 'status', 'respond_by')
    list_filter = ('status', 'is_substitute')
    raw_id_fields = ('need', 'product', 'seller', 'order')
