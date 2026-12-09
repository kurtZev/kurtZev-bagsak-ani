from django.contrib import admin

from .models import Commodity


@admin.register(Commodity)
class CommodityAdmin(admin.ModelAdmin):
    list_display = ('name_en', 'name_fil', 'sector', 'group', 'default_unit', 'shelf_life_hours', 'sale_rule', 'is_active')
    list_filter = ('sector', 'group', 'sale_rule', 'is_active')
    search_fields = ('code', 'name_en', 'name_fil', 'name_hil')
    filter_horizontal = ('substitutes',)
