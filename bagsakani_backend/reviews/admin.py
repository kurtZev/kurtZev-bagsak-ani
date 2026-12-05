from django.contrib import admin

from .models import Review, ReviewPhoto


class ReviewPhotoInline(admin.TabularInline):
    model = ReviewPhoto
    extra = 0
    fields = ('image', 'created_at')
    readonly_fields = ('created_at',)


@admin.register(Review)
class ReviewAdmin(admin.ModelAdmin):
    list_display = ('id', 'get_shop_name', 'get_buyer_email', 'rating', 'get_order_number', 'created_at')
    list_filter = ('rating', 'created_at')
    search_fields = ('seller__shop_name', 'buyer__email', 'order__order_number', 'review_text')
    ordering = ('-created_at',)
    readonly_fields = ('created_at', 'updated_at')
    inlines = [ReviewPhotoInline]

    @admin.display(description='Shop', ordering='seller__shop_name')
    def get_shop_name(self, obj):
        return obj.seller.shop_name

    @admin.display(description='Buyer', ordering='buyer__email')
    def get_buyer_email(self, obj):
        return obj.buyer.email

    @admin.display(description='Order', ordering='order__order_number')
    def get_order_number(self, obj):
        return obj.order.order_number


@admin.register(ReviewPhoto)
class ReviewPhotoAdmin(admin.ModelAdmin):
    list_display = ('id', 'review', 'image', 'created_at')
    readonly_fields = ('created_at',)
