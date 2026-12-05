from django.contrib import admin
from .models import Conversation, Message


class MessageInline(admin.TabularInline):
    model = Message
    extra = 0
    readonly_fields = ('sender', 'message_type', 'content', 'image', 'is_read', 'read_at', 'created_at')
    can_delete = False


@admin.register(Conversation)
class ConversationAdmin(admin.ModelAdmin):
    list_display = ('id', 'buyer', 'farmer', 'product', 'updated_at', 'created_at')
    search_fields = ('buyer__name', 'buyer__email', 'farmer__name', 'farmer__email', 'product__name')
    list_filter = ('created_at', 'updated_at')
    inlines = [MessageInline]


@admin.register(Message)
class MessageAdmin(admin.ModelAdmin):
    list_display = ('id', 'conversation', 'sender', 'message_type', 'is_read', 'read_at', 'created_at')
    search_fields = ('content', 'sender__name', 'sender__email')
    list_filter = ('message_type', 'is_read', 'created_at')
